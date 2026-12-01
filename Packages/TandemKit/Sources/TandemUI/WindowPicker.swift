import AppKit
import TandemCore

/// One window the user can add to a group from the "+" picker. Built by the coordinator from the
/// engine's window list; the UI never talks to the engine.
public struct WindowPickerItem: Sendable, Equatable, Identifiable {
    public let windowID: WindowIdentifier
    public let appName: String
    public let bundleIdentifier: String?
    public let title: String
    /// Shown with a "minimized" hint. Adding it de-minimizes it.
    public let isMinimized: Bool

    public var id: WindowIdentifier { windowID }

    public init(windowID: WindowIdentifier, appName: String, bundleIdentifier: String?, title: String, isMinimized: Bool = false) {
        self.windowID = windowID
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.isMinimized = isMinimized
    }

    /// The title shown in the menu: the window title, or "<App> window" when it has none.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "\(appName) window" : trimmed
    }

    /// VoiceOver label: "Terminal, ~/src — zsh[, minimized]".
    public var accessibilityLabel: String {
        "\(appName), \(displayTitle)" + (isMinimized ? ", minimized" : "")
    }
}

/// The picker's items grouped by app, in the order the provider returned them.
public struct WindowPickerSection: Sendable, Equatable {
    public let appName: String
    public let bundleIdentifier: String?
    public var items: [WindowPickerItem]

    /// Puts all items of the same app (by bundle ID, else app name and PID) into one section,
    /// keeping the first-seen order of apps and of windows within an app.
    public static func sections(for items: [WindowPickerItem]) -> [WindowPickerSection] {
        var sections: [WindowPickerSection] = []
        var indexByKey: [String: Int] = [:]
        for item in items {
            let key = item.bundleIdentifier ?? "\(item.appName)#\(item.windowID.pid)"
            if let index = indexByKey[key] {
                sections[index].items.append(item)
            } else {
                indexByKey[key] = sections.count
                sections.append(WindowPickerSection(appName: item.appName, bundleIdentifier: item.bundleIdentifier, items: [item]))
            }
        }
        return sections
    }
}

/// Builds the native window picker menu: an app icon + name header per app, then its windows.
/// Used by the tab bar's "+" button and the menu bar's "Add Window to Group" submenu, so both
/// get NSMenu's keyboard handling (arrows, type-to-select, Return, Esc) and VoiceOver for free.
@MainActor
public final class WindowPickerMenu: NSObject {
    public static let emptyTitle = "No other windows to add"
    /// Titles longer than this are truncated in the middle; the full title is the tooltip.
    public static let maxTitleLength = 60

    private let icons: AppIconProvider
    private let onChoose: @MainActor (WindowPickerItem) -> Void

    public init(icons: AppIconProvider = .shared, onChoose: @escaping @MainActor (WindowPickerItem) -> Void) {
        self.icons = icons
        self.onChoose = onChoose
    }

    public func makeMenu(items: [WindowPickerItem]) -> NSMenu {
        let menu = NSMenu(title: "Add Window to Group")
        populate(menu, with: items)
        return menu
    }

    /// Replaces the menu's items with the picker. The menu keeps this object as the items' target;
    /// the caller must keep it alive while the menu is open.
    public func populate(_ menu: NSMenu, with items: [WindowPickerItem]) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let sections = WindowPickerSection.sections(for: items)
        guard !sections.isEmpty else {
            let empty = NSMenuItem(title: Self.emptyTitle, action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for (index, section) in sections.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            menu.addItem(header(for: section))
            for item in section.items { menu.addItem(menuItem(for: item)) }
        }
    }

    private func header(for section: WindowPickerSection) -> NSMenuItem {
        let header = NSMenuItem(title: section.appName, action: nil, keyEquivalent: "")
        header.attributedTitle = NSAttributedString(string: section.appName, attributes: [
            .font: NSFont.menuFont(ofSize: 0).bold,
            .foregroundColor: NSColor.labelColor,
        ])
        header.image = icon(for: section.bundleIdentifier)
        header.isEnabled = false
        header.setAccessibilityLabel(section.appName)
        return header
    }

    private func menuItem(for item: WindowPickerItem) -> NSMenuItem {
        let shown = Self.truncated(item.displayTitle)
        let menuItem = NSMenuItem(title: shown, action: #selector(choose(_:)), keyEquivalent: "")
        menuItem.target = self
        menuItem.representedObject = PickerBox(item)
        menuItem.indentationLevel = 1
        if item.isMinimized {
            let title = NSMutableAttributedString(string: shown, attributes: [.font: NSFont.menuFont(ofSize: 0)])
            title.append(NSAttributedString(string: "  minimized", attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
            menuItem.attributedTitle = title
        }
        menuItem.toolTip = item.isMinimized ? "\(item.displayTitle) (minimized; adding restores it)" : item.displayTitle
        menuItem.setAccessibilityLabel(item.accessibilityLabel)
        return menuItem
    }

    private func icon(for bundleIdentifier: String?) -> NSImage {
        let source = icons.icon(forBundleIdentifier: bundleIdentifier)
        let image = (source.copy() as? NSImage) ?? source
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? PickerBox else { return }
        onChoose(box.item)
    }

    /// Middle truncation ("Start of the title…end of it") so both the start and the end stay readable.
    public static func truncated(_ title: String, limit: Int = maxTitleLength) -> String {
        guard title.count > limit, limit > 1 else { return title }
        let keep = limit - 1
        let head = title.prefix((keep + 1) / 2)
        let tail = title.suffix(keep / 2)
        return "\(head)…\(tail)"
    }
}

private final class PickerBox: NSObject {
    let item: WindowPickerItem
    init(_ item: WindowPickerItem) { self.item = item }
}

private extension NSFont {
    var bold: NSFont {
        NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask)
    }
}
