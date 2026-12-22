import Foundation

/// A turn-by-turn instruction positioned along the route.
public struct TripInstruction: Sendable, Hashable, Codable {
    /// Distance from the route start in meters where the maneuver happens.
    public var distance: Double
    public var text: String
    public var symbolName: String

    public init(distance: Double, text: String, symbolName: String = "arrow.up") {
        self.distance = distance
        self.text = text
        self.symbolName = symbolName
    }
}

/// Everything the motion engine needs to run a trip. No MapKit types.
public struct TripPlan: Sendable {
    public var coordinates: [Coordinate]
    public var instructions: [TripInstruction]
    public var profile: MotionProfile
    public var style: SpeedStyle
    public var naturalStops: Bool
    public var loop: Bool
    /// Target total duration in seconds, used by `.matchETA`.
    public var targetDuration: Double?

    public init(
        coordinates: [Coordinate],
        instructions: [TripInstruction] = [],
        profile: MotionProfile,
        style: SpeedStyle = .natural,
        naturalStops: Bool = true,
        loop: Bool = false,
        targetDuration: Double? = nil
    ) {
        self.coordinates = coordinates
        self.instructions = instructions
        self.profile = profile
        self.style = style
        self.naturalStops = naturalStops
        self.loop = loop
        self.targetDuration = targetDuration
    }
}

public enum TripPhase: String, Sendable, Hashable {
    case running
    case stoppedAtStop
    case paused
    case finished
    case stopped
}

/// Snapshot of a running trip, emitted once per tick.
public struct TripState: Sendable, Hashable {
    public var position: Coordinate
    /// Speed in m/s along the route.
    public var speed: Double
    /// Direction of travel in degrees.
    public var heading: Double
    /// 0...1 along the current lap.
    public var progress: Double
    public var traveledDistance: Double
    public var remainingDistance: Double
    public var totalDistance: Double
    /// Estimated seconds until arrival.
    public var eta: Double
    public var elapsed: Double
    public var instruction: TripInstruction?
    public var distanceToInstruction: Double?
    public var phase: TripPhase
    public var lap: Int
    /// True while an open looped route is being travelled back towards its start.
    public var isReturning: Bool
    public var speedMultiplier: Double
}

/// Deterministic kinematic simulator. Value type; advance it with `step(dt:)`.
public struct MotionSimulator: Sendable {
    struct Stop: Sendable, Hashable {
        var distance: Double
        var duration: Double
    }

    public let plan: TripPlan
    public private(set) var points: [RoutePoint]
    public private(set) var cruiseSpeed: Double
    public private(set) var elapsed: Double = 0
    public private(set) var distance: Double = 0
    public private(set) var speed: Double = 0
    public private(set) var isFinished = false
    public private(set) var lap = 0
    public var speedMultiplier: Double = 1 {
        didSet { speedMultiplier = min(4, max(0.5, speedMultiplier)) }
    }

    private var curveLimit: [Double] = []
    private var curveCap: [Double] = []
    private var stops: [Stop] = []
    private var nextStop = 0
    private var holdRemaining: Double = 0
    private var rng: SeededRandom
    private var speedNoise: OUProcess
    private var lateralTarget: OUProcess
    private var offsetEast: Double = 0
    private var offsetNorth: Double = 0
    private let seed: UInt64

    /// Upper bound for any curve-derived speed limit, in m/s.
    static let speedCeiling = 150.0

    public var totalDistance: Double { points.last?.distance ?? 0 }

