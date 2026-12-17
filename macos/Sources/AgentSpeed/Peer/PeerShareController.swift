import AgentSpeedCore
import Foundation

/// Starts and stops this Mac's share with the network switch and the share switch, and hands the server numbers the
/// app already has (REMOTE 13). Quitting closes the socket.
@MainActor
@Observable
final class PeerShareController {
    private(set) var phase: PeerSharePhase = .stopped
    private(set) var opening = false
    private(set) var isActive = false
    /// True only while `shouldListen` is true. Stop clears it (`LiveMonitor.setPeerFeed(nil)` at integration).
    private(set) var feedAttached = false

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let store: SpeedStore
    @ObservationIgnored private let quotas: () -> PeerQuotaReadings
    @ObservationIgnored private let path: String
    @ObservationIgnored private let make: () -> any PeerShareServing
    @ObservationIgnored private var server: (any PeerShareServing)?
    @ObservationIgnored private var loop: ObservationLoop?
    @ObservationIgnored private var liveToken: UUID?
    @ObservationIgnored private var eventToken: UUID?
    @ObservationIgnored private var pendingHistory: PeerShareHistorySample?

    init(settings: AppSettings, store: SpeedStore, quotas: @escaping () -> PeerQuotaReadings,
         path: String = PeerShareLocation.path(), make: @escaping () -> any PeerShareServing = { PeerShareBackend.make() }) {
        self.settings = settings
        self.store = store
        self.quotas = quotas
        self.path = path
        self.make = make
    }

    /// Same rule as `PeerSocketServer.shouldListen(networkEnabled:sharingEnabled:)`. Sharing defaults on.
    static func shouldListen(networkEnabled: Bool, sharingEnabled: Bool = true) -> Bool {
        networkEnabled && sharingEnabled
    }

    var wantsShare: Bool { Self.shouldListen(networkEnabled: settings.networkEnabled, sharingEnabled: settings.peerShareEnabled) }

    func activate() {
        guard !isActive else { return }
        isActive = true
        liveToken = store.addLiveListener { [weak self] snapshot in
            guard let self, self.server != nil else { return }
            self.server?.publish(live: PeerLiveSample.make(snapshot, events: []))
        }
        eventToken = store.addEventListener { [weak self] event in
            guard let self, self.server != nil else { return }
            self.server?.publish(live: PeerLiveSample.make(self.store.liveSnapshot, events: [event]))
        }
        loop = ObservationLoop { [weak self] in self?.apply() }
    }

    func shutdown() {
        guard isActive else { return }
        isActive = false
        loop?.cancel()
        loop = nil
        if let liveToken { store.removeLiveListener(liveToken) }
        if let eventToken { store.removeEventListener(eventToken) }
        liveToken = nil
        eventToken = nil
        stopServer()
    }

    /// `HistoryService.localPeerHistory()` on the integration branch: local days and perf, not `HistoryStore`.
    func noteLocalHistory(days: [DailyUsage], perf: [PerfDayRecord], analyzed: Int) {
        let sample = PeerShareHistorySample(days: days.filter { $0.host == RemoteHost.localId }, perf: perf,
                                             analyzed: max(0, analyzed))
        pendingHistory = sample
        server?.publish(history: sample)
    }

    func apply() {
        if wantsShare { startServer() } else { stopServer() }
        publishQuotas()
    }

    /// Preview frames set a status without opening a socket.
    func preview(_ phase: PeerSharePhase) {
        isActive = true
        opening = false
        self.phase = phase
    }

    private func startServer() {
        guard server == nil else { return }
        let server = make()
        self.server = server
        opening = true
        feedAttached = true
        let path = path
        server.start(at: path) { [weak self] status in
            let deliver = { @MainActor in
                guard let self, self.server != nil else { return }
                self.opening = false
                self.phase = status.phase
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated(deliver)
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated(deliver) }
            }
        }
        if let pendingHistory {
            server.publish(history: pendingHistory)
        }
        server.publish(live: PeerLiveSample.make(store.liveSnapshot, events: []))
        publishQuotas()
    }

    private func stopServer() {
        feedAttached = false
        opening = false
        phase = .stopped
        server?.stop()
        server = nil
    }

    private func publishQuotas() {
        guard server != nil else { return }
        server?.publish(quotas: quotas())
    }
}
