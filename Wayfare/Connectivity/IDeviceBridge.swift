import Foundation

/// Errors from the device connection, tagged with the stage that failed so the UI can say what to do.
struct DeviceError: LocalizedError, Sendable, Equatable {
    enum Stage: String, Sendable {
        case pairing, tunnel, ddi, location
    }

    var stage: Stage
    var code: Int32
    var message: String

    var errorDescription: String? { message }

    /// True when the device refused our pairing credentials.
    var looksLikePairingRejected: Bool {
        let m = message.lowercased()
        return stage == .tunnel && (m.contains("pair") || m.contains("verify") || m.contains("invalidhostid") || m.contains("password protected") || m.contains("srp"))
    }
}

#if !targetEnvironment(simulator)
import Darwin
import idevice

/// Owns every idevice handle. All FFI calls run serialized on this actor's private dispatch queue,
/// never on the main actor and never concurrently.
actor IDeviceBridge {
    static let lockdownPort: UInt16 = 62078

    private let queue = DispatchSerialQueue(label: "dev.nethrice.wayfare.ffi", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var provider: OpaquePointer?
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var remoteServer: OpaquePointer?
    private var locationSimulation: OpaquePointer?
    private(set) var connectedKind: PairingKind?

    var isConnected: Bool { adapter != nil && handshake != nil }
    var hasLocationChannel: Bool { locationSimulation != nil }

    // MARK: Connection

    /// Builds the device tunnel (adapter + RSD handshake) using the given pairing file.
    /// - Returns: updated RPPairing bytes if the library refreshed the file during pair-verify.
    func connect(pairing: PairingFile, remotePairingPort: UInt16) throws(DeviceError) -> Data? {
        disconnect()
        switch pairing.kind {
        case .remotePairing:
            return try connectRemotePairing(pairing.data, port: remotePairingPort)
        case .lockdown:
            try connectLockdown(pairing.data)
            return nil
        }
    }

    private func connectRemotePairing(_ data: Data, port: UInt16) throws(DeviceError) -> Data? {
        var rp: OpaquePointer?
        let readError = data.withUnsafeBytes { buf in
            rp_pairing_file_from_bytes(buf.bindMemory(to: UInt8.self).baseAddress, UInt(buf.count), &rp)
        }
        if let readError { throw consume(readError, stage: .pairing, fallback: "The pairing file could not be read") }
        guard let rp else { throw DeviceError(stage: .pairing, code: -1, message: "The pairing file could not be read.") }
        defer { rp_pairing_file_free(rp) }

        var addr = Self.socketAddress(WireGuardConfig.deviceAddress, port: port)
        var newAdapter: OpaquePointer?
        var newHandshake: OpaquePointer?
        let tunnelError = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                tunnel_create_rppairing(sa, socklen_t(MemoryLayout<sockaddr_in>.size), "Wayfare", rp, nil, nil, &newAdapter, &newHandshake)
            }
        }
        if let tunnelError {
            if let newHandshake { rsd_handshake_free(newHandshake) }
            if let newAdapter { adapter_free(newAdapter) }
            throw consume(tunnelError, stage: .tunnel, fallback: "Could not open the device tunnel at \(WireGuardConfig.deviceAddress):\(port)")
        }
        guard let newAdapter, let newHandshake else {
            throw DeviceError(stage: .tunnel, code: -1, message: "The device tunnel was created without valid handles.")
        }
        adapter = newAdapter
        handshake = newHandshake
        connectedKind = .remotePairing
        Log.device.info("RPPairing tunnel up on port \(port)")

        // pair-verify may refresh the file in place; hand back the bytes so they can be persisted.
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        if let e = rp_pairing_file_to_bytes(rp, &bytes, &length) {
            Log.device.notice("Could not serialize refreshed pairing file: \(describe(e))")
            return nil
        }
        guard let bytes, length > 0 else { return nil }
        let out = Data(bytes: bytes, count: Int(length))
        idevice_data_free(bytes, length)
        return out
    }

    private func connectLockdown(_ data: Data) throws(DeviceError) {
        var pairingFile: OpaquePointer?
        let readError = data.withUnsafeBytes { buf in
            idevice_pairing_file_from_bytes(buf.bindMemory(to: UInt8.self).baseAddress, UInt(buf.count), &pairingFile)
        }
        if let readError { throw consume(readError, stage: .pairing, fallback: "The pairing file could not be read") }
        guard let pairingFile else { throw DeviceError(stage: .pairing, code: -1, message: "The pairing file could not be read.") }

        var addr = Self.socketAddress(WireGuardConfig.deviceAddress, port: Self.lockdownPort)
        var newProvider: OpaquePointer?
        // idevice_tcp_provider_new consumes the pairing file.
        let providerError = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                idevice_tcp_provider_new(sa, pairingFile, "Wayfare", &newProvider)
            }
        }
        if let providerError { throw consume(providerError, stage: .tunnel, fallback: "Could not reach lockdown on the device") }
        guard let newProvider else { throw DeviceError(stage: .tunnel, code: -1, message: "Could not reach lockdown on the device.") }
        provider = newProvider

        var proxy: OpaquePointer?
        if let e = core_device_proxy_connect(newProvider, &proxy) {
            disconnect()
            throw consume(e, stage: .tunnel, fallback: "CoreDeviceProxy refused the connection")
        }
        guard let proxy else {
            disconnect()
            throw DeviceError(stage: .tunnel, code: -1, message: "CoreDeviceProxy did not return a client.")
        }
        var rsdPort: UInt16 = 0
        if let e = core_device_proxy_get_server_rsd_port(proxy, &rsdPort) {
            core_device_proxy_free(proxy)
            disconnect()
            throw consume(e, stage: .tunnel, fallback: "Could not read the RSD port")
        }
        var newAdapter: OpaquePointer?
        // Consumes `proxy`.
        if let e = core_device_proxy_create_tcp_adapter(proxy, &newAdapter) {
            disconnect()
            throw consume(e, stage: .tunnel, fallback: "Could not create the userspace TCP adapter")
        }
        guard let newAdapter else {
            disconnect()
            throw DeviceError(stage: .tunnel, code: -1, message: "The userspace TCP adapter was not created.")
        }
        adapter = newAdapter
        var stream: OpaquePointer?
        if let e = adapter_connect(newAdapter, rsdPort, &stream) {
            disconnect()
            throw consume(e, stage: .tunnel, fallback: "Could not connect to RemoteServiceDiscovery")
        }
        guard let stream else {
            disconnect()
            throw DeviceError(stage: .tunnel, code: -1, message: "RemoteServiceDiscovery stream missing.")
        }
        var newHandshake: OpaquePointer?
        // Consumes `stream`.
        if let e = rsd_handshake_new(stream, &newHandshake) {
            disconnect()
            throw consume(e, stage: .tunnel, fallback: "RemoteServiceDiscovery handshake failed")
        }
        guard let newHandshake else {
            disconnect()
            throw DeviceError(stage: .tunnel, code: -1, message: "RemoteServiceDiscovery handshake missing.")
        }
        handshake = newHandshake
        connectedKind = .lockdown
        Log.device.info("Lockdown + CoreDeviceProxy tunnel up (RSD port \(rsdPort))")
    }

    func disconnect() {
        closeLocation()
        if let handshake { rsd_handshake_free(handshake) }
        handshake = nil
        if let adapter { adapter_free(adapter) }
        adapter = nil
        if let provider { idevice_provider_free(provider) }
        provider = nil
        connectedKind = nil
    }

    // MARK: Developer Disk Image

    func isDeveloperDiskImageMounted(cryptex: Bool) throws(DeviceError) -> Bool {
        let (adapter, handshake) = try handles(stage: .ddi)
        if cryptex {
            var installed: UnsafeMutablePointer<InstalledCryptexC>?
            if let e = cryptexd_installed_ddi(adapter, handshake, &installed) {
                Log.ddi.notice("cryptex query failed: \(describe(e))")
            } else {
                defer { cryptexd_free_installed_cryptex(installed) }
                if installed != nil { return true }
            }
        }
        var mounter: OpaquePointer?
        if let e = image_mounter_connect_rsd(adapter, handshake, &mounter) {
            throw consume(e, stage: .ddi, fallback: "Could not connect to the image mounter")
        }
        guard let mounter else { throw DeviceError(stage: .ddi, code: -1, message: "The image mounter did not respond.") }
        defer { image_mounter_free(mounter) }
        var devices: UnsafeMutablePointer<plist_t?>?
        var count: Int = 0
        if let e = image_mounter_copy_devices(mounter, &devices, &count) {
            throw consume(e, stage: .ddi, fallback: "Could not list mounted images")
        }
        if let devices {
            for i in 0..<count { plist_free(devices[i]) }
            idevice_data_free(UnsafeMutableRawPointer(devices).assumingMemoryBound(to: UInt8.self), UInt(count * MemoryLayout<plist_t?>.stride))
        }
        return count > 0
    }

    func mountPersonalized(image: Data, trustcache: Data, manifest: Data) throws(DeviceError) {
        let (adapter, handshake) = try handles(stage: .ddi)
        var lockdown: OpaquePointer?
        if let e = lockdownd_connect_rsd(adapter, handshake, &lockdown) {
            throw consume(e, stage: .ddi, fallback: "Could not connect to lockdownd")
        }
        guard let lockdown else { throw DeviceError(stage: .ddi, code: -1, message: "lockdownd did not respond.") }
        var chipPlist: plist_t?
        let chipError = lockdownd_get_value(lockdown, "UniqueChipID", nil, &chipPlist)
        lockdownd_client_free(lockdown)
        if let chipError { throw consume(chipError, stage: .ddi, fallback: "Could not read the device's chip ID") }
        var chipID: UInt64 = 0
        if let chipPlist {
            plist_get_uint_val(chipPlist, &chipID)
            plist_free(chipPlist)
        }
        guard chipID != 0 else { throw DeviceError(stage: .ddi, code: -1, message: "The device did not report its chip ID.") }

        var mounter: OpaquePointer?
        if let e = image_mounter_connect_rsd(adapter, handshake, &mounter) {
            throw consume(e, stage: .ddi, fallback: "Could not connect to the image mounter")
        }
        guard let mounter else { throw DeviceError(stage: .ddi, code: -1, message: "The image mounter did not respond.") }
        defer { image_mounter_free(mounter) }
        let error = image.withUnsafeBytes { img in
            trustcache.withUnsafeBytes { tc in
                manifest.withUnsafeBytes { bm in
                    image_mounter_mount_personalized_rsd(
                        mounter, adapter, handshake,
                        img.bindMemory(to: UInt8.self).baseAddress, img.count,
                        tc.bindMemory(to: UInt8.self).baseAddress, tc.count,
                        bm.bindMemory(to: UInt8.self).baseAddress, bm.count,
                        nil, chipID)
                }
            }
        }
        if let error { throw consume(error, stage: .ddi, fallback: "Mounting the Developer Disk Image failed") }
        Log.ddi.info("Personalized DDI mounted")
    }

    func installCryptex(directory: URL) throws(DeviceError) {
        let (adapter, handshake) = try handles(stage: .ddi)
        var assets: OpaquePointer?
        if let e = directory.path.withCString({ cryptex1_assets_load($0, &assets) }) {
            throw consume(e, stage: .ddi, fallback: "The downloaded disk image files are incomplete")
        }
        guard let assets else { throw DeviceError(stage: .ddi, code: -1, message: "The disk image files could not be loaded.") }
        defer { cryptex1_assets_free(assets) }
        if let e = cryptexd_install_ddi(adapter, handshake, assets, nil) {
            throw consume(e, stage: .ddi, fallback: "Installing the Developer Disk Image failed")
        }
        Log.ddi.info("Cryptex DDI installed")
    }

    // MARK: Location simulation (DVT)

    func openLocation() throws(DeviceError) {
        if locationSimulation != nil { return }
        let (adapter, handshake) = try handles(stage: .location)
        var server: OpaquePointer?
        if let e = remote_server_connect_rsd(adapter, handshake, &server) {
            throw consume(e, stage: .location, fallback: "Could not open the developer tools channel")
        }
        guard let server else { throw DeviceError(stage: .location, code: -1, message: "The developer tools channel was not created.") }
        var sim: OpaquePointer?
        if let e = location_simulation_new(server, &sim) {
            remote_server_free(server)
            throw consume(e, stage: .location, fallback: "Could not start location simulation")
        }
        guard let sim else {
            remote_server_free(server)
            throw DeviceError(stage: .location, code: -1, message: "The location simulation service did not respond.")
        }
        // The location handle borrows the server, so keep both alive together.
        remoteServer = server
        locationSimulation = sim
        Log.location.info("DVT location simulation channel open")
    }

    func setLocation(latitude: Double, longitude: Double) throws(DeviceError) {
        if locationSimulation == nil { try openLocation() }
        guard let locationSimulation else { throw DeviceError(stage: .location, code: -1, message: "Location channel is closed.") }
        if let e = location_simulation_set(locationSimulation, latitude, longitude) {
            let err = consume(e, stage: .location, fallback: "The device rejected the location")
            closeLocation()
            throw err
        }
    }

    func clearLocation() throws(DeviceError) {
        guard let locationSimulation else { return }
        let e = location_simulation_clear(locationSimulation)
        closeLocation()
        if let e { throw consume(e, stage: .location, fallback: "Could not clear the simulated location") }
    }

    private func closeLocation() {
        if let locationSimulation { location_simulation_free(locationSimulation) }
        locationSimulation = nil
        if let remoteServer { remote_server_free(remoteServer) }
        remoteServer = nil
    }

    // MARK: Helpers

    private func handles(stage: DeviceError.Stage) throws(DeviceError) -> (OpaquePointer, OpaquePointer) {
        guard let adapter, let handshake else {
            throw DeviceError(stage: stage, code: -1, message: "Not connected to the device.")
        }
        return (adapter, handshake)
    }

    private func describe(_ error: UnsafeMutablePointer<IdeviceFfiError>) -> String {
        let text = error.pointee.message.map { String(cString: $0) } ?? "unknown error"
        let code = error.pointee.code
        idevice_error_free(error)
        return "\(text) (code \(code))"
    }

    private func consume(_ error: UnsafeMutablePointer<IdeviceFfiError>, stage: DeviceError.Stage, fallback: String) -> DeviceError {
        let code = error.pointee.code
        let detail = error.pointee.message.map { String(cString: $0) }
        idevice_error_free(error)
        let message = detail.map { "\(fallback): \($0)" } ?? "\(fallback)."
        Log.device.error("[\(stage.rawValue)] \(message) (code \(code))")
        return DeviceError(stage: stage, code: code, message: message)
    }

    static func socketAddress(_ ip: String, port: UInt16) -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = ip.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
        return addr
    }
}
#endif
