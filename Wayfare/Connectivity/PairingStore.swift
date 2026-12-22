import Foundation

/// The two pairing file formats idevice understands.
enum PairingKind: String, Codable, Sendable {
    /// RemotePairing (RPPairing) file: Ed25519 keys + identifier. Needed on iOS 26.4 and later.
    case remotePairing
    /// Classic lockdown pairing record (.mobiledevicepairing / .plist). Works up to iOS 26.3.
    case lockdown

    var title: String {
        switch self {
        case .remotePairing: "Remote pairing file"
        case .lockdown: "Lockdown pairing file"
        }
    }
}

enum PairingError: LocalizedError, Equatable {
    case unreadable
    case unknownFormat
    case notBase64

    var errorDescription: String? {
        switch self {
        case .unreadable: "The file could not be read. Make sure it is stored on this iPhone and try again."
        case .unknownFormat: "This is not a pairing file. Use an RPPairing file (iOS 26.4 and later) or a .mobiledevicepairing file made with idevice_pair, iloader or SideStore."
        case .notBase64: "The pairing link is damaged. Ask the sending app to share it again."
        }
    }
}

struct PairingFile: Sendable, Equatable {
    var kind: PairingKind
    var data: Data
    var importedAt: Date

    /// Detects the pairing type from the plist content (XML or binary).
    static func detect(_ data: Data) -> PairingKind? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any] else { return nil }
        if dict["public_key"] is Data, dict["private_key"] is Data, dict["identifier"] is String {
            return .remotePairing
        }
        if dict["HostID"] != nil, dict["DeviceCertificate"] != nil || dict["HostPrivateKey"] != nil {
            return .lockdown
        }
        return nil
    }
}

/// Stores the pairing file in Application Support (excluded from backup, readable after first unlock).
enum PairingStore {
    private static var directory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Pairing", isDirectory: true)
    }
    private static var fileURL: URL { directory.appendingPathComponent("pairing.plist") }
    private static var kindURL: URL { directory.appendingPathComponent("kind") }

    static func load() -> PairingFile? {
        guard let data = try? Data(contentsOf: fileURL), let kind = PairingFile.detect(data) else { return nil }
        let date = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate] as? Date) ?? Date()
        return PairingFile(kind: kind, data: data, importedAt: date)
    }

    /// Validates and saves pairing data. Returns the stored file.
    @discardableResult
    static func save(_ data: Data) throws -> PairingFile {
        guard let kind = PairingFile.detect(data) else { throw PairingError.unknownFormat }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try? url.setResourceValues(values)
        Log.device.info("Saved \(kind.rawValue) pairing file (\(data.count) bytes)")
        return PairingFile(kind: kind, data: data, importedAt: Date())
    }

    static func importFile(at url: URL) throws -> PairingFile {
        try save(read(url))
    }

    private static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { throw PairingError.unreadable }
        return data
    }

    /// Reads a file another app opened in wayfare, without saving it yet. iOS leaves a copy in
    /// Documents/Inbox, which is visible in Files; it holds private keys, so it is removed.
    static func readOpenedFile(at url: URL) throws -> Data {
        defer {
            let inbox = URL.documentsDirectory.appendingPathComponent("Inbox", isDirectory: true)
            if url.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox.resolvingSymlinksInPath().path {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let data = try read(url)
        guard PairingFile.detect(data) != nil else { throw PairingError.unknownFormat }
        return data
    }

    /// Decodes the base64 payload of `wayfare://pairingFile?data=...` (standard or URL-safe alphabet).
    static func decodeLinkPayload(_ value: String) throws -> Data {
        var s = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: " ", with: "+")
        while s.count % 4 != 0 { s += "=" }
        guard let data = Data(base64Encoded: s) else { throw PairingError.notBase64 }
        guard PairingFile.detect(data) != nil else { throw PairingError.unknownFormat }
        return data
    }

    static func delete() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Asks SideStore to send its pairing file back via `wayfare://pairingFile?data=`.
    static let sideStoreRequestURL = URL(string: "sidestore://pairing?urlname=wayfare")
}
