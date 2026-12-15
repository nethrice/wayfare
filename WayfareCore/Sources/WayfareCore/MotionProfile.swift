import Foundation

public enum TravelMode: String, Sendable, Codable, CaseIterable, Identifiable {
    case walk, run, cycle, drive, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .walk: "Walk"
        case .run: "Run"
        case .cycle: "Cycle"
        case .drive: "Drive"
        case .custom: "Custom"
        }
    }

    public var symbolName: String {
        switch self {
        case .walk: "figure.walk"
        case .run: "figure.run"
        case .cycle: "bicycle"
        case .drive: "car.fill"
        case .custom: "slider.horizontal.3"
        }
    }

    /// Allowed cruise speeds in km/h.
    public var speedRangeKmh: ClosedRange<Double> {
        switch self {
        case .walk: 4.5...6
        case .run: 8...14
        case .cycle: 15...28
        case .drive: 30...130
        case .custom: 1...300
        }
    }

    public var defaultSpeedKmh: Double {
        switch self {
        case .walk: 5
        case .run: 10
        case .cycle: 20
        case .drive: 50
        case .custom: 40
        }
    }
}

public enum SpeedStyle: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Constant cruise speed (still with smooth acceleration and curve limits).
    case steady
    /// Cruise speed varied by an OU process plus natural stops.
    case natural
    /// Natural motion calibrated so the whole trip takes the Apple Maps ETA.
    case matchETA

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .steady: "Steady"
        case .natural: "Natural"
        case .matchETA: "Match Apple Maps ETA"
        }
    }
}

/// Physical parameters of a travel mode. All speeds in m/s, accelerations in m/s².
public struct MotionProfile: Sendable, Hashable, Codable {
    public var mode: TravelMode
    public var cruiseSpeed: Double
    public var acceleration: Double
    public var deceleration: Double
    public var maxLateralAcceleration: Double
    /// Relative std-dev of the cruise speed variation (0.08 = ±8 %).
    public var speedVariation: Double
    /// Correlated lateral offset range in meters (min, max amplitude).
    public var lateralOffset: ClosedRange<Double>

    public init(mode: TravelMode, cruiseSpeedKmh: Double? = nil) {
        self.mode = mode
        let kmh = min(max(cruiseSpeedKmh ?? mode.defaultSpeedKmh, mode.speedRangeKmh.lowerBound), mode.speedRangeKmh.upperBound)
        cruiseSpeed = kmh / 3.6
        switch mode {
        case .walk:
            acceleration = 0.6; deceleration = 0.8; maxLateralAcceleration = 1.0
            speedVariation = 0.08; lateralOffset = 1...3
        case .run:
            acceleration = 0.8; deceleration = 1.0; maxLateralAcceleration = 1.2
            speedVariation = 0.08; lateralOffset = 1...3
        case .cycle:
            acceleration = 1.0; deceleration = 1.5; maxLateralAcceleration = 1.5
            speedVariation = 0.10; lateralOffset = 1...2
        case .drive:
            acceleration = 2.5; deceleration = 3.5; maxLateralAcceleration = 2.5
            speedVariation = 0.12; lateralOffset = 1...2
        case .custom:
            // Scale between cycling and driving dynamics by speed.
            let fast = kmh >= 30
            acceleration = fast ? 2.5 : 1.0; deceleration = fast ? 3.5 : 1.5
            maxLateralAcceleration = fast ? 2.5 : 1.5
            speedVariation = 0.10; lateralOffset = 1...2
        }
    }

    public var cruiseSpeedKmh: Double { cruiseSpeed * 3.6 }

    /// Highest instantaneous speed the engine may ever produce for this profile at multiplier 1.
    public func maxSpeed(style: SpeedStyle) -> Double {
        switch style {
        case .steady: cruiseSpeed
        case .natural, .matchETA: cruiseSpeed * (1 + 2.5 * speedVariation)
        }
    }

    /// Range of natural stop durations (seconds) and how stops are placed.
    var stopDurations: ClosedRange<Double> {
        switch mode {
        case .drive, .custom: 5...45
        case .cycle: 4...20
        case .walk, .run: 3...15
        }
    }

    /// Probability that a maneuver point becomes a stop.
    var maneuverStopProbability: Double {
        switch mode {
        case .drive, .custom: 0.30
        case .cycle: 0.20
        case .walk, .run: 0.10
        }
    }

    /// Mean spacing in meters between spontaneous stops away from maneuvers (walkers pause occasionally).
    var spontaneousStopSpacing: Double? {
        switch mode {
        case .walk: 700
        case .run: 1500
        default: nil
        }
    }
}
