import AgentSpeedCore
import AppKit
import Foundation
import Testing
@testable import AgentSpeed

@Suite("Peer share")
@MainActor
struct PeerShareTests {
    private static func settings() -> AppSettings {
        let name = "PeerShareTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AppSettings(defaults: defaults)
    }

    @Test func sharingIsOnUntilTurnedOff() {
        let settings = Self.settings()
        #expect(settings.peerShareEnabled)
        #expect(settings.networkEnabled)
        settings.peerShareEnabled = false
        #expect(!AppSettings(defaults: settings.storage).peerShareEnabled)
    }

    @Test func theSocketPathAndCommandAreFixed() {
        #expect(PeerShareLocation.path(home: "/Users/zoe") == "/Users/zoe/.cache/agent-speed/peer.sock")
        #expect(PeerShareLocation.directoryMode == 0o700)
        #expect(PeerShareLocation.socketMode == 0o600)
        #expect(PeerShareLocation.remoteCommand == "/usr/bin/nc -U \"$HOME/.cache/agent-speed/peer.sock\"")
        #expect(PeerShareController.shouldListen(networkEnabled: true, sharingEnabled: true))
        #expect(!PeerShareController.shouldListen(networkEnabled: false))
        #expect(!PeerShareController.shouldListen(networkEnabled: true, sharingEnabled: false))
    }

    @Test func liveSamplesKeepThisComputerOnly() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var snapshot = SpeedSnapshot.empty
        snapshot.timestamp = now
        snapshot.today = TokenTotals(output: 90)
        snapshot.live = Rate(output: 9)
        snapshot.agents = [agent("local-agent"), agent("remote-agent", host: "box")]
        snapshot.hosts = [
            HostStatus(id: RemoteHost.localId, name: "local", live: Rate(output: 1), today: TokenTotals(output: 4),
                       isConnected: true),
            HostStatus(id: "box", name: "box", live: Rate(output: 8), today: TokenTotals(output: 80), isConnected: true),
        ]
        let local = ResponseSummary(source: .codex, project: "app", model: nil, outputTokens: 3, totalTokens: 5,
                                     duration: 1, speed: 3, endedAt: now)
        let remote = ResponseSummary(source: .codex, project: "app", model: nil, outputTokens: 9, totalTokens: 9,
                                      duration: 1, speed: 9, endedAt: now, host: "box")
        let sample = PeerLiveSample.make(snapshot, events: [.responseCompleted(local), .responseCompleted(remote), .newPeak(1)])
        #expect(sample.agents.map(\.id) == ["local-agent"])
        #expect(sample.today.output == 4)
        #expect(sample.live.output == 1)
        #expect(sample.completed.map(\.outputTokens) == [3])

