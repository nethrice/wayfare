import Foundation

/// Subtle correlated wander around a fixed anchor (1–4 m), so a stationary
/// simulated position looks like real GPS jitter instead of a frozen point.
public struct IdleDrift: Sendable {
    public var anchor: Coordinate
    public private(set) var east: Double
    public private(set) var north: Double
    private var targetEast: OUProcess
    private var targetNorth: OUProcess
    private var rng: SeededRandom
    public let maxRadius: Double

    public init(anchor: Coordinate, seed: UInt64, maxRadius: Double = 4, startEast: Double = 0, startNorth: Double = 0) {
        self.anchor = anchor
        self.maxRadius = maxRadius
        self.east = startEast
        self.north = startNorth
        self.rng = SeededRandom(seed: seed)
        self.targetEast = OUProcess.with(stdDev: 1.6, correlationTime: 45)
        self.targetNorth = OUProcess.with(stdDev: 1.6, correlationTime: 45)
        targetEast.value = startEast
        targetNorth.value = startNorth
    }

    public var position: Coordinate { Geodesy.offset(anchor, east: east, north: north) }

    /// Advances the drift; the offset moves at most 0.25 m/s and stays within `maxRadius`.
    @discardableResult
    public mutating func step(dt: Double) -> Coordinate {
        guard dt > 0 else { return position }
        targetEast.step(dt: dt, rng: &rng)
        targetNorth.step(dt: dt, rng: &rng)
        var te = targetEast.value, tn = targetNorth.value
        let r = sqrt(te * te + tn * tn)
        if r > maxRadius { te *= maxRadius / r; tn *= maxRadius / r }
        let de = te - east, dn = tn - north
        let d = sqrt(de * de + dn * dn)
        let maxMove = 0.25 * dt
        if d <= maxMove { east = te; north = tn } else if d > 0 { east += de / d * maxMove; north += dn / d * maxMove }
        return position
    }
}
