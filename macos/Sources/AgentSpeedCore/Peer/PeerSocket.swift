import Foundation

/// Same gate as `PeerSocketServer.shouldListen`. Sharing defaults on and still follows the network master switch.
/// The socket unit owns the path, the listen socket and `nc`; this process does not bind or listen.
public enum PeerSharing {
    public static let defaultEnabled = true

    public static func mayListen(networkEnabled: Bool, sharingEnabled: Bool = defaultEnabled) -> Bool {
        networkEnabled && sharingEnabled
    }
}
