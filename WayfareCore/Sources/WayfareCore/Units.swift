import Foundation

public enum UnitSystem: String, Sendable, Codable, CaseIterable, Identifiable {
    case metric, imperial
    public var id: String { rawValue }

    public var speedUnit: String { self == .metric ? "km/h" : "mph" }

    /// Converts m/s into this system's speed unit.
    public func speed(fromMetersPerSecond v: Double) -> Double {
        self == .metric ? v * 3.6 : v * 2.236_936_3
    }

    /// Converts this system's speed unit into km/h.
    public func kmh(fromDisplaySpeed v: Double) -> Double {
        self == .metric ? v : v * 1.609_344
    }

    public func displaySpeed(fromKmh v: Double) -> Double {
        self == .metric ? v : v / 1.609_344
    }

    public func formatDistance(_ meters: Double) -> String {
        switch self {
        case .metric:
            if meters < 1000 { return "\(Int((meters / 10).rounded() * 10)) m" }
            return String(format: meters < 10_000 ? "%.1f km" : "%.0f km", meters / 1000)
        case .imperial:
            let feet = meters * 3.280_84
            if feet < 1000 { return "\(Int((feet / 10).rounded() * 10)) ft" }
            let miles = meters / 1609.344
            return String(format: miles < 10 ? "%.1f mi" : "%.0f mi", miles)
        }
    }
}

public enum DurationText {
    /// "45 s", "12 min", "1 h 05 min".
    public static func short(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s) s" }
        let m = (s + 30) / 60
        if m < 60 { return "\(m) min" }
        return String(format: "%d h %02d min", m / 60, m % 60)
    }
}
