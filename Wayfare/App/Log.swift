import Foundation
import OSLog

/// os.Logger categories that also feed an in-app ring buffer (viewable and shareable in Settings).
struct AppLog: Sendable {
    let category: String
    private let logger: Logger

    init(_ category: String) {
        self.category = category
        self.logger = Logger(subsystem: "dev.nethrice.wayfare", category: category)
    }

    func debug(_ message: String) { logger.debug("\(message, privacy: .public)"); LogStore.shared.append("DEBUG", category, message) }
    func info(_ message: String) { logger.info("\(message, privacy: .public)"); LogStore.shared.append("INFO", category, message) }
    func notice(_ message: String) { logger.notice("\(message, privacy: .public)"); LogStore.shared.append("NOTE", category, message) }
    func error(_ message: String) { logger.error("\(message, privacy: .public)"); LogStore.shared.append("ERROR", category, message) }
}

enum Log {
    static let app = AppLog("app")
    static let tunnel = AppLog("tunnel")
    static let device = AppLog("device")
    static let ddi = AppLog("ddi")
    static let location = AppLog("location")
    static let trip = AppLog("trip")
}

/// Thread-safe ring buffer of the last 2,000 log lines.
final class LogStore: @unchecked Sendable {
    static let shared = LogStore()
    static let capacity = 2000

    private let lock = NSLock()
    private var lines: [String] = []
    private var head = 0
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    func append(_ level: String, _ category: String, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "\(formatter.string(from: Date())) [\(level)] \(category): \(message)"
        if lines.count < Self.capacity {
            lines.append(line)
        } else {
            lines[head] = line
            head = (head + 1) % Self.capacity
        }
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard lines.count == Self.capacity else { return lines }
        return Array(lines[head...] + lines[..<head])
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        lines.removeAll()
        head = 0
    }

    var text: String { snapshot().joined(separator: "\n") }
}
