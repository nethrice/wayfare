import Foundation
@preconcurrency import MapKit
import Observation
import WayfareCore

/// Search: raw coordinates and map links are parsed locally; everything else goes to MKLocalSearchCompleter.
@MainActor
@Observable
final class SearchModel: NSObject, MKLocalSearchCompleterDelegate {
    struct Completion: Identifiable, Hashable {
        let id = UUID()
        var title: String
        var subtitle: String
        fileprivate var completion: MKLocalSearchCompletion?
    }

    var query = "" {
        didSet { queryChanged() }
    }
    private(set) var parsed: ParsedLocation?
    private(set) var completions: [Completion] = []
    private(set) var isSearching = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func setRegion(center: Coordinate) {
        completer.region = MKCoordinateRegion(center: center.cl, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
    }

    private func queryChanged() {
        errorMessage = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        parsed = CoordinateParser.parse(trimmed)
        if trimmed.isEmpty || parsed != nil {
            completions = []
            completer.cancel()
            return
        }
        isSearching = true
        completer.queryFragment = trimmed
    }

    /// Resolves a completion into a coordinate and display name.
    func resolve(_ item: Completion) async -> (Coordinate, String)? {
        guard let completion = item.completion else { return nil }
        do {
            let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
            guard let mapItem = response.mapItems.first else { return nil }
            let c = mapItem.placemark.coordinate
            return (Coordinate(c), mapItem.name ?? item.title)
        } catch {
            errorMessage = "Search failed: \(error.localizedDescription). Check your connection and try again."
            return nil
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results.prefix(12).map { Completion(title: $0.title, subtitle: $0.subtitle, completion: $0) }
        MainActor.assumeIsolated {
            self.completions = Array(results)
            self.isSearching = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let message = (error as NSError).code == MKError.placemarkNotFound.rawValue ? nil : error.localizedDescription
        MainActor.assumeIsolated {
            self.isSearching = false
            self.completions = []
            if let message { self.errorMessage = "Search failed: \(message)" }
        }
    }
}
