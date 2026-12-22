import Foundation
import WayfareCore

/// Follows a short map link's redirects by hand, stopping at the first address that names a place, so the
/// map page itself is never loaded.
enum ShortLinkResolver {
    private static let maxRedirects = 5

    static func resolve(_ link: URL) async -> MapShortLink.Destination? {
        let session = URLSession(configuration: .ephemeral, delegate: RedirectBlocker(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var current = link
        for _ in 0..<maxRedirects {
            var request = URLRequest(url: current, timeoutInterval: 10)
            // Phone browsers may get an "open in app" page instead of a redirect.
            request.setValue("wayfare", forHTTPHeaderField: "User-Agent")
            guard let (_, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location"),
                  let next = URL(string: location, relativeTo: current)?.absoluteURL else { return nil }
            if let destination = MapShortLink.destination(of: next) { return destination }
            guard next.scheme == "https" else { return nil }
            current = next
        }
        return nil
    }
}

private final class RedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
