import XCTest
@testable import WayfareCore

final class MotionTests: XCTestCase {
    /// A ~3.2 km route with straights, two right-angle corners and a gentle arc.
    static func sampleRoute() -> [Coordinate] {
        var pts: [Coordinate] = []
        var c = Coordinate(latitude: 37.7749, longitude: -122.4194)
        pts.append(c)
        func go(_ bearing: Double, _ meters: Double) {
            c = Geodesy.destination(from: c, bearing: bearing, distance: meters)
            pts.append(c)
        }
        go(0, 800)
        go(90, 600)
        for i in 1...18 { go(90 + Double(i) * 5, 40) } // 90° arc, r ≈ 458 m
        go(180, 400)
        go(270, 500)
        return pts
    }

    static func instructions(for route: [Coordinate]) -> [TripInstruction] {
        [TripInstruction(distance: 800, text: "Turn right", symbolName: "arrow.turn.up.right"),
         TripInstruction(distance: 1400, text: "Keep right", symbolName: "arrow.up.right"),
         TripInstruction(distance: Geodesy.length(of: route) - 500, text: "Turn right", symbolName: "arrow.turn.up.right")]
    }

    func plan(_ mode: TravelMode, style: SpeedStyle = .natural, stops: Bool = true, target: Double? = nil) -> TripPlan {
        let route = Self.sampleRoute()
        return TripPlan(coordinates: route, instructions: Self.instructions(for: route), profile: MotionProfile(mode: mode),
                        style: style, naturalStops: stops, targetDuration: target)
    }

    func run(_ sim: inout MotionSimulator, dt: Double = 1, limit: Int = 100_000, each: (TripState, TripState) -> Void) {
        var prev = sim.state()
        var n = 0
        while !sim.isFinished && n < limit {
            let s = sim.step(dt: dt)
            each(prev, s)
            prev = s
            n += 1
        }
    }

    func testDensifySpacingAndLength() {
        let route = Self.sampleRoute()
        let pts = RouteDensifier.densify(route, spacing: 3)
        XCTAssertGreaterThan(pts.count, 900)
        XCTAssertEqual(pts.last?.distance ?? 0, Geodesy.length(of: route), accuracy: 0.5)
        for i in 1..<pts.count {
            let gap = pts[i].distance - pts[i - 1].distance
            XCTAssertLessThanOrEqual(gap, 3.01)
            XCTAssertGreaterThan(gap, 0)
        }
        XCTAssertEqual(pts.first?.coordinate, route.first)
        XCTAssertEqual(pts.last?.coordinate, route.last)
    }

    func testConsecutiveFixesRespectMaxSpeed() {
        for mode in TravelMode.allCases {
            for style in [SpeedStyle.steady, .natural] {
                var sim = MotionSimulator(plan: plan(mode, style: style), seed: 42)
                let maxSpeed = sim.maximumSpeed
                run(&sim) { a, b in
                    let d = Geodesy.distance(a.position, b.position)
                    XCTAssertLessThanOrEqual(d, maxSpeed * 1 * 1.2 + 1e-6, "\(mode) \(style) jumped \(d) m at t=\(b.elapsed)")
                }
                XCTAssertTrue(sim.isFinished, "\(mode) \(style) did not finish")
            }
        }
    }

    func testSpeedNeverExceedsCurveCap() {
        for mode in [TravelMode.drive, .cycle, .custom] {
            var sim = MotionSimulator(plan: plan(mode), seed: 7)
            sim.speedMultiplier = 4
            var p = sim.state()
            while !sim.isFinished {
                p = sim.step(dt: 1)
                let cap = sim.curveSpeedLimit(atDistance: p.traveledDistance)
                XCTAssertLessThanOrEqual(p.speed, cap * 1.05 + 1e-9, "\(mode) at \(p.traveledDistance) m")
            }
        }
    }

