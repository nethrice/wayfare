import XCTest
@testable import WayfareCore

final class ParserTests: XCTestCase {
    func assertCoord(_ input: String, _ lat: Double, _ lon: Double, label: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard let r = CoordinateParser.parse(input) else {
            return XCTFail("no parse for \(input)", file: file, line: line)
        }
        XCTAssertEqual(r.coordinate.latitude, lat, accuracy: 1e-5, input, file: file, line: line)
        XCTAssertEqual(r.coordinate.longitude, lon, accuracy: 1e-5, input, file: file, line: line)
        if let label { XCTAssertEqual(r.label, label, file: file, line: line) }
    }

    func testDecimal() {
        assertCoord("37.3349, -122.0090", 37.3349, -122.0090)
        assertCoord("37.3349,-122.0090", 37.3349, -122.0090)
        assertCoord("  37.3349 -122.0090 ", 37.3349, -122.0090)
        assertCoord("(51.5007, -0.1246)", 51.5007, -0.1246)
        assertCoord("35.6586 N, 139.7454 E", 35.6586, 139.7454)
        assertCoord("33.8688° S, 151.2093° E", -33.8688, 151.2093)
        assertCoord("40.7128 N 74.0060 W", 40.7128, -74.0060)
        assertCoord("-33.9; 18.4", -33.9, 18.4)
    }

