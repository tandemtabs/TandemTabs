import Foundation
import Testing
@testable import TandemUI

@MainActor
@Suite struct TabBarAppearanceTests {
    func freshDefaults() -> UserDefaults {
        let name = "TabBarAppearanceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsMatchTheOriginalBar() {
        let appearance = TabBarAppearance(defaults: freshDefaults())
        #expect(appearance.size == .medium && appearance.barHeight == TabBarGeometry.barHeight)
        #expect(appearance.tabWidth == .normal && appearance.maxTabWidth == TabStripLayout.defaultMaxTabWidth)
        #expect(appearance.accent == .system && !appearance.tinted)
    }

    @Test func choicesAreSavedAndReloaded() {
        let defaults = freshDefaults()
        let appearance = TabBarAppearance(defaults: defaults)
        appearance.size = .large
        appearance.tabWidth = .wide
        appearance.customColor = .init(red: 0.2, green: 0.4, blue: 0.6)
        appearance.accent = .custom
        appearance.tinted = true

        let reloaded = TabBarAppearance(defaults: defaults)
        #expect(reloaded.size == .large && reloaded.barHeight == 40)
        #expect(reloaded.tabWidth == .wide && reloaded.maxTabWidth == 320)
        #expect(reloaded.accent == .custom)
        #expect(reloaded.customColor.hex == "#336699")
        #expect(reloaded.tinted)
    }

    @Test func onlySizeChangesReportAHeightChange() {
        let appearance = TabBarAppearance(defaults: freshDefaults())
        var reports: [Bool] = []
        appearance.onChange = { reports.append($0) }
        appearance.accent = .orange
        appearance.tinted = true
        appearance.size = .small
        #expect(reports == [false, false, true])
    }

    @Test func hexRoundTripsAndRejectsGarbage() {
        #expect(TabBarAppearance.RGB(hex: "#FF6B00")?.hex == "#FF6B00")
        #expect(TabBarAppearance.RGB(hex: "nope") == nil)
    }
}
