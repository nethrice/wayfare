import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct GPXPoint: Sendable, Hashable {
    public var coordinate: Coordinate
    public var elevation: Double?
    public var time: Date?
    public var name: String?
}

public struct GPXDocument: Sendable, Hashable {
    public var name: String?
    public var waypoints: [GPXPoint]
    /// Track points of all segments, then route points, in file order.
    public var trackPoints: [GPXPoint]

    /// The best polyline to replay: track points if present, else route points, else waypoints.
    public var path: [Coordinate] {
        let pts = trackPoints.isEmpty ? waypoints : trackPoints
        return pts.map(\.coordinate)
    }
}

public enum GPXError: Error, Sendable, Equatable, LocalizedError {
    case malformed(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .malformed(let why): "This GPX file could not be read: \(why)."
        case .empty: "This GPX file has no track, route or waypoints."
        }
    }
}

public enum GPX {
    public static func parse(_ data: Data) throws -> GPXDocument {
        let delegate = GPXParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw GPXError.malformed(parser.parserError?.localizedDescription ?? "invalid XML")
        }
        let doc = GPXDocument(name: delegate.docName, waypoints: delegate.waypoints, trackPoints: delegate.track + delegate.route)
        if doc.trackPoints.isEmpty && doc.waypoints.isEmpty { throw GPXError.empty }
        return doc
    }

    /// Writes a GPX 1.1 document with one track.
    public static func export(name: String, points: [Coordinate], times: [Date]? = nil) -> Data {
        let iso = ISO8601DateFormatter()
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Wayfare" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>\(escape(name))</name></metadata>
          <trk><name>\(escape(name))</name><trkseg>

        """
        for (i, p) in points.enumerated() {
            xml += String(format: "      <trkpt lat=\"%.7f\" lon=\"%.7f\">", p.latitude, p.longitude)
            if let times, i < times.count { xml += "<time>\(iso.string(from: times[i]))</time>" }
            xml += "</trkpt>\n"
        }
        xml += "    </trkseg></trk>\n</gpx>\n"
        return Data(xml.utf8)
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private final class GPXParserDelegate: NSObject, XMLParserDelegate {
    var waypoints: [GPXPoint] = []
    var track: [GPXPoint] = []
    var route: [GPXPoint] = []
    var docName: String?
    private var current: GPXPoint?
    private var currentKind = ""
    private var text = ""
    private var depthInPoint = false
    private let iso = ISO8601DateFormatter()
    private let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = elementName.lowercased()
        text = ""
        if name == "wpt" || name == "trkpt" || name == "rtept" {
            guard let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) else { return }
            let c = Coordinate(latitude: lat, longitude: lon)
            guard c.isValid else { return }
            current = GPXPoint(coordinate: c)
            currentKind = name
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "ele": current?.elevation = Double(value)
        case "time": current?.time = iso.date(from: value) ?? isoFrac.date(from: value)
        case "name":
            if current != nil { current?.name = value } else if docName == nil, !value.isEmpty { docName = value }
        case "wpt", "trkpt", "rtept":
            if let p = current, currentKind == name {
                switch name {
                case "wpt": waypoints.append(p)
                case "trkpt": track.append(p)
                default: route.append(p)
                }
            }
            current = nil
        default: break
        }
        text = ""
    }
}