    func testDMS() {
        assertCoord(#"37°20'05.6"N 122°00'32.4"W"#, 37.334889, -122.009)
        assertCoord("48°51′29.6″N 2°17′40.2″E", 48.858222, 2.2945)
        assertCoord("33°52.13'S 151°12.56'E", -33.868833, 151.209333)
    }

    func testRejectsInvalid() {
        XCTAssertNil(CoordinateParser.parse("coffee near me"))
        XCTAssertNil(CoordinateParser.parse("91.0, 10.0"))
        XCTAssertNil(CoordinateParser.parse("10.0, 181.0"))
        XCTAssertNil(CoordinateParser.parse(""))
        XCTAssertNil(CoordinateParser.parse("https://example.com/hello"))
    }

    func testGeoURI() {
        assertCoord("geo:37.786971,-122.399677", 37.786971, -122.399677)
        assertCoord("geo:37.786971,-122.399677;u=35", 37.786971, -122.399677)
        assertCoord("geo:0,0?q=34.99,-106.61(Treasure)", 34.99, -106.61, label: "Treasure")
    }

    func testAppleMapsLinks() {
        assertCoord("https://maps.apple.com/?ll=50.894967,4.341626&q=Atomium", 50.894967, 4.341626, label: "Atomium")
        assertCoord("https://maps.apple.com/?q=Mexican+Restaurant&sll=50.894967,4.341626&z=10", 50.894967, 4.341626)
        assertCoord("https://maps.apple.com/place?coordinate=37.3349,-122.0090&name=Apple%20Park", 37.3349, -122.0090, label: "Apple Park")
        assertCoord("maps.apple.com/?daddr=35.6586,139.7454", 35.6586, 139.7454)
    }

    func testGoogleMapsLinks() {
        assertCoord("https://www.google.com/maps/@40.7484405,-73.9856644,17z", 40.7484405, -73.9856644)
        assertCoord("https://www.google.com/maps/place/Eiffel+Tower/@48.8583701,2.2919064,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d48.8583701!4d2.2944813", 48.8583701, 2.2944813, label: "Eiffel Tower")
        assertCoord("https://maps.google.com/?q=51.5007,-0.1246", 51.5007, -0.1246)
        assertCoord("https://www.google.com/maps/search/?api=1&query=47.5951518,-122.3316393", 47.5951518, -122.3316393)
        assertCoord("https://www.google.com/maps/dir/?api=1&destination=34.0522,-118.2437", 34.0522, -118.2437)
        assertCoord("https://www.google.com/maps/place/35.6586,139.7454", 35.6586, 139.7454)
    }

    func testShortLinkDetection() {
        XCTAssertEqual(MapShortLink.url(in: "https://maps.app.goo.gl/AbC123?g_st=ic")?.absoluteString, "https://maps.app.goo.gl/AbC123?g_st=ic")
        XCTAssertEqual(MapShortLink.url(in: "Eiffel Tower\nhttp://maps.app.goo.gl/AbC123")?.absoluteString, "https://maps.app.goo.gl/AbC123")
        XCTAssertEqual(MapShortLink.url(in: "goo.gl/maps/xyz")?.absoluteString, "https://goo.gl/maps/xyz")
        XCTAssertEqual(MapShortLink.url(in: "https://maps.apple/p/xyz")?.absoluteString, "https://maps.apple/p/xyz")
        XCTAssertNil(MapShortLink.url(in: "https://maps.apple.com/?ll=1,2"))
        XCTAssertNil(MapShortLink.url(in: "https://goo.gl/other"))
        XCTAssertNil(MapShortLink.url(in: "https://example.com/maps.app.goo.gl/x"))
        XCTAssertNil(MapShortLink.url(in: "coffee near me"))
    }

    func testShortLinkDestinations() throws {
        func destination(_ s: String) throws -> MapShortLink.Destination? { MapShortLink.destination(of: try XCTUnwrap(URL(string: s))) }
        let tower = MapShortLink.Destination.location(ParsedLocation(coordinate: Coordinate(latitude: 48.5, longitude: 2.25), label: "Eiffel Tower"))
        XCTAssertEqual(try destination("https://www.google.com/maps/place/Eiffel+Tower/@48.1,2.1,17z/data=!3d48.5!4d2.25"), tower)
        XCTAssertEqual(try destination("https://consent.google.com/m?continue=https%3A%2F%2Fwww.google.com%2Fmaps%2Fplace%2FEiffel%2BTower%2F%4048.5%2C2.25%2C17z&gl=DE"), tower)
        XCTAssertEqual(try destination("https://www.google.com/maps/place/Eiffel+Tower,+Paris/data=!4m2!3m1!1s0x1:0x2"), .place("Eiffel Tower, Paris"))
        XCTAssertEqual(try destination("https://maps.google.com/?q=Eiffel+Tower,+Paris&ftid=0x1:0x2"), .place("Eiffel Tower, Paris"))
        XCTAssertNil(try destination("https://maps.app.goo.gl/AbC123"))
    }

    func testGPXRoundTrip() throws {
        let pts = [Coordinate(latitude: 1, longitude: 2), Coordinate(latitude: 1.001, longitude: 2.002), Coordinate(latitude: 1.002, longitude: 2.001)]
        let data = GPX.export(name: "Morning <loop> & more", points: pts)
        let doc = try GPX.parse(data)
        XCTAssertEqual(doc.name, "Morning <loop> & more")
        XCTAssertEqual(doc.path.count, 3)
        XCTAssertEqual(doc.path[1].latitude, 1.001, accuracy: 1e-7)
    }

    func testGPXRouteAndWaypoints() throws {
        let xml = """
        <?xml version="1.0"?>
        <gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">
          <wpt lat="10" lon="20"><name>Start</name></wpt>
          <rte><name>R</name><rtept lat="10.1" lon="20.1"><ele>12.5</ele></rtept><rtept lat="10.2" lon="20.2"/></rte>
        </gpx>
        """
        let doc = try GPX.parse(Data(xml.utf8))
        XCTAssertEqual(doc.waypoints.first?.name, "Start")
        XCTAssertEqual(doc.trackPoints.count, 2)
        XCTAssertEqual(doc.trackPoints.first?.elevation, 12.5)
        XCTAssertThrowsError(try GPX.parse(Data("<gpx></gpx>".utf8)))
        XCTAssertThrowsError(try GPX.parse(Data("not xml <<".utf8)))
    }

    func testUnits() {
        XCTAssertEqual(UnitSystem.metric.speed(fromMetersPerSecond: 10), 36, accuracy: 1e-9)
        XCTAssertEqual(UnitSystem.imperial.speed(fromMetersPerSecond: 10), 22.369363, accuracy: 1e-5)
        XCTAssertEqual(UnitSystem.metric.formatDistance(850), "850 m")
        XCTAssertEqual(UnitSystem.metric.formatDistance(2500), "2.5 km")
        XCTAssertEqual(DurationText.short(3900), "1 h 05 min")
    }
}
