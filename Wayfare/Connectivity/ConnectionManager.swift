import Foundation
import Observation
import UIKit
import WayfareCore

enum ConnectionStage: String, CaseIterable, Identifiable, Sendable {
    case proxy, tunnel, pairing, device, ddi, location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .proxy: "Built-in WireGuard server"
        case .tunnel: "WireGuard tunnel"
        case .pairing: "Pairing file"
        case .device: "Device connection"
        case .ddi: "Developer Disk Image"
        case .location: "Location service"
        }
    }

    var symbol: String {
        switch self {
        case .proxy: "server.rack"
        case .tunnel: "network.badge.shield.half.filled"
        case .pairing: "key.horizontal"
        case .device: "iphone.gen3.radiowaves.left.and.right"
        case .ddi: "externaldrive.badge.checkmark"
        case .location: "location.circle"
        }
    }
}

enum StageStatus: Equatable, Sendable {
    case pending
    case working(String)
    case progress(Double, String)
    case ok(String)
    case failed(String)

    var isOK: Bool { if case .ok = self { true } else { false } }
    var isFailed: Bool { if case .failed = self { true } else { false } }
    var detail: String {
        switch self {
        case .pending: "Waiting"
        case .working(let s), .ok(let s), .failed(let s): s
        case .progress(let p, let s): "\(s) \(Int(p * 100))%"
        }
    }
}

/// High-level status shown in the status pill.
enum ConnectionSummary: Equatable {
    case starting, wireGuardOff, notPaired, connecting, ready, simulating, error(String)

    var title: String {
        switch self {
        case .starting: "Starting"
        case .wireGuardOff: "WireGuard off"
        case .notPaired: "Not paired"
        case .connecting: "Connecting"
        case .ready: "Ready"
        case .simulating: "Simulating"
        case .error: "Needs attention"
        }
    }
}

/// Drives the connection sequence (proxy → tunnel → pairing → device → DDI → location),
/// sends coordinates, keeps the DVT channel alive and reconnects with backoff.
@MainActor
@Observable
final class ConnectionManager {
    private(set) var stages: [ConnectionStage: StageStatus] = Dictionary(uniqueKeysWithValues: ConnectionStage.allCases.map { ($0, .pending) })
    private(set) var pairing: PairingFile?
    private(set) var isConnecting = false
    private(set) var isReady = false
    private(set) var isSimulating = false
    private(set) var lastCoordinate: Coordinate?
    private(set) var lastError: String?
    private(set) var deviceDescription: String?
    private(set) var reconnectAttempt = 0
    let isDemo: Bool

    @ObservationIgnored private let backend: any LocationBackend
    @ObservationIgnored let keeper = BackgroundKeeper()
    @ObservationIgnored private var keepAliveTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var lastSend = Date.distantPast
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var pendingCoordinate: Coordinate?

    var settings: () -> (extraAudio: Bool, showIndicator: Bool, portOverride: UInt16?) = { (false, true, nil) }

    init(backend: any LocationBackend, demo: Bool) {
        self.backend = backend
        self.isDemo = demo || backend.isMock
        self.pairing = PairingStore.load()
        if isDemo && pairing == nil {
            pairing = PairingFile(kind: .remotePairing, data: Data(), importedAt: Date())
        }
    }

    var summary: ConnectionSummary {
        if isSimulating && isReady { return .simulating }
        if isReady { return .ready }
        if case .failed = stages[.tunnel] ?? .pending, stageFailureIsWireGuardOff { return .wireGuardOff }
        if pairing == nil { return .notPaired }
        if isConnecting { return .connecting }
        if let lastError { return .error(lastError) }
        return .starting
    }

    @ObservationIgnored private var stageFailureIsWireGuardOff = false

    func status(_ stage: ConnectionStage) -> StageStatus { stages[stage] ?? .pending }

    private func set(_ stage: ConnectionStage, _ status: StageStatus) {
        stages[stage] = status
    }

    // MARK: Lifecycle

    /// Called at launch: start em_proxy, then try to connect if a pairing file exists.
    func bootstrap() async {
        set(.proxy, .working("Starting on 127.0.0.1:51820"))
        do {
            try await backend.startProxy()
            set(.proxy, .ok(isDemo ? "Demo mode" : "Listening on 127.0.0.1:51820"))
        } catch {
            set(.proxy, .failed(error.localizedDescription))
            lastError = error.localizedDescription
            return
        }
        await connect()
    }

