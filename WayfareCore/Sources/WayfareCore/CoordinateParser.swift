import Foundation

/// Result of parsing user input or a shared map link.
public struct ParsedLocation: Sendable, Hashable {
    public var coordinate: Coordinate
    public var label: String?

    public init(coordinate: Coordinate, label: String? = nil) {
        self.coordinate = coordinate
        self.label = label
    }
}

/// Parses raw coordinates (decimal, with hemispheres, DMS/DM), `geo:` URIs,
/// Apple Maps links and Google Maps links. Pure Foundation; no network.
public enum CoordinateParser {
    public static func parse(_ raw: String) -> ParsedLocation? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("geo:") { return parseGeoURI(text) }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("maps.") || lower.hasPrefix("www.google") || lower.hasPrefix("google.") || lower.hasPrefix("maps://") || lower.hasPrefix("comgooglemaps://") {
            return parseLink(text)
        }
        if let c = parseDecimal(text) { return ParsedLocation(coordinate: c) }
        if let c = parseDMS(text) { return ParsedLocation(coordinate: c) }
        return nil
    }

    // MARK: Decimal

    private static let decimalPattern = #"^\(?\s*([+-]?\d{1,3}(?:[.]\d+)?)\s*°?\s*([NSns])?\s*(?:,|;|\s)\s*([+-]?\d{1,3}(?:[.]\d+)?)\s*°?\s*([EWew])?\s*\)?$"#

    public static func parseDecimal(_ text: String) -> Coordinate? {
        guard let m = firstMatch(decimalPattern, in: text), m.count == 5,
              var lat = m[1].flatMap(Double.init), var lon = m[3].flatMap(Double.init) else { return nil }
        if let h = m[2]?.uppercased(), h == "S" { lat = -abs(lat) }
        if let h = m[4]?.uppercased(), h == "W" { lon = -abs(lon) }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    // MARK: Degrees, minutes, seconds

    private static let dmsComponent = #"(\d{1,3}(?:[.]\d+)?)\s*[°º˚]\s*(?:(\d{1,2}(?:[.]\d+)?)\s*['′’]\s*)?(?:(\d{1,2}(?:[.]\d+)?)\s*(?:"|″|”|'')\s*)?([NSEWnsew])"#

    public static func parseDMS(_ text: String) -> Coordinate? {
        let matches = allMatches(dmsComponent, in: text)
        guard matches.count == 2 else { return nil }
        var lat: Double?
        var lon: Double?
        for m in matches {
            guard let d = m[1].flatMap(Double.init) else { return nil }
            let mins = m[2].flatMap(Double.init) ?? 0
            let secs = m[3].flatMap(Double.init) ?? 0
            guard mins < 60, secs < 60 else { return nil }
            var value = d + mins / 60 + secs / 3600
            let hemi = (m[4] ?? "").uppercased()
            if hemi == "S" || hemi == "W" { value = -value }
            if hemi == "N" || hemi == "S" { lat = value } else { lon = value }
        }
        guard let lat, let lon else { return nil }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    // MARK: URIs and links

    static func parseGeoURI(_ text: String) -> ParsedLocation? {
        // geo:lat,lon[,alt][;u=..][?q=label]
        let body = text.dropFirst(4)
        let coordPart = body.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let fields = coordPart.split(separator: ";").first.map { $0.split(separator: ",") } ?? []
        guard fields.count >= 2, let lat = Double(fields[0]), let lon = Double(fields[1]) else { return nil }
        let c = Coordinate(latitude: lat, longitude: lon)
        guard c.isValid else { return nil }
        var label: String?
        if let q = URLComponents(string: "geo://x?" + (body.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""))?.queryItems?.first(where: { $0.name == "q" })?.value {
            if c.latitude == 0 && c.longitude == 0, let inner = parseDecimal(q.components(separatedBy: "(").first ?? q) {
                return ParsedLocation(coordinate: inner, label: labelInParens(q))
            }
            label = labelInParens(q) ?? q
        }
        return ParsedLocation(coordinate: c, label: label)
    }

    static func labelInParens(_ s: String) -> String? {
        guard let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")"), open < close else { return nil }
        let inner = s[s.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        return inner.isEmpty ? nil : inner
    }

    static func parseLink(_ raw: String) -> ParsedLocation? {
        var text = raw
        if !text.lowercased().hasPrefix("http") && !text.contains("://") { text = "https://" + text }
        guard let comps = URLComponents(string: text) else { return nil }
        let items = comps.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name.lowercased() == name }?.value }
        let host = comps.host?.lowercased() ?? ""
        let isApple = host.contains("maps.apple.com") || comps.scheme == "maps"
        let label = item("q").flatMap { parseDecimal($0) == nil ? $0 : nil } ?? item("name")

        if isApple {
            for key in ["ll", "coordinate", "sll", "daddr", "q", "address"] {
                if let v = item(key), let c = parseDecimal(v) { return ParsedLocation(coordinate: c, label: label) }
            }
            return nil
        }

        // Google: prefer exact place pin (!3d<lat>!4d<lon>), then @lat,lon, then query parameters.
        let path = comps.percentEncodedPath.removingPercentEncoding ?? comps.path
        if let m = firstMatch(#"!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)"#, in: text),
           let lat = m[1].flatMap(Double.init), let lon = m[2].flatMap(Double.init) {
            let c = Coordinate(latitude: lat, longitude: lon)
            if c.isValid { return ParsedLocation(coordinate: c, label: googlePlaceName(path) ?? label) }
        }
        for key in ["q", "query", "ll", "center", "destination", "daddr", "viewpoint"] {
            if let v = item(key), let c = parseDecimal(v.replacingOccurrences(of: "loc:", with: "")) {
                return ParsedLocation(coordinate: c, label: googlePlaceName(path))
            }
        }
        if let m = firstMatch(#"@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)"#, in: path),
           let lat = m[1].flatMap(Double.init), let lon = m[2].flatMap(Double.init) {
            let c = Coordinate(latitude: lat, longitude: lon)
            if c.isValid { return ParsedLocation(coordinate: c, label: googlePlaceName(path) ?? label) }
        }
        if let m = firstMatch(#"/(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)"#, in: path),
           let lat = m[1].flatMap(Double.init), let lon = m[2].flatMap(Double.init) {
            let c = Coordinate(latitude: lat, longitude: lon)
            if c.isValid { return ParsedLocation(coordinate: c, label: nil) }
        }
        return nil
    }

    static func googlePlaceName(_ path: String) -> String? {
        guard let range = path.range(of: "/place/") else { return nil }
        let rest = path[range.upperBound...]
        guard let name = rest.split(separator: "/").first else { return nil }
        let cleaned = name.replacingOccurrences(of: "+", with: " ")
        return cleaned.isEmpty || cleaned.hasPrefix("@") ? nil : cleaned
    }

    // MARK: Regex helpers

    private static func firstMatch(_ pattern: String, in text: String) -> [String?]? {
        allMatches(pattern, in: text).first
    }

    private static func allMatches(_ pattern: String, in text: String) -> [[String?]] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
        }
    }
}
