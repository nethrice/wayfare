import Foundation

/// Deterministic, seedable RNG (SplitMix64). Not for cryptography.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform double in [0, 1).
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    public mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    /// Standard normal sample (Box-Muller).
    public mutating func gaussian() -> Double {
        let u1 = max(unit(), 1e-12), u2 = unit()
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
}

/// Ornstein-Uhlenbeck process: mean-reverting correlated noise.
/// dx = theta * (mu - x) dt + sigma * sqrt(dt) * N(0,1)
public struct OUProcess: Sendable {
    public var value: Double
    public var mean: Double
    public var theta: Double
    public var sigma: Double

    public init(mean: Double = 0, theta: Double, sigma: Double, initial: Double? = nil) {
        self.mean = mean
        self.theta = theta
        self.sigma = sigma
        self.value = initial ?? mean
    }

    /// Stationary standard deviation sigma / sqrt(2 theta).
    public var stationaryStdDev: Double { sigma / sqrt(2 * theta) }

    /// Builds a process whose stationary standard deviation equals `stdDev` and whose
    /// correlation time is `tau` seconds.
    public static func with(stdDev: Double, correlationTime tau: Double, mean: Double = 0) -> OUProcess {
        let theta = 1 / max(tau, 0.001)
        return OUProcess(mean: mean, theta: theta, sigma: stdDev * sqrt(2 * theta))
    }

    @discardableResult
    public mutating func step(dt: Double, rng: inout SeededRandom) -> Double {
        guard dt > 0 else { return value }
        // Exact discretization keeps the process stable for any dt.
        let decay = exp(-theta * dt)
        let sd = stationaryStdDev * sqrt(1 - decay * decay)
        value = mean + (value - mean) * decay + sd * rng.gaussian()
        return value
    }
}
