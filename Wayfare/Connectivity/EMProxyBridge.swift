import Foundation
import OSLog
#if !targetEnvironment(simulator)
import EMProxy
#endif

/// Runs SideStore's em_proxy (userspace WireGuard server) inside the Wayfare process.
enum EMProxyBridge {
    enum StartError: LocalizedError, Equatable {
        case portInUse
        case failed(Int32)

        var errorDescription: String? {
            switch self {
            case .portInUse:
                "Port 51820 on this iPhone is already in use, probably by another app's tunnel server. Close SideStore, StikDebug or similar apps (swipe them away), then tap Retry."
            case .failed(let code):
                "The built-in WireGuard server could not start (code \(code)). Restart Wayfare and try again."
            }
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var running = false

    static var isRunning: Bool { lock.withLock { running } }

    /// Starts the server on 127.0.0.1:51820. Safe to call repeatedly.
    static func start() throws(StartError) {
        lock.lock()
        defer { lock.unlock() }
        if running { return }
        #if targetEnvironment(simulator)
        running = true
        Log.tunnel.info("Simulator: em_proxy not linked, using mock tunnel")
        #else
        set_log_callback(emproxyLog)
        let code = WireGuardConfig.bindAddress.withCString { start_emotional_damage($0) }
        switch code {
        case 0:
            running = true
            Log.tunnel.info("em_proxy listening on \(WireGuardConfig.bindAddress)")
        case -4:
            Log.tunnel.error("em_proxy bind failed: port busy")
            throw .portInUse
        default:
            Log.tunnel.error("em_proxy failed to start: \(code)")
            throw .failed(code)
        }
        #endif
    }

    static func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return }
        #if !targetEnvironment(simulator)
        _ = stop_emotional_damage()
        #endif
        running = false
    }
}

#if !targetEnvironment(simulator)
private func emproxyLog(level: Int32, message: UnsafePointer<CChar>?) -> Bool {
    guard let message else { return true }
    let text = String(cString: message)
    switch level {
    case 0: break // debug chatter is dropped
    case 1: Log.tunnel.info("em_proxy: \(text)")
    case 2: Log.tunnel.notice("em_proxy: \(text)")
    default: Log.tunnel.error("em_proxy: \(text)")
    }
    return true
}
#endif
