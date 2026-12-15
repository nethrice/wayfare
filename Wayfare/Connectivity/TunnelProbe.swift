import Foundation
import Network
import Darwin

/// Checks whether the WireGuard loopback tunnel is up and actually loops traffic back to this device.
enum TunnelProbe {
    enum Result: Sendable, Equatable {
        /// No utun interface carries 10.7.0.10: WireGuard (or the Wayfare tunnel) is off.
        case wireGuardOff
        /// The tunnel interface is up but a test connection did not come back (em_proxy not answering).
        case notLooping
        /// A TCP connection to 10.7.0.1 arrived back at this app: device services are reachable.
        case reachable
    }

    static func check(timeout: TimeInterval = 1.5) async -> Result {
        #if targetEnvironment(simulator)
        return .reachable
        #else
        guard tunnelInterfaceUp() else { return .wireGuardOff }
        return await loopbackWorks(timeout: timeout) ? .reachable : .notLooping
        #endif
    }

    /// True if an up utun interface has the Wayfare interface address (10.7.0.10).
    static func tunnelInterfaceUp() -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return false }
        defer { freeifaddrs(list) }
        let wanted = WireGuardConfig.interfaceAddress.split(separator: "/").first.map(String.init) ?? "10.7.0.10"
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("utun"), ifa.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = host.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
                if ip == wanted { return true }
            }
        }
        return false
    }

    /// Opens a listener, connects to 10.7.0.1:<listener port> and checks the nonce arrives back.
    static func loopbackWorks(timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let probe = LoopbackProbe(timeout: timeout) { cont.resume(returning: $0) }
            probe.start()
        }
    }
}

/// One-shot loopback probe; all state lives on its private queue.
private final class LoopbackProbe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.nethrice.wayfare.probe")
    private let nonce = Data(UUID().uuidString.utf8)
    private let timeout: TimeInterval
    private var finish: ((Bool) -> Void)?
    private var listener: NWListener?
    private var outgoing: NWConnection?
    private var incoming: NWConnection?

    init(timeout: TimeInterval, finish: @escaping (Bool) -> Void) {
        self.timeout = timeout
        self.finish = finish
    }

    func start() {
        queue.async { [self] in
            guard let listener = try? NWListener(using: .tcp) else { return complete(false) }
            self.listener = listener
            listener.newConnectionHandler = { [self] connection in
                guard incoming == nil else { connection.cancel(); return }
                incoming = connection
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: nonce.count, maximumLength: nonce.count) { [self] data, _, _, _ in
                    complete(data == nonce)
                }
            }
            listener.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    guard let port = listener.port else { return complete(false) }
                    let conn = NWConnection(host: NWEndpoint.Host(WireGuardConfig.deviceAddress), port: port, using: .tcp)
                    outgoing = conn
                    conn.stateUpdateHandler = { [self] state in
                        switch state {
                        case .ready:
                            conn.send(content: nonce, completion: .contentProcessed { [self] error in
                                if error != nil { complete(false) }
                            })
                        case .failed: complete(false)
                        default: break
                        }
                    }
                    conn.start(queue: queue)
                case .failed: complete(false)
                default: break
                }
            }
            listener.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [self] in complete(false) }
        }
    }

    private func complete(_ ok: Bool) {
        guard let finish else { return }
        self.finish = nil
        outgoing?.cancel()
        incoming?.cancel()
        listener?.cancel()
        listener = nil
        finish(ok)
    }
}