    public init(plan: TripPlan, seed: UInt64, cruiseSpeed: Double? = nil) {
        var plan = plan
        if plan.loop, let first = plan.coordinates.first, let last = plan.coordinates.last {
            let gap = Geodesy.distance(first, last)
            if gap > 0.5 && gap < 30 { plan.coordinates.append(first) }
        }
        self.plan = plan
        self.seed = seed
        self.points = RouteDensifier.densify(plan.coordinates)
        self.rng = SeededRandom(seed: seed)
        let profile = plan.profile
        let tau: Double = profile.mode == .drive ? 20 : 30
        self.speedNoise = OUProcess.with(stdDev: profile.speedVariation, correlationTime: tau)
        let amp = (profile.lateralOffset.lowerBound + profile.lateralOffset.upperBound) / 2
        self.lateralTarget = OUProcess.with(stdDev: amp / 2, correlationTime: 25)
        self.cruiseSpeed = cruiseSpeed ?? profile.cruiseSpeed
        if plan.style == .matchETA, cruiseSpeed == nil, let target = plan.targetDuration {
            self.cruiseSpeed = Self.calibratedCruiseSpeed(plan: plan, seed: seed, targetDuration: target)
        }
        prepareLap()
    }

    // MARK: Public queries

    /// Physical speed limit (m/s) from curvature at a distance along the route: v = sqrt(a_lat · r).
    public func curveSpeedLimit(atDistance s: Double) -> Double {
        interpolate(curveCap, at: s)
    }

    /// Upper bound on any emitted speed for this simulator at the current multiplier.
    public var maximumSpeed: Double {
        let variation = plan.style == .steady ? 0 : 2.5 * plan.profile.speedVariation
        return cruiseSpeed * (1 + variation) * speedMultiplier
    }

    public func state(phase: TripPhase? = nil) -> TripState {
        let pos = position()
        let total = totalDistance
        let remaining = max(0, total - distance)
        // Turn texts only make sense in the planned direction, so return laps have none.
        let instr = isReturnLap ? nil : plan.instructions.first { $0.distance > distance + 1 }
        let p: TripPhase = phase ?? (isFinished ? .finished : (holdRemaining > 0 ? .stoppedAtStop : .running))
        return TripState(
            position: pos,
            speed: speed,
            heading: bearing(at: distance),
            progress: total > 0 ? min(1, distance / total) : 1,
            traveledDistance: distance,
            remainingDistance: remaining,
            totalDistance: total,
            eta: estimatedRemainingTime(),
            elapsed: elapsed,
            instruction: instr,
            distanceToInstruction: instr.map { max(0, $0.distance - distance) },
            phase: p,
            lap: lap,
            isReturning: isReturnLap,
            speedMultiplier: speedMultiplier
        )
    }

    /// Current emitted coordinate: route position plus the smoothed lateral offset.
    public func position() -> Coordinate {
        guard !points.isEmpty else { return plan.coordinates.first ?? Coordinate(latitude: 0, longitude: 0) }
        if isFinished, let last = points.last { return last.coordinate }
        let base = coordinate(at: distance)
        return Geodesy.offset(base, east: offsetEast, north: offsetNorth)
    }

    /// Lets a caller hand over an existing offset (e.g. idle drift while paused) so motion resumes smoothly.
    public mutating func setOffset(east: Double, north: Double) {
        offsetEast = east
        offsetNorth = north
    }

    public var currentOffset: (east: Double, north: Double) { (offsetEast, offsetNorth) }

    /// Brings the simulated traveler to rest (e.g. on pause), so motion resumes by accelerating from zero.
    public mutating func halt() { speed = 0 }

    // MARK: Stepping

    /// Advances the simulation by `dt` seconds (sub-stepped internally) and returns the new state.
    @discardableResult
    public mutating func step(dt: Double) -> TripState {
        guard dt > 0, !isFinished, points.count > 1 else { return state() }
        var remaining = dt
        while remaining > 1e-9 && !isFinished {
            let h = min(0.25, remaining)
            substep(h)
            remaining -= h
        }
        return state()
    }