        snapshot.hosts = []
        let whole = PeerLiveSample.make(snapshot, events: [])
        #expect(whole.today.output == 90)
        #expect(whole.live.output == 9)
    }

    @Test func theServerFollowsTheSwitchesAndQuit() {
        let settings = Self.settings()
        let store = SpeedStore()
        let fake = FakePeer()
        let controller = PeerShareController(settings: settings, store: store, quotas: { .empty },
                                              path: "/tmp/peer.sock", make: { fake })
        controller.activate()
        #expect(fake.paths == ["/tmp/peer.sock"])
        #expect(controller.phase == .listening)
        #expect(controller.feedAttached)
        #expect(fake.stopped == 0)

        settings.peerShareEnabled = false
        controller.apply()
        #expect(fake.stopped == 1)
        #expect(controller.phase == .stopped)
        #expect(!controller.feedAttached)

        settings.peerShareEnabled = true
        settings.networkEnabled = false
        controller.apply()
        #expect(fake.paths.count == 1)
        #expect(controller.phase == .stopped)

        settings.networkEnabled = true
        controller.apply()
        #expect(fake.paths.count == 2)
        controller.shutdown()
        #expect(fake.stopped == 2)
        #expect(!controller.isActive)
    }

    @Test func publishedHistoryIsLocalAndQuotasAreTheOnesAlreadyHeld() {
        let settings = Self.settings()
        let fake = FakePeer()
        let readings = PeerQuotaReadings(codex: nil, desktop: nil, cli: nil, vendor: QuotaVendorReadings(),
                                         apps: .none, signedIn: [.codex])
        let controller = PeerShareController(settings: settings, store: SpeedStore(), quotas: { readings },
                                              path: "/tmp/peer.sock", make: { fake })
        let remote = DailyUsage(day: "2026-12-18", source: .codex, totals: .zero, measuredOutput: 0, measuredMs: 0,
                                 unfinalized: 0, agents: 1, peak: nil, models: [], host: "box")
        let local = DailyUsage(day: "2026-12-18", source: .codex, totals: TokenTotals(output: 2), measuredOutput: 2,
                                measuredMs: 1, unfinalized: 0, agents: 1, peak: nil, models: [])
        controller.noteLocalHistory(days: [local, remote], perf: [], analyzed: 0)
        controller.activate()
        let first = fake.histories[0]
        #expect(first.days.map(\.host) == [RemoteHost.localId])
        #expect(first.analyzed == 0)
        #expect(fake.quotaSamples.last?.signedIn == [.codex])

        controller.noteLocalHistory(days: [local], perf: [], analyzed: 7)
        #expect(fake.histories.last?.days.map(\.host) == [RemoteHost.localId])
        #expect(fake.histories.last?.analyzed == 7)
    }

    @Test func aMissingServerSaysItIsNotReady() {
        let settings = Self.settings()
        let controller = PeerShareController(settings: settings, store: SpeedStore(), quotas: { .empty },
                                              path: "/tmp/peer.sock", make: { PeerSharePending() })
        controller.activate()
        #expect(controller.phase == .failed(.unavailable))
        controller.shutdown()
    }

    @Test func anInactiveAppDoesNotOpenTheSocket() {
        _ = NSApplication.shared
        let suite = "PeerShareTests.model.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(settings: AppSettings(defaults: defaults))
        model.activate(live: false)
        #expect(!model.peer.isActive)
        model.shutdown()
        #expect(!model.peer.isActive)
    }

    @Test func helloUsesTheBundleVersionAndSendsPerConnection() {
        #expect(!PeerShareLink.version.isEmpty)
        #expect(PeerShareLink.arch == "aarch64" || PeerShareLink.arch == "x86_64")
        #expect(PeerShareLink.account("0123456789abcdef") == "0123456789abcdef")
        #expect(PeerShareLink.account("0123456789ABCDEF") == nil)
        #expect(PeerShareLink.account("short") == nil)
        #expect(PeerShareLink.account(nil) == nil)
        let sent = PeerShareLink.unicast(["b": Data([2]), "a": Data([1])])
        #expect(sent.map(\.id) == ["a", "b"])
        #expect(PeerShareLink.unicast([:]).isEmpty)
    }

    @Test func everyStateHasItsOwnSentence() {
        let states: [PeerShareText.Display] = [
            .off, .networkOff, .opening, .listening,
            .failed(.directory), .failed(.socket), .failed(.permission), .failed(.unavailable),
        ]
        for language in [LanguagePreference.zhHant, .zhHans, .en, .ja] {
            let l10n = Localizer(preference: language)
            let sentences = states.map { PeerShareText.sentence($0, l10n: l10n) }
            #expect(sentences.allSatisfy { !$0.isEmpty && !$0.hasPrefix("mac.remote.") }, "\(language)")
            #expect(Set(sentences).count == sentences.count, "\(language)")
        }
    }

    private func agent(_ id: String, host: String = RemoteHost.localId) -> AgentStatus {
        AgentStatus(id: id, source: .codex, project: "app", model: nil, phase: .idle, isSubagent: false,
                    live: .zero, recentSpeed: nil, lastActivity: Date(timeIntervalSince1970: 1_780_000_000), host: host)
    }
}

private final class FakePeer: PeerShareServing, @unchecked Sendable {
    var paths: [String] = []
    var stopped = 0
    var histories: [PeerShareHistorySample] = []
    var quotaSamples: [PeerQuotaReadings] = []

    func start(at path: String, onStatus: @escaping @Sendable (PeerShareStatus) -> Void) {
        paths.append(path)
        onStatus(PeerShareStatus(phase: .listening, path: path))
    }

    func stop() { stopped += 1 }
    func publish(live: PeerLiveSample) {}
    func publish(history: PeerShareHistorySample) { histories.append(history) }
    func publish(quotas reading: PeerQuotaReadings) { quotaSamples.append(reading) }
}
