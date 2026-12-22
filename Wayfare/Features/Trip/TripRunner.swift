import Foundation
import Observation
import WayfareCore

/// Runs a trip on the motion engine and forwards each fix to the connection manager.
@MainActor
@Observable
final class TripRunner {
    private(set) var state: TripState?
    private(set) var route: [Coordinate] = []
    private(set) var isRunning = false
    private(set) var isPaused = false
    private(set) var mode: TravelMode = .walk
    private(set) var title = ""
    var multiplier: Double = 1 {
        didSet { if let engine { let m = multiplier; Task { await engine.setSpeedMultiplier(m) } } }
    }

    @ObservationIgnored private var engine: SimulationEngine?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var onPosition: ((Coordinate) -> Void)?
    @ObservationIgnored var onFinish: ((Coordinate) -> Void)?

    /// `route` divided into the traveled (dimmed) and remaining (vivid) part of the current lap.
    var routeParts: (traveled: [Coordinate], remaining: [Coordinate]) {
        guard let state, route.count > 1, state.totalDistance > 0 else { return ([], route) }
        // On the way back the distance counts from the other end of the route.
        let target = state.isReturning ? state.totalDistance - state.traveledDistance : state.traveledDistance
        var split = route.count - 1
        var d = 0.0
        for i in 1..<route.count {
            d += Geodesy.distance(route[i - 1], route[i])
            if d >= target { split = i; break }
        }
        let head = Array(route[...split]), tail = Array(route[split...])
        return state.isReturning ? (tail, head) : (head, tail)
    }

    func start(option: RouteOption, mode: TravelMode, speedKmh: Double, style: SpeedStyle, naturalStops: Bool, loop: Bool, idleDrift: Bool, title: String) {
        stop(clear: false)
        var profile = MotionProfile(mode: mode, cruiseSpeedKmh: speedKmh)
        if mode == .custom { profile = MotionProfile(mode: .custom, cruiseSpeedKmh: speedKmh) }
        let plan = TripPlan(coordinates: option.coordinates, instructions: option.instructions, profile: profile,
                            style: option.appleETA == nil && style == .matchETA ? .natural : style,
                            naturalStops: naturalStops, loop: loop, targetDuration: option.appleETA)
        let seed = UInt64.random(in: 1...UInt64.max)
        self.mode = mode
        self.title = title
        route = option.coordinates
        isRunning = true
        isPaused = false
        multiplier = 1
        Log.trip.info("Trip start: \(mode.rawValue), \(Int(option.distance)) m, style \(style.rawValue)")
        task = Task { [weak self] in
            // Engine init may run Match-ETA calibration; keep it off the main actor.
            let engine = await Task.detached(priority: .userInitiated) {
                SimulationEngine(plan: plan, seed: seed, idleDriftWhilePaused: idleDrift)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.engine = engine
            let stream = await engine.start()
            for await s in stream {
                if Task.isCancelled { break }
                self.state = s
                if s.phase != .stopped { self.onPosition?(s.position) }
                if s.phase == .finished {
                    self.isRunning = false
                    Log.trip.info("Trip finished")
                    self.onFinish?(s.position)
                    break
                }
            }
        }
    }

    func togglePause() {
        guard let engine else { return }
        isPaused.toggle()
        let paused = isPaused
        Task { paused ? await engine.pause() : await engine.resume() }
    }

    /// Stops the engine. The caller decides whether to clear the device location.
    func stop(clear: Bool = true) {
        task?.cancel()
        task = nil
        if let engine { Task { await engine.stop() } }
        engine = nil
        isRunning = false
        isPaused = false
        if clear {
            state = nil
            route = []
        }
    }
}