    private mutating func substep(_ h: Double) {
        elapsed += h
        let profile = plan.profile
        speedNoise.step(dt: h, rng: &rng)
        lateralTarget.step(dt: h, rng: &rng)

        if holdRemaining > 0 {
            holdRemaining -= h
            speed = 0
            return
        }

        let total = totalDistance
        var target = cruiseSpeed
        if plan.style != .steady {
            let limit = 2.5 * profile.speedVariation
            target *= 1 + min(limit, max(-limit, speedNoise.value))
        }
        target *= speedMultiplier

        var cap = interpolate(curveLimit, at: distance)
        let decel = profile.deceleration
        if nextStop < stops.count {
            let x = stops[nextStop].distance - distance
            cap = min(cap, max(sqrt(2 * decel * max(0, x)), 0.4))
        }
        let toEnd = total - distance
        cap = min(cap, max(sqrt(2 * decel * max(0, toEnd)), 0.4))

        let desired = min(target, cap)
        var v1: Double
        if desired > speed {
            v1 = min(desired, speed + profile.acceleration * max(1, speedMultiplier) * h)
        } else {
            v1 = max(desired, speed - decel * h)
        }
        v1 = max(0, min(v1, cap))
        let ds = (speed + v1) / 2 * h

        if nextStop < stops.count, distance + ds >= stops[nextStop].distance {
            distance = stops[nextStop].distance
            holdRemaining = stops[nextStop].duration
            nextStop += 1
            speed = 0
        } else if distance + ds >= total {
            distance = total
            speed = 0
            finishLap()
            return
        } else {
            distance += ds
            speed = min(v1, interpolate(curveCap, at: distance))
        }
        updateOffset(h)
    }

    private mutating func updateOffset(_ h: Double) {
        // Desired offset: perpendicular (to the right of travel) by the OU amplitude, faded in near the ends.
        let maxAmp = plan.profile.lateralOffset.upperBound
        let amp = min(maxAmp, max(-maxAmp, lateralTarget.value))
        let fade = min(1, distance / 40, max(0, totalDistance - distance) / 40)
        let b = bearing(at: distance) * .pi / 180
        let rightE = cos(b), rightN = -sin(b)
        let wantE = rightE * amp * fade, wantN = rightN * amp * fade
        // Rate-limit offset motion to 10 % of current speed so it never adds visible jumps.
        let maxMove = 0.1 * speed * h
        let dE = wantE - offsetEast, dN = wantN - offsetNorth
        let d = sqrt(dE * dE + dN * dN)
        if d <= maxMove || d < 1e-9 {
            offsetEast = wantE; offsetNorth = wantN
        } else {
            offsetEast += dE / d * maxMove
            offsetNorth += dN / d * maxMove
        }
    }

    private mutating func finishLap() {
        guard plan.loop else {
            isFinished = true
            offsetEast = 0; offsetNorth = 0
            return
        }
        lap += 1
        if !isClosedRoute {
            // Open route: travel back along the same path (there and back again).
            points = RouteDensifier.densify(points.reversed().map(\.coordinate))
        }
        distance = 0
        speed = 0
        prepareLap()
    }

    /// Loops whose ends meet repeat as a circuit; open ones go there and back.
    private var isClosedRoute: Bool {
        points.count > 1 && Geodesy.distance(points[0].coordinate, points[points.count - 1].coordinate) < 1
    }

    private var isReturnLap: Bool { lap % 2 == 1 && !isClosedRoute }

    private mutating func prepareLap() {
        guard points.count > 1 else {
            isFinished = true
            return
        }
        let profile = plan.profile
        // Finite ceiling (150 m/s): straight segments have infinite radius, and ∞ − ∞ in
        // interpolation would produce NaN and silently disable braking.
        curveCap = points.map { min(Self.speedCeiling, sqrt(profile.maxLateralAcceleration * max(2, min($0.curvatureRadius, 1_000_000)))) }
        // Backward pass: braking-feasible curve limit.
        var lim = curveCap
        for i in stride(from: lim.count - 2, through: 0, by: -1) {
            let ds = points[i + 1].distance - points[i].distance
            lim[i] = min(lim[i], sqrt(lim[i + 1] * lim[i + 1] + 2 * profile.deceleration * ds))
        }
        curveLimit = lim
        stops = plan.naturalStops && plan.style != .steady ? generateStops() : []
        nextStop = 0
    }

