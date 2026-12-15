import Foundation

/// The WireGuard configuration Wayfare asks the user to import. It matches the keys compiled into
/// em_proxy v0.9.3 (SideStore's published config) and routes only 10.7.0.1/32 into the tunnel.
enum WireGuardConfig {
    static let tunnelName = "wayfare"
    static let interfaceAddress = "10.7.0.10/24"
    static let deviceAddress = "10.7.0.1"
    static let endpointHost = "127.0.0.1"
    static let endpointPort: UInt16 = 51820
    static let keepalive = 25
    /// Client private key paired with em_proxy's built-in server key. Public by design: it only
    /// protects a tunnel that never leaves the phone (see docs/DECISIONS.md).
    static let clientPrivateKey = "AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4="
    static let serverPublicKey = "kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0="

    static var bindAddress: String { "\(endpointHost):\(endpointPort)" }

    static var text: String {
        """
        [Interface]
        PrivateKey = \(clientPrivateKey)
        Address = \(interfaceAddress)

        [Peer]
        PublicKey = \(serverPublicKey)
        AllowedIPs = \(deviceAddress)/32
        Endpoint = \(endpointHost):\(endpointPort)
        PersistentKeepalive = \(keepalive)

        """
    }

    /// Writes `wayfare.conf` (WireGuard names the tunnel after the file) and returns its URL.
    static func writeFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wireguard", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(tunnelName).conf")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    static let instructions = "Tap Add to WireGuard and pick WireGuard in the share sheet. If WireGuard isn't listed, tap Save as file, then in WireGuard tap + › Create from file or archive. Then turn the wayfare tunnel on in WireGuard or in Settings › VPN. Only 10.7.0.1 goes through it; your other traffic is untouched."

    static let appStoreURL = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")
}
