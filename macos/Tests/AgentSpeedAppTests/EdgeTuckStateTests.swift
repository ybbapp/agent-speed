import AgentSpeedOrbModel
import AppKit
import Testing
@testable import AgentSpeed

@MainActor
@Suite(.serialized)
struct EdgeTuckStateTests {
    @Test func delayCancelsDuringInteractionAndWhenDisabled() async throws {
        _ = NSApplication.shared
        let panel = OrbPanel()
        let tuck = EdgeTuck()
        defer { tuck.close(); panel.close() }
        let area = CGRect(x: -13000, y: -13000, width: 1400, height: 900)
        let center = CGPoint(x: area.maxX - 86, y: area.midY)
        func configure(_ enabled: Bool, edge: OrbDockedEdge? = .right) {
            tuck.configure(edge: edge, center: center, half: 74, visible: area, panel: panel, enabled: enabled)
        }
        configure(true, edge: nil)
        #expect(tuck.handle == nil)
        tuck.readout = .value("42")
        configure(true)
        #expect(tuck.handle?.contentView?.accessibilityLabel() == "42")
        tuck.isBusy = true
        try await Task.sleep(for: .milliseconds(620))
        #expect(!tuck.isFolded)
        tuck.isBusy = false
        tuck.pointer(at: center, overContent: true)
        try await Task.sleep(for: .milliseconds(620))
        #expect(!tuck.isFolded)
        tuck.pointer(at: .zero, overContent: false)
        try await Task.sleep(for: .milliseconds(900))
        #expect(!tuck.isFolded)
        tuck.pointer(at: center, overContent: true)
        try await Task.sleep(for: .milliseconds(800))
        #expect(!tuck.isFolded)
        tuck.pointer(at: .zero, overContent: false)
        try await OrbHideWhenIdleWindowTests.waitUntil(timeout: 3) { tuck.isFolded }
        #expect(tuck.isFolded)
        tuck.readout = .value("1.23k")
        #expect(tuck.handle?.contentView?.accessibilityLabel() == "1.23k")
        configure(false)
        #expect(!tuck.isFolded && tuck.handle?.isVisible == false)
        configure(true)
        configure(true, edge: nil)
        try await Task.sleep(for: .milliseconds(620))
        #expect(!tuck.isFolded)
    }
}