    private mutating func generateStops() -> [Stop] {
        let profile = plan.profile
        let total = totalDistance
        var result: [Stop] = []
        var stopRng = SeededRandom(seed: seed &+ UInt64(lap) &* 7919)
        let reversed = isReturnLap
        for instr in plan.instructions {
            let s = reversed ? total - instr.distance : instr.distance
            guard s > 15, s < total - 15 else { continue }
            if stopRng.unit() < profile.maneuverStopProbability {
                result.append(Stop(distance: s, duration: stopRng.uniform(profile.stopDurations)))
            }
        }
        if let spacing = profile.spontaneousStopSpacing {
            var s = spacing * stopRng.uniform(0.5...1.5)
            while s < total - 15 {
                result.append(Stop(distance: s, duration: stopRng.uniform(profile.stopDurations)))
                s += spacing * stopRng.uniform(0.5...1.5)
            }
        }
        return result.sorted { $0.distance < $1.distance }
    }

    private func estimatedRemainingTime() -> Double {
        if isFinished { return 0 }
        let remaining = max(0, totalDistance - distance)
        let effective = max(0.1, cruiseSpeed * speedMultiplier * (plan.style == .steady ? 0.97 : 0.92))
        var t = remaining / effective + max(0, holdRemaining)
        if nextStop < stops.count {
            for stop in stops[nextStop...] { t += stop.duration }
        }
        return t
    }

    // MARK: Route lookup

    private func segmentIndex(for s: Double) -> Int {
        var lo = 0, hi = points.count - 1
        if s <= points[0].distance { return 0 }
        if s >= points[hi].distance { return max(0, hi - 1) }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].distance <= s { lo = mid } else { hi = mid }
        }
        return lo
    }

    private func interpolate(_ values: [Double], at s: Double) -> Double {
        guard values.count == points.count, points.count > 1 else { return values.first ?? .infinity }
        let i = segmentIndex(for: s)
        let d0 = points[i].distance, d1 = points[i + 1].distance
        let f = d1 > d0 ? min(1, max(0, (s - d0) / (d1 - d0))) : 0
        return values[i] + (values[i + 1] - values[i]) * f
    }

    func coordinate(at s: Double) -> Coordinate {
        guard points.count > 1 else { return points.first?.coordinate ?? Coordinate(latitude: 0, longitude: 0) }
        let i = segmentIndex(for: s)
        let a = points[i], b = points[i + 1]
        let f = b.distance > a.distance ? min(1, max(0, (s - a.distance) / (b.distance - a.distance))) : 0
        return Geodesy.interpolate(a.coordinate, b.coordinate, fraction: f)
    }

    func bearing(at s: Double) -> Double {
        guard points.count > 1 else { return 0 }
        let i = segmentIndex(for: s)
        return points[i].bearing
    }

    // MARK: Calibration

    /// Runs the whole trip offline (1 s ticks) and returns its duration in seconds.
    public static func simulatedDuration(plan: TripPlan, seed: UInt64, cruiseSpeed: Double, limit: Double = 172_800) -> Double {
        var p = plan
        p.loop = false
        var sim = MotionSimulator(plan: p, seed: seed, cruiseSpeed: cruiseSpeed)
        while !sim.isFinished && sim.elapsed < limit {
            sim.step(dt: 1)
        }
        return sim.elapsed
    }

    /// Bisection on cruise speed so the simulated duration matches `targetDuration`.
    public static func calibratedCruiseSpeed(plan: TripPlan, seed: UInt64, targetDuration: Double) -> Double {
        let lowerKmh = TravelMode.custom.speedRangeKmh.lowerBound
        let upperKmh = TravelMode.custom.speedRangeKmh.upperBound
        var lo = lowerKmh / 3.6, hi = upperKmh / 3.6
        if simulatedDuration(plan: plan, seed: seed, cruiseSpeed: hi) >= targetDuration { return hi }
        if simulatedDuration(plan: plan, seed: seed, cruiseSpeed: lo) <= targetDuration { return lo }
        for _ in 0..<22 {
            let mid = (lo + hi) / 2
            if simulatedDuration(plan: plan, seed: seed, cruiseSpeed: mid) > targetDuration { lo = mid } else { hi = mid }
            if hi - lo < 0.01 { break }
        }
        return (lo + hi) / 2
    }
}
