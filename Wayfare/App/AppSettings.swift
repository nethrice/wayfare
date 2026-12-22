import Foundation
import Observation
import WayfareCore

enum MapStyleChoice: String, CaseIterable, Identifiable {
    case standard, hybrid, imagery
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: "Standard"
        case .hybrid: "Hybrid"
        case .imagery: "Satellite"
        }
    }
    var symbol: String {
        switch self {
        case .standard: "map"
        case .hybrid: "map.fill"
        case .imagery: "globe.americas.fill"
        }
    }
}

/// User preferences persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    var units: UnitSystem { didSet { defaults.set(units.rawValue, forKey: "units") } }
    var idleDrift: Bool { didSet { defaults.set(idleDrift, forKey: "idleDrift") } }
    var extraKeepAlive: Bool { didSet { defaults.set(extraKeepAlive, forKey: "extraKeepAlive") } }
    var showLocationIndicator: Bool { didSet { defaults.set(showLocationIndicator, forKey: "showLocationIndicator") } }
    var naturalStops: Bool { didSet { defaults.set(naturalStops, forKey: "naturalStops") } }
    var speedStyle: SpeedStyle { didSet { defaults.set(speedStyle.rawValue, forKey: "speedStyle") } }
    var mapStyle: MapStyleChoice { didSet { defaults.set(mapStyle.rawValue, forKey: "mapStyle") } }
    var portOverrideText: String { didSet { defaults.set(portOverrideText, forKey: "portOverride") } }
    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: "onboarded") } }

    init() {
        let metricDefault = Locale.current.measurementSystem == .metric || Locale.current.measurementSystem == .uk ? UnitSystem.metric : .imperial
        units = UnitSystem(rawValue: defaults.string(forKey: "units") ?? "") ?? (Locale.current.measurementSystem == .us ? .imperial : metricDefault)
        idleDrift = defaults.object(forKey: "idleDrift") as? Bool ?? true
        extraKeepAlive = defaults.bool(forKey: "extraKeepAlive")
        showLocationIndicator = defaults.object(forKey: "showLocationIndicator") as? Bool ?? true
        naturalStops = defaults.object(forKey: "naturalStops") as? Bool ?? true
        speedStyle = SpeedStyle(rawValue: defaults.string(forKey: "speedStyle") ?? "") ?? .natural
        mapStyle = MapStyleChoice(rawValue: defaults.string(forKey: "mapStyle") ?? "") ?? .standard
        portOverrideText = defaults.string(forKey: "portOverride") ?? ""
        hasCompletedOnboarding = defaults.bool(forKey: "onboarded")
    }

    var portOverride: UInt16? {
        let trimmed = portOverrideText.trimmingCharacters(in: .whitespaces)
        guard let p = UInt16(trimmed), p > 0 else { return nil }
        return p
    }
}