    func testTightCornerSlowsDriving() {
        let start = Coordinate(latitude: 48.0, longitude: 11.0)
        let corner = Geodesy.destination(from: start, bearing: 0, distance: 600)
        let end = Geodesy.destination(from: corner, bearing: 90, distance: 600)
        var sim = MotionSimulator(plan: TripPlan(coordinates: [start, corner, end], profile: MotionProfile(mode: .drive, cruiseSpeedKmh: 100), style: .steady, naturalStops: false), seed: 1)
        var minNearCorner = Double.infinity
        var maxSeen = 0.0
        while !sim.isFinished {
            let s = sim.step(dt: 1)
            maxSeen = max(maxSeen, s.speed)
            if abs(s.traveledDistance - 600) < 10 { minNearCorner = min(minNearCorner, s.speed) }
        }
        XCTAssertGreaterThan(maxSeen, 25)
        XCTAssertLessThan(minNearCorner, 12, "car should brake for a right-angle turn")
    }

    func testTripEndsExactlyAtDestination() {
        for mode in TravelMode.allCases {
            var sim = MotionSimulator(plan: plan(mode), seed: 3)
            run(&sim) { _, _ in }
            let final = sim.state()
            XCTAssertEqual(final.phase, .finished)
            XCTAssertEqual(final.position, Self.sampleRoute().last)
            XCTAssertEqual(final.speed, 0)
            XCTAssertEqual(final.remainingDistance, 0, accuracy: 1e-9)
            XCTAssertEqual(final.progress, 1, accuracy: 1e-9)
        }
    }

    func testStartsAndStopsSmoothly() {
        var sim = MotionSimulator(plan: plan(.drive, stops: false), seed: 9)
        let first = sim.step(dt: 1)
        XCTAssertLessThanOrEqual(first.speed, MotionProfile(mode: .drive).acceleration * 1.0 + 1e-9)
        var speeds: [Double] = []
        run(&sim) { _, b in speeds.append(b.speed) }
        // Approaching the end the car decelerates rather than stopping dead from cruise.
        let tail = Array(speeds.suffix(3))
        XCTAssertTrue(tail.allSatisfy { $0 < 12 }, "tail speeds \(tail)")
        XCTAssertEqual(speeds.last, 0)
    }

    func testMatchETAWithinTenPercent() {
        for (mode, target) in [(TravelMode.drive, 420.0), (.walk, 2600.0), (.cycle, 700.0)] {
            let p = plan(mode, style: .matchETA, target: target)
            var sim = MotionSimulator(plan: p, seed: 11)
            run(&sim) { _, _ in }
            XCTAssertEqual(sim.elapsed, target, accuracy: target * 0.10, "\(mode)")
        }
    }

    func testDeterministicWithSeed() {
        var a = MotionSimulator(plan: plan(.drive), seed: 5)
        var b = MotionSimulator(plan: plan(.drive), seed: 5)
        for _ in 0..<200 {
            XCTAssertEqual(a.step(dt: 1), b.step(dt: 1))
        }
    }

    func testNaturalStopsHappenForDriving() {
        var stoppedTicks = 0
        var found = false
        for seed in UInt64(1)...20 where !found {
            var sim = MotionSimulator(plan: plan(.drive), seed: seed)
            stoppedTicks = 0
            run(&sim) { _, b in if b.phase == .stoppedAtStop { stoppedTicks += 1 } }
            found = stoppedTicks >= 4
        }
        XCTAssertTrue(found, "expected at least one natural stop across seeds")
        var steady = MotionSimulator(plan: plan(.drive, style: .natural, stops: false), seed: 1)
        run(&steady) { _, b in XCTAssertNotEqual(b.phase, .stoppedAtStop) }
    }

    func testLateralOffsetStaysSmall() {
        var sim = MotionSimulator(plan: plan(.walk), seed: 21)
        while !sim.isFinished {
            sim.step(dt: 1)
            let off = sim.currentOffset
            XCTAssertLessThanOrEqual((off.east * off.east + off.north * off.north).squareRoot(), 3.0001)
        }
    }

