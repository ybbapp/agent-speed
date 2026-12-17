import Foundation

/// One `PeerSession` per accepted client. Lines differ per client (its `start`, clock and watch), so each
/// result is for `PeerSocketServer.send`, not `publish`.
public struct PeerConnections {
    public var identity: PeerIdentity

    private var sessions: [String: PeerSession] = [:]
    private var frame: PeerLiveFrame?
    private var seeding: PeerLiveFrame?
    private var history = PeerLocalHistory.empty
    private var readings: [PeerQuotaReading] = []
    private var bridge: PeerQuotaBridge?

    public init(identity: PeerIdentity = .current) {
        self.identity = identity
    }

    public mutating func noteHistory(_ history: PeerLocalHistory) {
        self.history = history
        for id in sessions.keys {
            sessions[id]?.noteHistory(history)
        }
    }

    public mutating func noteQuota(_ readings: [PeerQuotaReading], bridge: PeerQuotaBridge? = nil) -> [String: Data] {
        self.readings = readings
        self.bridge = bridge
        var out: [String: Data] = [:]
        for id in sessions.keys {
            guard var session = take(id) else { continue }
            let turn = session.noteQuota(readings, bridge: bridge)
            sessions[id] = session
            if let bytes = joined(turn.lines) { out[id] = bytes }
        }
        return out
    }

    /// A client connected. Nothing is written until its `start` line; the latest local frame is already staged.
    public mutating func opened(_ id: String, nowMs: Int64) {
        var session = PeerSession(identity: identity)
        session.noteHistory(history)
        if !readings.isEmpty || bridge != nil { _ = session.noteQuota(readings, bridge: bridge) }
        if let frame { _ = session.note(frame, nowMs: nowMs) }
        if let seeding { _ = session.note(seeding, nowMs: nowMs) }
        sessions[id] = session
    }

    public mutating func line(_ id: String, _ line: Data, nowMs: Int64) -> Data? {
        guard var session = take(id) else { return nil }
        let turn = session.receiveLine(line, nowMs: nowMs)
        if turn.closed {
            sessions[id] = nil
        } else {
            sessions[id] = session
        }
        return joined(turn.lines)
    }

    public mutating func note(_ frame: PeerLiveFrame, nowMs: Int64) -> [String: Data] {
        if frame.seeding {
            seeding = frame
        } else {
            self.frame = frame
            seeding = nil
        }
        var out: [String: Data] = [:]
        for id in sessions.keys {
            guard var session = take(id) else { continue }
            let turn = session.note(frame, nowMs: nowMs)
            sessions[id] = session
            if let bytes = joined(turn.lines) { out[id] = bytes }
        }
        return out
    }

    public mutating func tick(nowMs: Int64) -> [String: Data] {
        var out: [String: Data] = [:]
        for id in sessions.keys {
            guard var session = take(id) else { continue }
            let turn = session.tick(nowMs: nowMs)
            if turn.closed {
                sessions[id] = nil
            } else {
                sessions[id] = session
            }
            if let bytes = joined(turn.lines) { out[id] = bytes }
        }
        return out
    }

    public mutating func closed(_ id: String) {
        sessions[id] = nil
    }

    private mutating func take(_ id: String) -> PeerSession? {
        guard var session = sessions[id] else { return nil }
        session.identity = identity
        return session
    }

    private func joined(_ lines: [Data]) -> Data? {
        guard !lines.isEmpty else { return nil }
        var data = Data()
        for line in lines { data.append(line) }
        return data
    }
}
