import AgentSpeedCore
import Foundation

/// What the app passes into the peer session once `PeerConnections` and `PeerSocketServer` are in this tree.
/// Replies go out with `send(id)`, never `publish`. The monitor feed is set only while listening and cleared on stop.
enum PeerShareLink {
    /// `hello.version`: `CFBundleShortVersionString`, or `0.0.0` for an unbundled build.
    static var version: String { UpdateConfiguration.bundleVersion }

    /// `hello.arch`, the same names as `PeerIdentity.machineArch` (`arm64` is `aarch64`).
    static var arch: String {
        #if arch(arm64)
        "aarch64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }

    /// Account keys already computed. Anything other than 16 lowercase hex is dropped so the encoder sends null.
    static func account(_ raw: String?) -> String? {
        guard let raw, raw.utf8.count == 16 else { return nil }
        let hex = raw.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
        return hex ? raw : nil
    }

    static func accounts(_ raw: [SourceKind: String]) -> [SourceKind: String] {
        raw.compactMapValues(account)
    }

    /// One write per connection, in id order. An empty map sends nothing.
    static func unicast(_ replies: [String: Data]) -> [(id: String, bytes: Data)] {
        replies.keys.sorted().compactMap { id in replies[id].map { (id, $0) } }
    }
}
