import Foundation
import WayfareCore

struct BackendConnection: Sendable {
    /// Short human description (e.g. "Remote pairing, port 49152").
    var description: String
    /// New pairing bytes if the device refreshed the file while connecting.
    var refreshedPairing: Data?
}

/// Everything the connection manager needs from "the thing that sets the location".
/// `DeviceLocationBackend` talks to the real iPhone; `MockLocationBackend` is used in the
/// Simulator, SwiftUI previews and with the `-demo` launch argument.
protocol LocationBackend: Sendable {
    var isMock: Bool { get }
    func startProxy() async throws
    func probeTunnel() async -> TunnelProbe.Result
    /// Opens the device tunnel.
    func connect(pairing: PairingFile, portOverride: UInt16?) async throws -> BackendConnection
    func isDDIMounted() async throws -> Bool
    func mountDDI(progress: @escaping @Sendable (Double, String) -> Void) async throws
    func openLocationChannel() async throws
    func setLocation(_ coordinate: Coordinate) async throws
    func clearLocation() async throws
    func disconnect() async
}

/// A backend that succeeds instantly; it only logs. Used where no device services exist.
struct MockLocationBackend: LocationBackend {
    var isMock: Bool { true }
    func startProxy() async throws {}
    func probeTunnel() async -> TunnelProbe.Result { .reachable }
    func connect(pairing: PairingFile, portOverride: UInt16?) async throws -> BackendConnection {
        try await Task.sleep(for: .milliseconds(300))
        return BackendConnection(description: "Demo device")
    }
    func isDDIMounted() async throws -> Bool { true }
    func mountDDI(progress: @escaping @Sendable (Double, String) -> Void) async throws { progress(1, "Demo") }
    func openLocationChannel() async throws {}
    func setLocation(_ coordinate: Coordinate) async throws {
        Log.location.debug(String(format: "mock set %.6f, %.6f", coordinate.latitude, coordinate.longitude))
    }
    func clearLocation() async throws { Log.location.debug("mock clear") }
    func disconnect() async {}
}

#if !targetEnvironment(simulator)
/// Real backend: em_proxy + idevice over the WireGuard loopback.
struct DeviceLocationBackend: LocationBackend {
    let bridge = IDeviceBridge()
    var isMock: Bool { false }

    func startProxy() async throws {
        try EMProxyBridge.start()
    }

    func probeTunnel() async -> TunnelProbe.Result {
        await TunnelProbe.check()
    }

    func connect(pairing: PairingFile, portOverride: UInt16?) async throws -> BackendConnection {
        switch pairing.kind {
        case .remotePairing:
            let (port, source) = await RemotePairingPortResolver.resolve(override: portOverride)
            Log.device.info("RemotePairing port \(port) (\(source))")
            let refreshed = try await bridge.connect(pairing: pairing, remotePairingPort: port)
            let isNew = refreshed.map { $0 != pairing.data && PairingFile.detect($0) == .remotePairing } ?? false
            return BackendConnection(description: "Remote pairing, port \(port) (\(source))", refreshedPairing: isNew ? refreshed : nil)
        case .lockdown:
            _ = try await bridge.connect(pairing: pairing, remotePairingPort: 0)
            return BackendConnection(description: "Lockdown pairing via CoreDeviceProxy")
        }
    }

    func isDDIMounted() async throws -> Bool {
        try await bridge.isDeveloperDiskImageMounted(cryptex: DDIManager.Method.current == .cryptex)
    }

    func mountDDI(progress: @escaping @Sendable (Double, String) -> Void) async throws {
        let method = DDIManager.Method.current
        if !DDIManager.filesReady(method) {
            try await DDIManager.download(method) { fraction, name in progress(fraction * 0.85, "Downloading \(name)") }
        }
        progress(0.9, "Mounting")
        switch method {
        case .cryptex:
            try await bridge.installCryptex(directory: DDIManager.directory(method))
        case .personalized:
            let image = try Data(contentsOf: DDIManager.fileURL("Image.dmg", method: method), options: .mappedIfSafe)
            let trust = try Data(contentsOf: DDIManager.fileURL("Image.dmg.trustcache", method: method))
            let manifest = try Data(contentsOf: DDIManager.fileURL("BuildManifest.plist", method: method))
            try await bridge.mountPersonalized(image: image, trustcache: trust, manifest: manifest)
        }
        progress(1, "Mounted")
    }

    func openLocationChannel() async throws {
        try await bridge.openLocation()
    }

    func setLocation(_ coordinate: Coordinate) async throws {
        try await bridge.setLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func clearLocation() async throws {
        try await bridge.clearLocation()
    }

    func disconnect() async {
        await bridge.disconnect()
    }
}
#endif

enum BackendFactory {
    @MainActor static func make(demo: Bool) -> any LocationBackend {
        #if targetEnvironment(simulator)
        return MockLocationBackend()
        #else
        return demo ? MockLocationBackend() : DeviceLocationBackend()
        #endif
    }
}
