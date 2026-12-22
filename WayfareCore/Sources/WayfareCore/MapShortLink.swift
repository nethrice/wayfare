import Foundation

/// Recognizes shortened map links (what the Share button in Google Maps and Apple Maps produces) and
/// interprets the address they redirect to. Pure Foundation; the app does the network part.
public enum MapShortLink {
    public enum Destination: Sendable, Hashable {
        case location(ParsedLocation)
        /// The link names a place without coordinates, so it has to be searched for.
        case place(String)
    }

    private static let pattern = #"(?<![^\s])(?:https?://)?(?:maps\.app\.goo\.gl|goo\.gl/maps|maps\.apple)/[^\s]+"#

    /// The first short map link in `text`, always as https. Shared text may put the place name before it.
    public static func url(in text: String) -> URL? {
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var link = String(text[range])
        if let scheme = link.range(of: "://") { link = String(link[scheme.upperBound...]) }
        return URL(string: "https://" + link)
    }

    /// Interprets a redirect target; nil if it doesn't identify a place (yet).
    public static func destination(of url: URL) -> Destination? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        // Google may insert a consent page that carries the real address in `continue`.
        if url.host?.lowercased().hasPrefix("consent.") == true {
            guard let next = items.first(where: { $0.name == "continue" })?.value.flatMap({ URL(string: $0) }),
                  next.host?.lowercased().hasPrefix("consent.") != true else { return nil }
            return destination(of: next)
        }
        if let parsed = CoordinateParser.parse(url.absoluteString) { return .location(parsed) }
        let path = url.path(percentEncoded: true).removingPercentEncoding ?? url.path
        if let name = CoordinateParser.googlePlaceName(path) { return .place(name) }
        if let q = items.first(where: { $0.name == "q" || $0.name == "query" })?.value?.replacingOccurrences(of: "+", with: " "), !q.isEmpty {
            return .place(q)
        }
        return nil
    }
}