    /// Runs the whole sequence. Safe to call repeatedly; concurrent calls are ignored.
    func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }
        isReady = false
        lastError = nil
        stageFailureIsWireGuardOff = false
        for stage in ConnectionStage.allCases where stage != .proxy { set(stage, .pending) }
        if !status(.proxy).isOK {
            do {
                try await backend.startProxy()
                set(.proxy, .ok("Listening on 127.0.0.1:51820"))
            } catch {
                set(.proxy, .failed(error.localizedDescription))
                lastError = error.localizedDescription
                return
            }
        }

        set(.tunnel, .working("Checking 10.7.0.1"))
        guard await waitForTunnel() else { return }

        guard let pairing else {
            fail(.pairing, "No pairing file yet. Import one, or get it from SideStore.")
            return
        }
        set(.pairing, .ok(pairing.kind.title))

        set(.device, .working("Opening device tunnel"))
        do {
            let connection = try await backend.connect(pairing: pairing, portOverride: settings().portOverride)
            deviceDescription = connection.description
            set(.device, .ok(connection.description))
            // Keep using the refreshed file, unless the user imported or removed one in the meantime.
            if let refreshed = connection.refreshedPairing, self.pairing == pairing {
                self.pairing = PairingFile(kind: pairing.kind, data: refreshed, importedAt: pairing.importedAt)
                _ = try? PairingStore.save(refreshed)
            }
        } catch {
            fail(.device, deviceMessage(for: error))
            return
        }

        set(.ddi, .working("Checking"))
        do {
            if try await backend.isDDIMounted() {
                set(.ddi, .ok("Mounted"))
            } else {
                try await backend.mountDDI { [weak self] fraction, label in
                    Task { @MainActor in self?.set(.ddi, .progress(fraction, label)) }
                }
                set(.ddi, .ok("Mounted"))
            }
        } catch {
            fail(.ddi, "The Developer Disk Image could not be mounted: \(error.localizedDescription) Check that Developer Mode is on and the iPhone is unlocked, then tap Retry.")
            return
        }

        set(.location, .working("Opening location service"))
        do {
            try await backend.openLocationChannel()
            set(.location, .ok("Ready"))
        } catch {
            fail(.location, "The location service did not start: \(error.localizedDescription)")
            return
        }
        isReady = true
        reconnectAttempt = 0
        Log.app.info("Connection ready")
        if isSimulating, let lastCoordinate {
            await send(lastCoordinate)
        }
    }

    /// How long to wait for WireGuard to re-handshake with a freshly started em_proxy.
    /// WireGuard only starts a new handshake after ~15 s without replies (keepalive 10 s +
    /// rekey 5 s), so after wayfare restarts the old session needs that long to be replaced.
    static let tunnelHandshakeWait: Double = 25

    /// Probes the tunnel, waiting through WireGuard's re-handshake if the interface is up but not looping yet.
    private func waitForTunnel() async -> Bool {
        let clock = ContinuousClock()
        let start = clock.now
        while true {
            switch await backend.probeTunnel() {
            case .reachable:
                set(.tunnel, .ok("10.7.0.1 is reachable"))
                return true
            case .wireGuardOff:
                stageFailureIsWireGuardOff = true
                fail(.tunnel, "WireGuard is off. Open the WireGuard app and turn on the wayfare tunnel.")
                return false
            case .notLooping:
                let waited = (clock.now - start).components.seconds
                if Double(waited) >= Self.tunnelHandshakeWait {
                    fail(.tunnel, "The tunnel is on but nothing answers. Check that the active tunnel in WireGuard is the wayfare one, or turn it off and on again, then tap Retry.")
                    return false
                }
                set(.tunnel, .working("WireGuard is reconnecting to wayfare (\(waited) s). After wayfare restarts this takes up to 15 seconds; turning the tunnel off and on in WireGuard makes it instant."))
                try? await Task.sleep(for: .seconds(1.5))
                if Task.isCancelled { return false }
            }
        }
    }

    private func fail(_ stage: ConnectionStage, _ message: String) {
        set(stage, .failed(message))
        lastError = message
        isReady = false
        Log.app.error("\(stage.rawValue): \(message)")
    }

    private func deviceMessage(for error: Error) -> String {
        if let e = error as? DeviceError {
            if e.looksLikePairingRejected {
                return "The iPhone rejected the pairing file. Make a new one (passcode changes invalidate it) and import it. Details: \(e.message)"
            }
            return "\(e.message). Unlock the iPhone, keep wayfare open, and tap Retry."
        }
        return error.localizedDescription
    }

    // MARK: Pairing

    func importPairing(from url: URL) throws {
        pairing = try PairingStore.importFile(at: url)
        Task { await connect() }
    }

    func importPairing(data: Data) throws {
        pairing = try PairingStore.save(data)
        Task { await connect() }
    }

    func removePairing() {
        PairingStore.delete()
        pairing = nil
        isReady = false
        Task { await backend.disconnect() }
        set(.pairing, .failed("No pairing file"))
    }

    func requestPairingFromSideStore() {
        guard let url = PairingStore.sideStoreRequestURL else { return }
        UIApplication.shared.open(url)
    }

    // MARK: Simulation

    /// Sets the simulated location. Coalesces rapid calls; on failure reconnects and resends.
    func send(_ coordinate: Coordinate) async {
        lastCoordinate = coordinate
        if !isSimulating {
            isSimulating = true
            startKeeper()
            startKeepAlive()
        }
        guard isReady else {
            scheduleReconnect()
            return
        }
        if sending {
            pendingCoordinate = coordinate
            return
        }
        sending = true
        defer { sending = false }
        var next: Coordinate? = coordinate
        while let c = next {
            pendingCoordinate = nil
            do {
                try await backend.setLocation(c)
                lastSend = Date()
            } catch {
                Log.location.error("set failed: \(error.localizedDescription)")
                isReady = false
                set(.location, .failed("Lost the location service: \(error.localizedDescription)"))
                scheduleReconnect()
                return
            }
            next = pendingCoordinate
        }
    }

    /// Stops the simulation and returns the iPhone to its real location.
    func stopSimulation() async {
        isSimulating = false
        lastCoordinate = nil
        pendingCoordinate = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        keeper.stop()
        do {
            try await backend.clearLocation()
            Log.location.info("Simulation cleared")
        } catch {
            Log.location.error("clear failed: \(error.localizedDescription)")
        }
        if isReady {
            try? await backend.openLocationChannel()
        }
    }

    func updateKeeperSettings() {
        if isSimulating { startKeeper() }
    }

    private func startKeeper() {
        let s = settings()
        keeper.start(extraAudio: s.extraAudio, showIndicator: s.showIndicator)
    }

    /// Resends the last coordinate every 4 s while nothing else was sent, keeping the DVT
    /// channel and tunnel warm (the simulation ends if the connection drops).
    private func startKeepAlive() {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled else { return }
                if self.isSimulating, self.isReady, let c = self.lastCoordinate, Date().timeIntervalSince(self.lastSend) >= 3.5 {
                    await self.send(c)
                }
            }
        }
    }

    /// Exponential backoff 0.5 s → 15 s; resends the last coordinate when back.
    /// Never touches a connection that is up or that another caller is already establishing.
    func scheduleReconnect() {
        guard reconnectTask == nil else { return }
        reconnectTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isReady { break }
                if self.isConnecting {
                    try? await Task.sleep(for: .milliseconds(250))
                    continue
                }
                let delay = min(15, 0.5 * pow(2, Double(self.reconnectAttempt)))
                self.reconnectAttempt += 1
                Log.app.notice("Reconnecting in \(String(format: "%.1f", delay)) s (attempt \(self.reconnectAttempt))")
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                if self.isReady || self.isConnecting { continue }
                // Its own task, so that stopping the simulation doesn't abandon the connection halfway.
                await Task { await self.connect() }.value
                if !self.isSimulating { break }
            }
            // Once cancelled, `reconnectTask` may already be a newer task.
            if !Task.isCancelled { self?.reconnectTask = nil }
        }
    }

    func retry() {
        reconnectAttempt = 0
        Task { await connect() }
    }

    // MARK: Diagnostics

    var diagnostics: String {
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        var lines = [
            "wayfare \(version)",
            "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            "DDI method: \(DDIManager.Method.current.rawValue)",
            "Pairing: \(pairing?.kind.rawValue ?? "none")",
            "Demo: \(isDemo)",
            "Simulating: \(isSimulating)",
            "",
        ]
        for stage in ConnectionStage.allCases {
            lines.append("\(stage.title): \(status(stage).detail)")
        }
        lines.append("")
        lines.append(contentsOf: LogStore.shared.snapshot().suffix(80))
        return lines.joined(separator: "\n")
    }
}
