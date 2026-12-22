import WayfareCore
import XCTest
@testable import Wayfare

/// Records what the connection manager asks for; `connect` takes a while, like the real one.
private actor FakeBackend: LocationBackend {
    nonisolated let isMock = true
    private(set) var pairings: [Data] = []
    private(set) var disconnects = 0
    private(set) var sent: [Coordinate] = []
    private let connectDelay: Duration
    private let refreshed: Data?
    private var failNextSet = false

    init(connectDelay: Duration = .zero, refreshed: Data? = nil) {
        self.connectDelay = connectDelay
        self.refreshed = refreshed
    }

    func failNextSend() { failNextSet = true }

    func startProxy() async throws {}
    func probeTunnel() async -> TunnelProbe.Result { .reachable }
    func connect(pairing: PairingFile, portOverride: UInt16?) async throws -> BackendConnection {
        pairings.append(pairing.data)
        try await Task.sleep(for: connectDelay)
        return BackendConnection(description: "Fake", refreshedPairing: refreshed)
    }
    func isDDIMounted() async throws -> Bool { true }
    func mountDDI(progress: @escaping @Sendable (Double, String) -> Void) async throws {}
    func openLocationChannel() async throws {}
    func setLocation(_ coordinate: Coordinate) async throws {
        if failNextSet {
            failNextSet = false
            throw DeviceError(stage: .location, code: -1, message: "lost")
        }
        sent.append(coordinate)
    }
    func clearLocation() async throws {}
    func disconnect() async { disconnects += 1 }
}

@MainActor
final class ConnectionManagerTests: XCTestCase {
    private let place = Coordinate(latitude: 48.5, longitude: 2.25)

    private func waitUntilReady(_ manager: ConnectionManager) async throws {
        for _ in 0..<100 where !manager.isReady { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(manager.isReady)
    }

    /// Teleporting while the app is still connecting must not tear down the connection once it is up.
    func testSendWhileConnectingKeepsTheConnection() async throws {
        let backend = FakeBackend(connectDelay: .seconds(1))
        let manager = ConnectionManager(backend: backend, demo: true)
        let bootstrap = Task { await manager.bootstrap() }
        try await Task.sleep(for: .milliseconds(200))
        await manager.send(place)
        await bootstrap.value
        try await Task.sleep(for: .seconds(2))

        let connects = await backend.pairings.count, disconnects = await backend.disconnects, sent = await backend.sent
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(connects, 1)
        XCTAssertEqual(disconnects, 0)
        XCTAssertEqual(sent.first, place)
        await manager.stopSimulation()
    }

    func testLostConnectionReconnectsAndResends() async throws {
        let backend = FakeBackend()
        let manager = ConnectionManager(backend: backend, demo: true)
        await manager.bootstrap()
        await backend.failNextSend()
        await manager.send(place)
        XCTAssertFalse(manager.isReady)
        try await waitUntilReady(manager)
        try await Task.sleep(for: .milliseconds(200))

        let connects = await backend.pairings.count, sent = await backend.sent
        XCTAssertEqual(connects, 2)
        XCTAssertEqual(sent.first, place)
        await manager.stopSimulation()
    }

    /// Stopping during a reconnect must not leave the app half connected.
    func testStopDuringReconnectStillConnects() async throws {
        let backend = FakeBackend(connectDelay: .milliseconds(500))
        let manager = ConnectionManager(backend: backend, demo: true)
        await manager.bootstrap()
        await backend.failNextSend()
        await manager.send(place)
        for _ in 0..<100 where !manager.isConnecting { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(manager.isConnecting)
        await manager.stopSimulation()
        try await waitUntilReady(manager)
        XCTAssertFalse(manager.isSimulating)
    }

    func testRefreshedPairingIsUsedForTheNextConnection() async throws {
        defer { PairingStore.delete() }
        let refreshed = try PropertyListSerialization.data(
            fromPropertyList: ["public_key": Data([1]), "private_key": Data([2]), "identifier": "test"], format: .xml, options: 0)
        let backend = FakeBackend(refreshed: refreshed)
        let manager = ConnectionManager(backend: backend, demo: true)
        await manager.connect()
        await manager.connect()
        let pairings = await backend.pairings
        XCTAssertEqual(pairings.count, 2)
        XCTAssertEqual(pairings.last, refreshed)
        XCTAssertEqual(PairingStore.load()?.data, refreshed)
    }
}