    func testLoopKeepsGoingWithoutJumps() {
        var p = plan(.drive, stops: false)
        p.loop = true
        var sim = MotionSimulator(plan: p, seed: 2)
        let maxSpeed = sim.maximumSpeed
        var prev = sim.state()
        for _ in 0..<1500 {
            let s = sim.step(dt: 1)
            XCTAssertLessThanOrEqual(Geodesy.distance(prev.position, s.position), maxSpeed * 1.2)
            prev = s
        }
        XCTAssertFalse(sim.isFinished)
        XCTAssertGreaterThanOrEqual(sim.lap, 1)
    }

    func testReturnLapOfOpenLoopIsMarkedAndHasNoInstructions() {
        var p = plan(.drive, stops: false)
        p.loop = true
        var sim = MotionSimulator(plan: p, seed: 2)
        XCTAssertFalse(sim.state().isReturning)
        XCTAssertNotNil(sim.state().instruction)
        while sim.lap < 1 { sim.step(dt: 1) }
        XCTAssertTrue(sim.state().isReturning)
        XCTAssertNil(sim.state().instruction)
        while sim.lap < 2 { sim.step(dt: 1) }
        XCTAssertFalse(sim.state().isReturning)
        XCTAssertNotNil(sim.state().instruction)
    }

    func testClosedLoopNeverReturns() {
        var p = plan(.drive, stops: false)
        p.coordinates.append(p.coordinates[0])
        p.loop = true
        var sim = MotionSimulator(plan: p, seed: 2)
        while sim.lap < 1 { sim.step(dt: 1) }
        XCTAssertFalse(sim.state().isReturning)
        XCTAssertNotNil(sim.state().instruction)
    }

    func testPauseBringsSpeedToZero() async {
        let engine = SimulationEngine(plan: plan(.drive, stops: false), seed: 9)
        let stream = await engine.start()
        for await state in stream where state.speed > 0 { break }
        await engine.pause()
        await engine.resume()
        let speed = await engine.currentState.speed
        XCTAssertEqual(speed, 0)
        await engine.stop()
    }

    func testInstructionsAdvance() {
        var sim = MotionSimulator(plan: plan(.drive, stops: false), seed: 4)
        XCTAssertEqual(sim.state().instruction?.distance, 800)
        while sim.state().traveledDistance < 900 { sim.step(dt: 1) }
        XCTAssertEqual(sim.state().instruction?.distance, 1400)
    }

    func testIdleDriftBounded() {
        var d = IdleDrift(anchor: Coordinate(latitude: 10, longitude: 20), seed: 8)
        var prev = d.position
        var maxR = 0.0
        for _ in 0..<3600 {
            let p = d.step(dt: 1)
            XCTAssertLessThanOrEqual(Geodesy.distance(prev, p), 0.26)
            maxR = max(maxR, Geodesy.distance(d.anchor, p))
            prev = p
        }
        XCTAssertLessThanOrEqual(maxR, 4.01)
        XCTAssertGreaterThan(maxR, 0.5)
    }

    func testOUProcessStationaryStdDev() {
        var rng = SeededRandom(seed: 1)
        var ou = OUProcess.with(stdDev: 0.1, correlationTime: 10)
        var sum = 0.0, sumSq = 0.0
        let n = 200_000
        for _ in 0..<n {
            let v = ou.step(dt: 1, rng: &rng)
            sum += v; sumSq += v * v
        }
        let mean = sum / Double(n)
        let sd = (sumSq / Double(n) - mean * mean).squareRoot()
        XCTAssertEqual(sd, 0.1, accuracy: 0.01)
        XCTAssertEqual(mean, 0, accuracy: 0.01)
    }

    func testEngineEmitsStates() async {
        let route = [Coordinate(latitude: 0, longitude: 0), Geodesy.destination(from: Coordinate(latitude: 0, longitude: 0), bearing: 45, distance: 30)]
        let engine = SimulationEngine(plan: TripPlan(coordinates: route, profile: MotionProfile(mode: .walk), style: .steady, naturalStops: false), seed: 1)
        let stream = await engine.start()
        var count = 0
        for await state in stream {
            count += 1
            if count >= 3 {
                XCTAssertGreaterThan(state.traveledDistance, 0)
                await engine.stop()
            }
        }
        XCTAssertGreaterThanOrEqual(count, 3)
    }
}
