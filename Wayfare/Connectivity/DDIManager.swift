import Foundation

/// Downloads and caches the Developer Disk Image from the same source StikDebug uses
/// (github.com/doronz88/DeveloperDiskImage, PersonalizedImages).
enum DDIManager {
    enum Method: String, Sendable {
        /// iOS 17.4 – 26.3: personalized image mounted through the image mounter.
        case personalized
        /// iOS 26.4 and later: the DDI is installed as a cryptex.
        case cryptex

        static var current: Method {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            return v.majorVersion > 26 || (v.majorVersion == 26 && v.minorVersion >= 4) ? .cryptex : .personalized
        }

        var remoteFolder: String {
            switch self {
            case .personalized: "Xcode_iOS_DDI_Personalized"
            case .cryptex: "Xcode_iOS_DDI_Cryptex"
            }
        }

        var fileNames: [String] {
            switch self {
            case .personalized: ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache"]
            case .cryptex: ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache", "Image.dmg.cryptex_info", "Image.dmg.root_hash"]
            }
        }
    }

    enum DDIError: LocalizedError {
        case badStatus(Int, String)
        case missingFile(String)

        var errorDescription: String? {
            switch self {
            case .badStatus(let code, let name): "Downloading \(name) failed (HTTP \(code)). Check your internet connection and try again."
            case .missingFile(let name): "\(name) is missing from the disk image cache. Tap Download again."
            }
        }
    }

    static let sourceBase = "https://github.com/doronz88/DeveloperDiskImage/raw/refs/heads/main/PersonalizedImages"

    static func directory(_ method: Method) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("DDI/\(method.rawValue)", isDirectory: true)
    }

    static func filesReady(_ method: Method = .current) -> Bool {
        method.fileNames.allSatisfy { FileManager.default.fileExists(atPath: directory(method).appendingPathComponent($0).path) }
    }

    static func fileURL(_ name: String, method: Method = .current) -> URL {
        directory(method).appendingPathComponent(name)
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appendingPathComponent("DDI", isDirectory: true))
    }

    /// Downloads every missing file; `progress` gets overall 0...1 and the current file name.
    static func download(_ method: Method = .current, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        let dir = directory(method)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let names = method.fileNames
        for (index, name) in names.enumerated() {
            let dest = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dest.path) {
                progress(Double(index + 1) / Double(names.count), name)
                continue
            }
            guard let url = URL(string: "\(sourceBase)/\(method.remoteFolder)/\(name)") else { throw DDIError.missingFile(name) }
            Log.ddi.info("Downloading \(url.absoluteString)")
            let delegate = DownloadProgress { fraction in
                progress((Double(index) + fraction) / Double(names.count), name)
            }
            let (tmp, response) = try await URLSession.shared.download(from: url, delegate: delegate)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: tmp)
                throw DDIError.badStatus(http.statusCode, name)
            }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            progress(Double(index + 1) / Double(names.count), name)
        }
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let onProgress: @Sendable (Double) -> Void
    init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
