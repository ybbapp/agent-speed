import AgentSpeedCore
import Foundation

enum PeerShareFailure: Equatable { case directory, socket, permission, unavailable }
enum PeerSharePhase: Equatable { case stopped, listening, failed(PeerShareFailure) }

@MainActor
@Observable
final class PeerShareController {
    private(set) var phase: PeerSharePhase = .stopped
    private(set) var isActive = false
    var opening: Bool { phase == .stopped && isActive }

    private let settings: AppSettings
    private let store: SpeedStore
    private let quotas: () -> [PeerQuotaReading]
    private let path: String
    @ObservationIgnored private weak var monitor: LiveMonitor?
    @ObservationIgnored private var server: PeerProvider?
    @ObservationIgnored private var loop: ObservationLoop?
    @ObservationIgnored private var liveToken: UUID?
    @ObservationIgnored private var history = PeerLocalHistory.empty
    @ObservationIgnored private var lastQuota: [PeerQuotaReading]?

    init(settings: AppSettings, store: SpeedStore, quotas: @escaping () -> [PeerQuotaReading],
         path: String = PeerSocketPath.defaultSocketPath()) {
        self.settings = settings
        self.store = store
        self.quotas = quotas
        self.path = path
    }

    func activate(monitor: LiveMonitor) {
        guard !isActive else { return }
        isActive = true
        self.monitor = monitor
        loop = ObservationLoop { [weak self] in self?.apply() }
    }

    func shutdown() {
        isActive = false
        loop?.cancel()
        loop = nil
        stopServer()
    }

    func noteLocalHistory(_ sample: PeerLocalHistory) {
        history = sample
        server?.noteHistory(sample)
    }

    func preview(_ phase: PeerSharePhase) {
        isActive = true
        self.phase = phase
    }

    private func apply() {
        guard PeerSocketServer.shouldListen(networkEnabled: settings.networkEnabled,
                                            sharingEnabled: settings.peerShareEnabled) else {
            stopServer()
            return
        }
        if server == nil {
            let provider = PeerProvider(identity: PeerIdentity(version: UpdateConfiguration.bundleVersion,
                                                               arch: PeerIdentity.machineArch))
            server = provider
            provider.noteHistory(history)
            monitor?.setPeerFeed { [weak provider] frame in provider?.note(frame) }
            liveToken = store.addLiveListener { [weak self] _ in self?.publishQuota() }
            publishQuota()
            provider.start(at: path) { [weak self, weak provider] status in
                Task { @MainActor in
                    guard let self, let provider, self.server === provider else { return }
                    switch status.state {
                    case .stopped: self.phase = .stopped
                    case .listening: self.phase = .listening
                    case .failed:
                        self.monitor?.setPeerFeed(nil)
                        switch status.failure {
                        case .directoryNotOwned, .directoryNotPrivate: self.phase = .failed(.directory)
                        case .symlinkRefused, .socketNotOwned: self.phase = .failed(.permission)
                        case .inUse: self.phase = .failed(.unavailable)
                        default: self.phase = .failed(.socket)
                        }
                    }
                }
            }
        } else { publishQuota() }
    }

    private func publishQuota() {
        let readings = quotas()
        guard readings != lastQuota else { return }
        lastQuota = readings
        server?.noteQuota(readings)
    }

    private func stopServer() {
        if let liveToken { store.removeLiveListener(liveToken) }
        liveToken = nil
        monitor?.setPeerFeed(nil)
        server?.stop()
        server = nil
        lastQuota = nil
        phase = .stopped
    }
}
