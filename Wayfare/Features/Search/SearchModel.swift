import Foundation
@preconcurrency import MapKit
import Observation
import WayfareCore

/// Search: raw coordinates and full map links are parsed locally, short map links are resolved over the
/// network, and everything else goes to MKLocalSearchCompleter.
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

    @ObservationIgnored private var linkTask: Task<Void, Never>?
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
        isSearching = false
        linkTask?.cancel()
        linkTask = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        parsed = CoordinateParser.parse(trimmed)
        if trimmed.isEmpty || parsed != nil {
            completions = []
            completer.cancel()
            return
        }
        isSearching = true
        if let link = MapShortLink.url(in: trimmed) {
            completions = []
            completer.cancel()
            completer.queryFragment = ""
            linkTask = Task { await openShortLink(link) }
            return
        }
        completer.queryFragment = trimmed
    }

    private func openShortLink(_ link: URL) async {
        let destination = await ShortLinkResolver.resolve(link)
        guard !Task.isCancelled else { return }
        switch destination {
        case .location(let location):
            parsed = location
            isSearching = false
        case .place(let name):
            // No coordinates in the link: offer search results for the place instead.
            completer.queryFragment = name
        case nil:
            isSearching = false
            errorMessage = "This map link could not be opened. Check your connection, or paste the coordinates instead."
        }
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
