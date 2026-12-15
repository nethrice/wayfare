import Foundation
import SwiftData
import WayfareCore

@Model
final class SavedPlace {
    var id: UUID
    var name: String
    var latitude: Double
    var longitude: Double
    var createdAt: Date

    init(name: String, coordinate: Coordinate) {
        id = UUID()
        self.name = name
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        createdAt = Date()
    }

    var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}

@Model
final class SavedRoute {
    var id: UUID
    var name: String
    var modeRaw: String
    var createdAt: Date
    /// JSON-encoded `[RouteStop]` (start, waypoints, destination).
    var stopsData: Data
    var distance: Double

    init(name: String, mode: TravelMode, stops: [RouteStop], distance: Double) {
        id = UUID()
        self.name = name
        modeRaw = mode.rawValue
        createdAt = Date()
        stopsData = (try? JSONEncoder().encode(stops)) ?? Data()
        self.distance = distance
    }

    var mode: TravelMode { TravelMode(rawValue: modeRaw) ?? .walk }
    var stops: [RouteStop] { (try? JSONDecoder().decode([RouteStop].self, from: stopsData)) ?? [] }
}

@Model
final class RecentLocation {
    var id: UUID
    var name: String
    var latitude: Double
    var longitude: Double
    var usedAt: Date

    init(name: String, coordinate: Coordinate) {
        id = UUID()
        self.name = name
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        usedAt = Date()
    }

    var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }

    static let limit = 30

    /// Inserts or refreshes a recent and trims the list to the last 30.
    @MainActor
    static func record(name: String, coordinate: Coordinate, in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<RecentLocation>(sortBy: [SortDescriptor(\.usedAt, order: .reverse)]))) ?? []
        if let existing = all.first(where: { Geodesy.distance($0.coordinate, coordinate) < 15 }) {
            existing.usedAt = Date()
            existing.name = name
        } else {
            context.insert(RecentLocation(name: name, coordinate: coordinate))
        }
        let sorted = ((try? context.fetch(FetchDescriptor<RecentLocation>(sortBy: [SortDescriptor(\.usedAt, order: .reverse)]))) ?? [])
        for old in sorted.dropFirst(limit) { context.delete(old) }
        try? context.save()
    }
}

/// A named point on a planned route.
struct RouteStop: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var coordinate: Coordinate
}
