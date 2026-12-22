@preconcurrency import CoreLocation
import Foundation
@preconcurrency import MapKit
import Observation
import SwiftData
import SwiftUI
import WayfareCore

struct PinSelection: Equatable, Identifiable {
    let id = UUID()
    var coordinate: Coordinate
    var name: String?
    var address: String?
    var isResolving = true
}

enum ActiveSheet: String, Identifiable {
    case connection, library, settings, onboarding
    var id: String { rawValue }
}

enum SheetContext: Equatable {
    case idle, searching, pin, planning, trip
}

@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    let connection: ConnectionManager
    let planner = TripPlanner()
    let runner = TripRunner()
    let search = SearchModel()
    let isDemo: Bool

    var cameraPosition: MapCameraPosition = .automatic
    var simulatedPosition: Coordinate?
    var selectedPin: PinSelection?
    var isPlanning = false
    var activeSheet: ActiveSheet?
    var sheetDetent: PresentationDetent = .height(120)
    var pendingPairingData: Data?
    var alertMessage: String?

    // Haptic triggers
    var pinDropCount = 0
    var teleportCount = 0
    var tripStartCount = 0
    var stopCount = 0

    @ObservationIgnored private var driftTask: Task<Void, Never>?
    @ObservationIgnored private var driftState: IdleDrift?
    @ObservationIgnored var modelContext: ModelContext?

    init(demo: Bool) {
        isDemo = demo
        let settings = AppSettings()
        self.settings = settings
        connection = ConnectionManager(backend: BackendFactory.make(demo: demo), demo: demo)
        connection.settings = { [unowned settings] in (settings.extraKeepAlive, settings.showLocationIndicator, settings.portOverride) }
        runner.onPosition = { [weak self] c in
            guard let self else { return }
            self.simulatedPosition = c
            Task { await self.connection.send(c) }
        }
        runner.onFinish = { [weak self] c in
            self?.holdPosition(at: c)
        }
    }

    var sheetContext: SheetContext {
        if runner.isRunning || runner.state != nil { return .trip }
        if isPlanning { return .planning }
        if !search.query.isEmpty { return .searching }
        if selectedPin != nil { return .pin }
        return .idle
    }

    var isSimulating: Bool { connection.isSimulating }

    // MARK: Selection

    func select(_ coordinate: Coordinate, name: String? = nil) {
        pinDropCount += 1
        let pin = PinSelection(coordinate: coordinate, name: name, address: nil, isResolving: true)
        let pinID = pin.id
        selectedPin = pin
        sheetDetent = .medium
        Task {
            let place = await Geocoding.describe(coordinate)
            guard var current = selectedPin, current.id == pinID else { return }
            current.name = name ?? place.name
            current.address = place.address
            current.isResolving = false
            selectedPin = current
        }
    }

    func focus(_ coordinate: Coordinate, span: Double = 0.01) {
        withAnimation(.smooth) {
            cameraPosition = .region(MKCoordinateRegion(center: coordinate.cl, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
        }
    }

    // MARK: Teleport and hold

    func teleport(to coordinate: Coordinate, name: String) {
        runner.stop()
        isPlanning = false
        teleportCount += 1
        simulatedPosition = coordinate
        if let modelContext { RecentLocation.record(name: name, coordinate: coordinate, in: modelContext) }
        Log.location.info(String(format: "Teleport to %.5f, %.5f", coordinate.latitude, coordinate.longitude))
        holdPosition(at: coordinate)
        sheetDetent = .height(120)
    }

    /// Keeps the simulated location at a point, with subtle idle drift if enabled.
    func holdPosition(at coordinate: Coordinate) {
        driftTask?.cancel()
        simulatedPosition = coordinate
        Task { await connection.send(coordinate) }
        guard settings.idleDrift else { return }
        driftState = IdleDrift(anchor: coordinate, seed: UInt64.random(in: 1...UInt64.max))
        driftTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, var drift = self.driftState else { return }
                let p = drift.step(dt: 1)
                self.driftState = drift
                self.simulatedPosition = p
                await self.connection.send(p)
            }
        }
    }

    func stopEverything() {
        stopCount += 1
        driftTask?.cancel()
        driftTask = nil
        driftState = nil
        runner.stop()
        simulatedPosition = nil
        Task { await connection.stopSimulation() }
    }

    // MARK: Trips

    func beginPlanning(to destination: RouteStop) {
        planner.reset()
        // Start from the current simulated position; without one the user picks a start on the map.
        planner.start = simulatedPosition.map { RouteStop(name: "Current simulated location", coordinate: $0) }
        planner.destination = destination
        selectedPin = nil
        isPlanning = true
        sheetDetent = .medium
        if planner.canRoute { Task { await planner.calculate() } }
    }

    /// A long-press while planning fills the start, then the destination, then adds waypoints.
    func addPlanningPoint(_ coordinate: Coordinate) {
        pinDropCount += 1
        let stop = RouteStop(name: String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude), coordinate: coordinate)
        if planner.start == nil {
            planner.start = stop
        } else if planner.destination == nil {
            planner.destination = stop
        } else {
            planner.addWaypoint(stop)
        }
        planner.invalidate()
        if planner.canRoute { Task { await planner.calculate() } }
    }

    func startTrip() {
        guard let option = planner.selectedOption else { return }
        driftTask?.cancel()
        driftTask = nil
        tripStartCount += 1
        isPlanning = false
        let title = planner.destination?.name ?? "Trip"
        if let dest = planner.destination, let modelContext {
            RecentLocation.record(name: dest.name, coordinate: dest.coordinate, in: modelContext)
        }
        runner.start(option: option, mode: planner.mode, speedKmh: planner.speedKmh, style: settings.speedStyle,
                     naturalStops: settings.naturalStops, loop: planner.loop, idleDrift: settings.idleDrift, title: title)
        sheetDetent = .height(220)
        if let first = option.coordinates.first { focus(first, span: 0.02) }
    }

    func endTrip() {
        let last = runner.state?.position ?? simulatedPosition
        runner.stop()
        if let last { holdPosition(at: last) }
        sheetDetent = .height(120)
    }

    // MARK: URLs

    func handle(url: URL) {
        if url.isFileURL {
            do {
                pendingPairingData = try PairingStore.readOpenedFile(at: url)
            } catch {
                alertMessage = error.localizedDescription
            }
            return
        }
        guard url.scheme?.lowercased() == "wayfare" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = url.host?.lowercased() ?? ""
        if host == "pairingfile" {
            guard let value = comps?.queryItems?.first(where: { $0.name == "data" })?.value else {
                alertMessage = PairingError.notBase64.localizedDescription
                return
            }
            do {
                pendingPairingData = try PairingStore.decodeLinkPayload(value)
            } catch {
                alertMessage = error.localizedDescription
            }
        } else if host == "teleport", let q = comps?.queryItems?.first(where: { $0.name == "q" || $0.name == "ll" })?.value,
                  let parsed = CoordinateParser.parse(q) {
            select(parsed.coordinate, name: parsed.label)
            focus(parsed.coordinate)
        }
    }

    func confirmPendingPairing() {
        guard let data = pendingPairingData else { return }
        pendingPairingData = nil
        do {
            try connection.importPairing(data: data)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    // MARK: Demo

    /// `-demo`: teleport to Apple Park, then start a sample walk on the mock backend.
    func runDemo() {
        let park = Coordinate(latitude: 37.3349, longitude: -122.0090)
        focus(park, span: 0.012)
        teleport(to: park, name: "Apple Park")
        Task {
            try? await Task.sleep(for: .seconds(6))
            var pts: [Coordinate] = [park]
            var c = park
            for (b, d) in [(0.0, 250.0), (90, 300), (135, 120), (180, 200), (270, 250)] {
                c = Geodesy.destination(from: c, bearing: b, distance: d)
                pts.append(c)
            }
            let option = RouteOption(title: "Demo loop", coordinates: pts,
                                     instructions: [TripInstruction(distance: 250, text: "Turn right onto Pruneridge Ave", symbolName: "arrow.turn.up.right"),
                                                    TripInstruction(distance: 550, text: "Keep right", symbolName: "arrow.up.right")],
                                     distance: Geodesy.length(of: pts), appleETA: nil, isStraightLine: false)
            planner.reset()
            planner.mode = .drive
            planner.speedKmh = 45
            planner.start = RouteStop(name: "Apple Park", coordinate: park)
            planner.destination = RouteStop(name: "Demo destination", coordinate: c)
            runner.start(option: option, mode: .drive, speedKmh: 45, style: .natural, naturalStops: false, loop: true, idleDrift: true, title: "Demo drive")
            tripStartCount += 1
            sheetDetent = .height(220)
        }
    }
}

/// Reverse geocoding into a short name and address line.
enum Geocoding {
    struct Place: Sendable { var name: String; var address: String? }

    static func describe(_ coordinate: Coordinate) async -> Place {
        let fallback = Place(name: String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude), address: nil)
        let geocoder = CLGeocoder()
        guard let placemarks = try? await geocoder.reverseGeocodeLocation(CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)),
              let p = placemarks.first else { return fallback }
        let name = p.areasOfInterest?.first ?? p.name ?? p.thoroughfare ?? fallback.name
        let address = [p.subThoroughfare.map { "\($0) \(p.thoroughfare ?? "")" } ?? p.thoroughfare, p.locality, p.administrativeArea, p.country]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return Place(name: name, address: address.isEmpty ? nil : address)
    }
}
