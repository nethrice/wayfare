import Foundation

/// Runs a `MotionSimulator` in real time at 1 Hz on `ContinuousClock` and publishes `TripState`s.
/// After a suspension the engine never jumps ahead: each tick advances at most `maxTickGap` seconds.
public actor SimulationEngine {
    public static let tickInterval: Duration = .seconds(1)
    public static let maxTickGap: Double = 1.5

    private var simulator: MotionSimulator
    private var drift: IdleDrift?
    private var paused = false
    private var stopped = false
    private var idleDriftEnabled: Bool
    private var continuation: AsyncStream<TripState>.Continuation?
    private var loopTask: Task<Void, Never>?
    private let seed: UInt64

    /// Builds the engine. For `.matchETA` this runs the offline calibration (fast, CPU only).
    public init(plan: TripPlan, seed: UInt64, idleDriftWhilePaused: Bool = true) {
        self.simulator = MotionSimulator(plan: plan, seed: seed)
        self.seed = seed
        self.idleDriftEnabled = idleDriftWhilePaused
    }

    public var currentState: TripState { simulator.state(phase: stopped ? .stopped : (paused ? .paused : nil)) }
    public var cruiseSpeed: Double { simulator.cruiseSpeed }
    public var routePoints: [RoutePoint] { simulator.points }

    /// Starts ticking and returns the stream of states. Calling again returns a fresh stream.
    public func start() -> AsyncStream<TripState> {
        loopTask?.cancel()
        continuation?.finish()
        let (stream, continuation) = AsyncStream.makeStream(of: TripState.self, bufferingPolicy: .bufferingNewest(8))
        self.continuation = continuation
        continuation.yield(simulator.state())
        loopTask = Task { [weak self] in
            await self?.runLoop()
        }
        continuation.onTermination = { [weak self] _ in
            Task { await self?.cancelLoop() }
        }
        return stream
    }

    public func pause() {
        guard !paused, !stopped, !simulator.isFinished else { return }
        paused = true
        simulator.halt()
        let pos = simulator.position()
        drift = IdleDrift(anchor: pos, seed: seed &+ 99, maxRadius: idleDriftEnabled ? 4 : 0)
        continuation?.yield(simulator.state(phase: .paused))
    }

    public func resume() {
        guard paused, !stopped else { return }
        paused = false
        if let drift, idleDriftEnabled {
            // Continue from where the drift wandered to, then let the simulator ease the offset back.
            let off = simulator.currentOffset
            simulator.setOffset(east: off.east + drift.east, north: off.north + drift.north)
        }
        drift = nil
        continuation?.yield(simulator.state())
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        continuation?.yield(simulator.state(phase: .stopped))
        continuation?.finish()
        loopTask?.cancel()
    }

    public func setSpeedMultiplier(_ value: Double) {
        simulator.speedMultiplier = value
        continuation?.yield(simulator.state(phase: paused ? .paused : nil))
    }

    public func setIdleDrift(_ enabled: Bool) { idleDriftEnabled = enabled }

    private func cancelLoop() {
        loopTask?.cancel()
        loopTask = nil
    }

    private func runLoop() async {
        let clock = ContinuousClock()
        var last = clock.now
        var next = last.advanced(by: Self.tickInterval)
        while !Task.isCancelled && !stopped {
            do {
                try await clock.sleep(until: next, tolerance: .milliseconds(50))
            } catch {
                return
            }
            let now = clock.now
            let gap = Double((now - last).components.seconds) + Double((now - last).components.attoseconds) / 1e18
            let dt = min(Self.maxTickGap, max(0, gap))
            last = now
            next = now.advanced(by: Self.tickInterval)
            tick(dt: dt)
            if simulator.isFinished { break }
        }
        if simulator.isFinished {
            continuation?.finish()
        }
    }

    private func tick(dt: Double) {
        if paused {
            if var d = drift {
                d.step(dt: dt)
                drift = d
                var s = simulator.state(phase: .paused)
                s.position = d.position
                s.speed = 0
                continuation?.yield(s)
            }
            return
        }
        let state = simulator.step(dt: dt)
        continuation?.yield(state)
    }
}
