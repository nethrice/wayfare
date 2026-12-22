import AVFoundation
import CoreLocation
import Foundation

/// Keeps Wayfare (and therefore em_proxy and the device tunnel) alive in the background while a
/// simulation runs: background location updates, plus optional silent audio. Idle when not simulating.
@MainActor
final class BackgroundKeeper: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var audioEngine: AVAudioEngine?
    private var audioPlayer: AVAudioPlayerNode?
    private(set) var isActive = false
    private var showIndicator = true
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
    }

    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    func requestAuthorization() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    /// - Parameter showIndicator: show iOS's location indicator (Dynamic Island or status bar) in the
    ///   background. iOS only lets apps hide it with "Always" permission.
    func start(extraAudio: Bool, showIndicator: Bool) {
        self.showIndicator = showIndicator
        manager.showsBackgroundLocationIndicator = showIndicator
        if !isActive {
            isActive = true
            requestAuthorization()
            if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse {
                manager.allowsBackgroundLocationUpdates = true
            }
            manager.startUpdatingLocation()
            Log.app.info("Background keeper started")
        }
        if extraAudio { startAudio() } else { stopAudio() }
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        stopAudio()
        Log.app.info("Background keeper stopped")
    }

    private func startAudio() {
        guard audioEngine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            let format = engine.mainMixerNode.outputFormat(forBus: 0)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)) else { return }
            buffer.frameLength = buffer.frameCapacity // zero-filled: silence
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            audioEngine = engine
            audioPlayer = player
            Log.app.info("Silent audio keep-alive on")
        } catch {
            Log.app.error("Silent audio failed: \(error.localizedDescription)")
        }
    }

    private func stopAudio() {
        guard let engine = audioEngine else { return }
        audioPlayer?.stop()
        engine.stop()
        audioEngine = nil
        audioPlayer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if self.isActive, status == .authorizedAlways || status == .authorizedWhenInUse {
                self.manager.allowsBackgroundLocationUpdates = true
                self.manager.showsBackgroundLocationIndicator = self.showIndicator
            }
            if status == .authorizedWhenInUse, self.isActive { self.manager.requestAlwaysAuthorization() }
            self.onAuthorizationChange?(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
