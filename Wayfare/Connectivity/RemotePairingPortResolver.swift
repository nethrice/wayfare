import Foundation
import Network

/// Finds the device's RemotePairing TCP port by browsing `_remotepairing._tcp` (as StikDebug does).
/// Falls back to 49152 when discovery times out. A manual override from Settings wins.
enum RemotePairingPortResolver {
    static let fallbackPort: UInt16 = 49152

    static func resolve(override: UInt16?, timeout: TimeInterval = 4) async -> (port: UInt16, source: String) {
        if let override, override != 0 { return (override, "manual") }
        #if targetEnvironment(simulator)
        return (fallbackPort, "fallback")
        #else
        let found = await withCheckedContinuation { (cont: CheckedContinuation<UInt16?, Never>) in
            BonjourPortLookup(timeout: timeout) { cont.resume(returning: $0) }.start()
        }
        if let found { return (found, "Bonjour") }
        return (fallbackPort, "fallback")
        #endif
    }
}

private final class BonjourPortLookup: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.nethrice.wayfare.bonjour")
    private let timeout: TimeInterval
    private var finish: ((UInt16?) -> Void)?
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var usingLoopback = false

    init(timeout: TimeInterval, finish: @escaping (UInt16?) -> Void) {
        self.timeout = timeout
        self.finish = finish
    }

    func start() {
        queue.async { [self] in
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: params)
            self.browser = browser
            browser.browseResultsChangedHandler = { [self] results, _ in
                let candidates = results.filter { if case .service = $0.endpoint { return true } else { return false } }
                // Prefer the service seen on a loopback interface: that is this iPhone.
                let loop = candidates.first { $0.interfaces.contains { $0.name.hasPrefix("lo") } }
                guard let pick = loop ?? candidates.first else { return }
                let isLoop = loop != nil
                if connection != nil && (usingLoopback || !isLoop) { return }
                usingLoopback = isLoop
                connection?.cancel()
                let conn = NWConnection(to: pick.endpoint, using: params)
                connection = conn
                conn.stateUpdateHandler = { [self] state in
                    switch state {
                    case .ready, .preparing, .waiting:
                        if let remote = conn.currentPath?.remoteEndpoint, case .hostPort(_, let port) = remote, port.rawValue != 0 {
                            complete(port.rawValue)
                        }
                    case .failed: complete(nil)
                    default: break
                    }
                }
                conn.start(queue: queue)
            }
            browser.stateUpdateHandler = { [self] state in
                if case .failed = state { complete(nil) }
            }
            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [self] in complete(nil) }
        }
    }

    private func complete(_ port: UInt16?) {
        guard let finish else { return }
        self.finish = nil
        connection?.cancel()
        browser?.cancel()
        finish(port)
    }
}
