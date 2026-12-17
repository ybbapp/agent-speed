import Foundation
import os

/// This Mac sharing what Agent Speed has already measured, so another Mac can read it over SSH (REMOTE 13).
/// Linux hosts are unchanged. There is no TCP port, no extra process and no second collector.
public enum PeerShareLocation {
    public static let directoryMode = 0o700
    public static let socketMode = 0o600
    /// Relative to the remote user's home. The directory is 0700 and the socket 0600.
    public static let relativePath = ".cache/agent-speed/peer.sock"

    public static func path(home: String = NSHomeDirectory()) -> String {
        let root = (home as NSString).expandingTildeInPath
        return (root as NSString).appendingPathComponent(relativePath)
    }

    /// Same text as `PeerSocketPath.remoteCommand`. The SSH shell expands `$HOME`. Do not add `-u`, `-l` or `-d`.
    /// macOS `nc -U` keeps copying to stdout after stdin EOF, until the peer closes. A missing socket exits 1 with
    /// empty stdout and stderr (`sharingOff`).
    public static let remoteCommand = "/usr/bin/nc -U \"$HOME/.cache/agent-speed/peer.sock\""
}

public enum PeerShareFailure: Equatable, Sendable {
    /// `~/.cache/agent-speed` could not be created at mode 0700.
    case directory
    /// The socket could not be bound or listened on.
    case socket
    /// The socket could not be left at mode 0600.
    case permission
    /// No socket server is linked yet.
    case unavailable
}

public enum PeerSharePhase: Equatable, Sendable {
    case stopped
    case listening
    case failed(PeerShareFailure)
}

public struct PeerShareStatus: Equatable, Sendable {
    public var phase: PeerSharePhase
    public var path: String

    public init(phase: PeerSharePhase, path: String) {
        self.phase = phase
        self.path = path
    }
}

/// Live numbers for this computer only. Aggregates that include other hosts are not passed on.
public struct PeerLiveSample: Equatable, Sendable {
    public var at: Date
    public var state: MonitorState
    public var dayStart: Date
    public var live: Rate
    public var today: TokenTotals
    public var agents: [AgentStatus]
    public var restingAgents: [AgentStatus]
    /// Responses that completed in this call. Empty on a tick that only refreshed the snapshot.
    public var completed: [ResponseSummary]

    public init(at: Date, state: MonitorState, dayStart: Date, live: Rate, today: TokenTotals, agents: [AgentStatus],
                restingAgents: [AgentStatus], completed: [ResponseSummary]) {
        self.at = at
        self.state = state
        self.dayStart = dayStart
        self.live = live
        self.today = today
        self.agents = agents
        self.restingAgents = restingAgents
        self.completed = completed
    }

    /// Drops every other host. With no host split, the snapshot's totals are this computer's.
    public static func make(_ snapshot: SpeedSnapshot, events: [SpeedEvent]) -> PeerLiveSample {
        let local = RemoteHost.localId
        let host = snapshot.hosts.first { $0.isLocal }
        let split = !snapshot.hosts.isEmpty
        let completed = events.compactMap { event -> ResponseSummary? in
            guard case .responseCompleted(let response) = event, response.host == local else { return nil }
            return response
        }
        return PeerLiveSample(
            at: snapshot.timestamp,
            state: snapshot.state,
            dayStart: snapshot.dayStart,
            live: host?.live ?? (split ? .zero : snapshot.live),
            today: host?.today ?? (split ? .zero : snapshot.today),
            agents: snapshot.agents.filter { $0.host == local },
            restingAgents: snapshot.restingAgents.filter { $0.host == local },
            completed: completed
        )
    }
}

/// This computer's analysis (`HistoryService.localPeerHistory()`: days, perf, analyzed). Not the merged history store.
public struct PeerShareHistorySample: Equatable, Sendable {
    public var days: [DailyUsage]
    public var perf: [PerfDayRecord]
    /// `filesAnalyzed` from the last finished run, or 0 before one.
    public var analyzed: Int

    public init(days: [DailyUsage], perf: [PerfDayRecord], analyzed: Int) {
        self.days = days
        self.perf = perf
        self.analyzed = analyzed
    }
}

/// Quota snapshots the app already has. Nothing here asks a vendor, and there is no salt or raw account.
public struct PeerQuotaReadings: Equatable, Sendable {
    public var codex: QuotaSnapshot?
    public var desktop: QuotaSnapshot?
    public var cli: QuotaSnapshot?
    public var vendor: QuotaVendorReadings
    public var apps: QuotaApps
    public var signedIn: Set<SourceKind>

    public init(codex: QuotaSnapshot?, desktop: QuotaSnapshot?, cli: QuotaSnapshot?, vendor: QuotaVendorReadings,
                apps: QuotaApps, signedIn: Set<SourceKind>) {
        self.codex = codex
        self.desktop = desktop
        self.cli = cli
        self.vendor = vendor
        self.apps = apps
        self.signedIn = signedIn
    }

    public static let empty = PeerQuotaReadings(codex: nil, desktop: nil, cli: nil, vendor: QuotaVendorReadings(),
                                                 apps: .none, signedIn: [])
}

/// Socket listens; the provider speaks. The app calls `start` and `stop` on the main actor and pushes samples it
/// already has. `onStatus` may arrive on any thread. `stop` unlinks the socket and may follow `start` at once.
public protocol PeerShareServing: AnyObject, Sendable {
    func start(at path: String, onStatus: @escaping @Sendable (PeerShareStatus) -> Void)
    func stop()
    func publish(live: PeerLiveSample)
    func publish(history: PeerShareHistorySample)
    func publish(quotas: PeerQuotaReadings)
}

/// Until the socket unit calls `install`, sharing reports `.unavailable` and opens nothing.
public enum PeerShareBackend {
    private static let factory = OSAllocatedUnfairLock<@Sendable () -> any PeerShareServing>(initialState: { PeerSharePending() })

    public static func make() -> any PeerShareServing { factory.withLock { $0() } }

    public static func install(_ make: @escaping @Sendable () -> any PeerShareServing) {
        factory.withLock { $0 = make }
    }
}

public final class PeerSharePending: PeerShareServing, @unchecked Sendable {
    public init() {}

    public func start(at path: String, onStatus: @escaping @Sendable (PeerShareStatus) -> Void) {
        onStatus(PeerShareStatus(phase: .failed(.unavailable), path: path))
    }

    public func stop() {}
    public func publish(live: PeerLiveSample) {}
    public func publish(history: PeerShareHistorySample) {}
    public func publish(quotas: PeerQuotaReadings) {}
}
