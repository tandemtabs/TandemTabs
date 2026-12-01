import AppKit
import TandemCore
import Testing
@testable import TandemUI

@MainActor
@Suite struct WindowPickerMenuTests {
    static func item(_ pid: pid_t, _ token: UInt64, _ app: String, _ bundle: String?, _ title: String, minimized: Bool = false) -> WindowPickerItem {
        WindowPickerItem(windowID: WindowIdentifier(pid: pid, token: token), appName: app, bundleIdentifier: bundle,
                         title: title, isMinimized: minimized)
    }

    static let items = [
        item(1, 1, "Terminal", "com.apple.Terminal", "zsh"),
        item(2, 2, "Notes", "com.apple.Notes", "Groceries", minimized: true),
        item(1, 3, "Terminal", "com.apple.Terminal", "ssh"),
    ]

    let icons = AppIconProvider { _ in NSImage(size: NSSize(width: 32, height: 32)) }

    @Test func sectionsGroupByAppInFirstSeenOrder() {
        let sections = WindowPickerSection.sections(for: Self.items)
        #expect(sections.map(\.appName) == ["Terminal", "Notes"])
        #expect(sections[0].items.map(\.title) == ["zsh", "ssh"])
        #expect(sections[1].items.map(\.title) == ["Groceries"])
    }

    @Test func menuHasHeadersAndWindowItems() {
        let picker = WindowPickerMenu(icons: icons) { _ in }
        let menu = picker.makeMenu(items: Self.items)
        let titles = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
        #expect(titles == ["Terminal", "zsh", "ssh", "—", "Notes", "Groceries  minimized"])

        let header = menu.items[0]
        #expect(!header.isEnabled)
        #expect(header.image != nil)
        let window = menu.items[1]
        #expect(window.isEnabled)
        #expect(window.indentationLevel == 1)
        #expect(window.toolTip == "zsh")
        #expect(window.accessibilityLabel() == "Terminal, zsh")
        let minimized = menu.items[5]
        #expect(minimized.toolTip?.contains("minimized") == true)
        #expect(minimized.accessibilityLabel() == "Notes, Groceries, minimized")
    }

    @Test func choosingAnItemCallsBack() {
        var chosen: [WindowPickerItem] = []
        let picker = WindowPickerMenu(icons: icons) { chosen.append($0) }
        let menu = picker.makeMenu(items: Self.items)
        menu.performActionForItem(at: 2)
        #expect(chosen == [Self.items[2]])
    }

    @Test func emptyStateIsOneDisabledItem() {
        let picker = WindowPickerMenu(icons: icons) { _ in }
        let menu = picker.makeMenu(items: [])
        #expect(menu.items.count == 1)
        #expect(menu.items[0].title == WindowPickerMenu.emptyTitle)
        #expect(menu.items[0].title == "No other windows to add")
        #expect(!menu.items[0].isEnabled)
    }

    @Test func populateReplacesExistingItems() {
        let picker = WindowPickerMenu(icons: icons) { _ in }
        let menu = NSMenu()
        menu.addItem(withTitle: "stale", action: nil, keyEquivalent: "")
        picker.populate(menu, with: [Self.items[0]])
        #expect(menu.items.map(\.title) == ["Terminal", "zsh"])
    }

    @Test func longTitlesAreTruncatedInTheMiddleWithFullTooltip() {
        let long = String(repeating: "a", count: 50) + String(repeating: "b", count: 50)
        let truncated = WindowPickerMenu.truncated(long)
        #expect(truncated.count == WindowPickerMenu.maxTitleLength)
        #expect(truncated.hasPrefix("aaaa"))
        #expect(truncated.hasSuffix("bbbb"))
        #expect(truncated.contains("…"))
        #expect(WindowPickerMenu.truncated("short") == "short")

        let picker = WindowPickerMenu(icons: icons) { _ in }
        let menu = picker.makeMenu(items: [Self.item(3, 9, "Safari", "com.apple.Safari", long)])
        #expect(menu.items[1].title == truncated)
        #expect(menu.items[1].toolTip == long)
    }
}
