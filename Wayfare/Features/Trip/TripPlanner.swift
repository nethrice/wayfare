import CoreLocation
import Foundation
@preconcurrency import MapKit
import Observation
import WayfareCore

extension Coordinate {
    init(_ c: CLLocationCoordinate2D) { self.init(latitude: c.latitude, longitude: c.longitude) }
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// One candidate route the user can pick.
struct RouteOption: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var coordinates: [Coordinate]
    var instructions: [TripInstruction]
    var distance: Double
    /// Apple's expected travel time in seconds (nil for straight lines).
    var appleETA: Double?
    var isStraightLine: Bool
}

/// Builds routes for a trip: start, up to 5 waypoints and a destination.
@MainActor
@Observable
final class TripPlanner {
    static let maxWaypoints = 5

    var start: RouteStop?
    var waypoints: [RouteStop] = []
    var destination: RouteStop?
    var mode: TravelMode = .walk {
        didSet { if oldValue != mode { speedKmh = mode.defaultSpeedKmh; invalidate() } }
    }
    var speedKmh: Double = TravelMode.walk.defaultSpeedKmh
    var loop = false
    private(set) var options: [RouteOption] = []
    var selectedOptionID: UUID?
    private(set) var isRouting = false
    private(set) var errorMessage: String?
    /// Identifies the newest route request; older ones are dropped when they finish.
    @ObservationIgnored private var requestID = 0

    var selectedOption: RouteOption? {
        options.first { $0.id == selectedOptionID } ?? options.first
    }

    var allStops: [RouteStop] {
        [start].compactMap { $0 } + waypoints + [destination].compactMap { $0 }
    }

    var canRoute: Bool { start != nil && destination != nil }

    func reset() {
        start = nil
        waypoints = []
        destination = nil
        errorMessage = nil
        invalidate()
    }

    /// Drops the current options and any request still in flight.
    func invalidate() {
        requestID += 1
        isRouting = false
        options = []
        selectedOptionID = nil
    }

    func addWaypoint(_ stop: RouteStop) {
        guard waypoints.count < Self.maxWaypoints else { return }
        waypoints.append(stop)
        invalidate()
    }

    /// Simulated duration estimate for an option, in seconds, honoring the speed style.
    func simulatedETA(for option: RouteOption, style: SpeedStyle) -> Double {
        if style == .matchETA, let apple = option.appleETA { return apple }
        let factor = style == .steady ? 0.97 : 0.9
        return option.distance / max(0.3, speedKmh / 3.6 * factor)
    }

    /// Calculates route options: MapKit directions (with alternates for single-leg trips) plus a straight line.
    func calculate() async {
        guard let start, let destination else { return }
        requestID += 1
        let request = requestID
        isRouting = true
        errorMessage = nil
        var failure: String?
        let points = [start] + waypoints + [destination]
        let straight = straightLine(points)
        var results: [RouteOption] = []
        do {
            if points.count == 2 {
                let routes = try await directions(from: start.coordinate, to: destination.coordinate, alternates: true)
                results = routes.enumerated().map { i, r in
                    option(from: [r], title: i == 0 ? "Fastest" : "Alternate \(i)")
                }
            } else {
                var legs: [MKRoute] = []
                for i in 0..<(points.count - 1) {
                    let leg = try await directions(from: points[i].coordinate, to: points[i + 1].coordinate, alternates: false)
                    guard let first = leg.first else { throw RoutingError.noRoute }
                    legs.append(first)
                }
                results = [option(from: legs, title: "Via \(points.count - 2) stop\(points.count == 3 ? "" : "s")")]
            }
        } catch {
            failure = "Apple Maps found no \(mode == .drive ? "driving" : "walking") route (\(error.localizedDescription)). The straight-line option still works."
            Log.trip.error("routing failed: \(error.localizedDescription)")
        }
        guard request == requestID else { return }
        isRouting = false
        errorMessage = failure
        results.append(straight)
        options = results
        selectedOptionID = results.first?.id
    }

    enum RoutingError: LocalizedError {
        case noRoute
        var errorDescription: String? { "no route between two of the stops" }
    }

    private func directions(from a: Coordinate, to b: Coordinate, alternates: Bool) async throws -> [MKRoute] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: a.cl))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: b.cl))
        request.transportType = mode == .drive || (mode == .custom && speedKmh >= 30) ? .automobile : .walking
        request.requestsAlternateRoutes = alternates
        let response = try await MKDirections(request: request).calculate()
        guard !response.routes.isEmpty else { throw RoutingError.noRoute }
        return response.routes
    }

    private func option(from legs: [MKRoute], title: String) -> RouteOption {
        var coords: [Coordinate] = []
        var instructions: [TripInstruction] = []
        var offset = 0.0
        var eta = 0.0
        for leg in legs {
            var legCoords = leg.polyline.coordinates.map(Coordinate.init)
            if let last = coords.last, let first = legCoords.first, Geodesy.distance(last, first) < 1 {
                legCoords.removeFirst()
            }
            coords.append(contentsOf: legCoords)
            var stepOffset = offset
            for step in leg.steps {
                stepOffset += step.distance
                let text = step.instructions.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    instructions.append(TripInstruction(distance: stepOffset, text: text, symbolName: Self.symbol(for: text)))
                }
            }
            offset += leg.distance
            eta += leg.expectedTravelTime
        }
        let length = Geodesy.length(of: coords)
        return RouteOption(title: title, coordinates: coords, instructions: instructions, distance: length, appleETA: eta, isStraightLine: false)
    }

    private func straightLine(_ points: [RouteStop]) -> RouteOption {
        let coords = points.map(\.coordinate)
        var instructions: [TripInstruction] = []
        var d = 0.0
        for i in 1..<max(1, coords.count) {
            d += Geodesy.distance(coords[i - 1], coords[i])
            let name = points[i].name
            instructions.append(TripInstruction(distance: d, text: i == coords.count - 1 ? "Arrive at \(name)" : "Head to \(name)", symbolName: i == coords.count - 1 ? "mappin.circle.fill" : "arrow.up"))
        }
        return RouteOption(title: "Straight line", coordinates: coords, instructions: instructions, distance: Geodesy.length(of: coords), appleETA: nil, isStraightLine: true)
    }

    static func symbol(for text: String) -> String {
        let t = text.lowercased()
        if t.contains("u-turn") || t.contains("make a u") { return "arrow.uturn.down" }
        if t.contains("roundabout") || t.contains("rotary") { return "arrow.triangle.turn.up.right.circle" }
        if t.contains("arrive") || t.contains("destination") { return "mappin.circle.fill" }
        if t.contains("slight left") || t.contains("bear left") || t.contains("keep left") { return "arrow.up.left" }
        if t.contains("slight right") || t.contains("bear right") || t.contains("keep right") { return "arrow.up.right" }
        if t.contains("left") { return "arrow.turn.up.left" }
        if t.contains("right") { return "arrow.turn.up.right" }
        if t.contains("merge") || t.contains("exit") { return "arrow.merge" }
        return "arrow.up"
    }
}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&coords, range: NSRange(location: 0, length: pointCount))
        return coords
    }
}
