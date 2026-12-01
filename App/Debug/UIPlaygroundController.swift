#if DEBUG
import AppKit
import Observation
import SwiftUI
import TandemCore
import TandemTesting
import TandemUI

/// Debug-only window that drives a real `TabBarPanel` from `FakeWindowEngine` mock data,
/// so the tab bar is demoable without Accessibility access or real windows.
///
/// It is a stand-in for the future GroupCoordinator: it owns a `WindowGroup`, maps tabs to fake
/// window IDs, forwards intents to the engine and applies engine events back to the view model.
@MainActor
final class UIPlaygroundController: NSObject, NSWindowDelegate {
    private let engine = FakeWindowEngine()
    private let state = PlaygroundState()
    private var window: NSWindow?
    private var tabBar: TabBarController?
    private var eventsTask: Task<Void, Never>?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 520),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TandemTabs UI Playground (fake windows)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 300)
        window.delegate = self
        window.contentView = NSHostingView(rootView: PlaygroundView(state: state, actions: actions))
        window.center()
        self.window = window

        let viewModel = TabBarViewModel(group: WindowGroup())
        wireIntents(viewModel)
        let tabBar = TabBarController(viewModel: viewModel)
        self.tabBar = tabBar
        window.addChildWindow(tabBar.panel, ordered: .above)

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        layoutTabBar()
        listenForEvents()
        Task { await reset() }
    }

    /// Renders the tab bar in three states (default, binding-state badges, overflow) stacked into
    /// one PNG, without needing the Screen Recording permission. Used for PR screenshots:
    /// `-TTSnapshotPath /path/out.png [-TTAppearance light|dark]`.
    func writeSnapshot(to url: URL) async {
        guard let bar = tabBar?.panel.contentView, let model = tabBar?.viewModel else { return }
        func render() -> NSBitmapImageRep? {
            bar.layoutSubtreeIfNeeded()
            guard let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) else { return nil }
            bar.cacheDisplay(in: bar.bounds, to: rep)
            return rep
        }
        func settle() async { try? await Task.sleep(for: .milliseconds(900)) }
        var reps: [NSBitmapImageRep] = []
        if let rep = render() { reps.append(rep) }
        let ids = model.tabOrder
        if ids.count >= 5 {
            state.statuses = [ids[1]: .disconnected, ids[2]: .ambiguous(candidates: 2), ids[3]: .unresponsive, ids[4]: .minimized]
            push()
            await settle()
            if let rep = render() { reps.append(rep) }
        }
        for _ in 0..<6 { await openFakeWindow() }
        await settle()
        if let rep = render() { reps.append(rep) }

        let gap: CGFloat = 8
        let width = bar.bounds.width
        let height = CGFloat(reps.count) * (bar.bounds.height + gap) + gap
        let size = NSSize(width: width + gap * 2, height: height)
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        let image = NSImage(size: size, flipped: true) { _ in
            appearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: size).fill()
            }
            for (index, rep) in reps.enumerated() {
                let y = gap + CGFloat(index) * (bar.bounds.height + gap)
                rep.draw(in: NSRect(x: gap, y: y, width: width, height: bar.bounds.height),
                         from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }

    // MARK: Window delegate

    func windowDidResize(_ notification: Notification) { layoutTabBar() }

    func windowWillClose(_ notification: Notification) {
        eventsTask?.cancel()
        eventsTask = nil
        if let tabBar { window?.removeChildWindow(tabBar.panel); tabBar.hide() }
        tabBar = nil
        window = nil
    }

    private func layoutTabBar() {
        guard let window, let tabBar else { return }
        let frame = window.frame
        tabBar.show(panelFrame: NSRect(x: frame.minX, y: frame.maxY + 2, width: frame.width, height: TabBarGeometry.barHeight))
    }

    // MARK: Coordinator stand-in

    private var actions: PlaygroundActions {
        PlaygroundActions(
            reset: { [weak self] in Task { await self?.reset() } },
            addWindow: { [weak self] in Task { await self?.openFakeWindow() } },
            addMany: { [weak self] in Task { for _ in 0..<6 { await self?.openFakeWindow() } } },
            disconnectActive: { [weak self] in self?.setActiveStatus(.disconnected) },
            ambiguousActive: { [weak self] in self?.setActiveStatus(.ambiguous(candidates: 2)) },
            searchingActive: { [weak self] in self?.setActiveStatus(.searching) },
            minimizeActive: { [weak self] in self?.setActiveStatus(.minimized) },
            fullscreenActive: { [weak self] in self?.setActiveStatus(.fullscreenUnsupported) },
            hangActiveApp: { [weak self] in Task { await self?.hangActiveApp() } },
            clearStatuses: { [weak self] in Task { await self?.clearStatuses() } },
            closeActiveExternally: { [weak self] in Task { await self?.closeActiveExternally() } },
            renameActiveExternally: { [weak self] in Task { await self?.retitleActive() } },
            keyboardFocus: { [weak self] in self?.tabBar?.beginKeyboardNavigation() }
        )
    }

    private func wireIntents(_ model: TabBarViewModel) {
        model.intents.select = { [weak self] id in
            guard let self else { return }
            state.group.activeTabID = id
            if state.statuses[id] == .minimized {
                state.statuses[id] = nil
                state.log("de-minimize \(state.title(for: id) ?? "?")")
                push()
            }
            focusWindow(for: id)
        }
        model.intents.reorder = { [weak self] order in
            guard let self else { return }
            state.reorder(order)
            state.log("reorder → \(order.compactMap(state.title(for:)).joined(separator: " | "))")
        }
        model.intents.remove = { [weak self] id in
            guard let self else { return }
            state.log("remove from group: \(state.title(for: id) ?? "?") (window stays open)")
            state.removeTab(id)
            focusActive()
        }
        model.intents.detach = { [weak self] id, point in
            guard let self else { return }
            let where_ = point.map { "at (\(Int($0.x)), \(Int($0.y)))" } ?? "from menu"
            state.log("detach \(state.title(for: id) ?? "?") \(where_)")
            state.removeTab(id)
            focusActive()
        }
        model.intents.closeWindow = { [weak self] id in
            guard let self, let window = state.windowIDs[id] else { return }
            Task {
                do {
                    try await self.engine.close(window)
                    self.state.log("close window requested: \(window)")
                } catch {
                    self.state.log("close FAILED: \(error)")
                }
            }
        }
        model.intents.ungroupAll = { [weak self] in
            guard let self else { return }
            state.log("ungroup all (\(state.group.tabs.count) tabs restored)")
            state.group.tabs.removeAll()
            state.group.activeTabID = nil
            push()
        }
        model.intents.rename = { [weak self] name in
            guard let self else { return }
            state.group.name = name
            state.log("rename group → \(name ?? "(none)")")
        }
        model.intents.windowPickerItems = { [weak self] in
            self?.state.log("+ pressed: showing the window picker")
            return Self.fakePickerItems
        }
        model.intents.addWindow = { [weak self] window in
            self?.state.log("picked \(window): opening a fake window")
            Task { await self?.openFakeWindow() }
        }
        model.intents.endKeyboardNavigation = { [weak self] in
            self?.state.log("keyboard navigation ended")
        }
    }

    private func push() {
        tabBar?.viewModel.apply(group: state.group, statuses: state.statuses)
        state.refreshActive()
    }

    private func reset() async {
        await engine.clearScriptedFailures()
        for pid in await engine.unresponsivePIDs { await engine.simulateAppUnresponsive(pid, false) }
        do {
            let windows = try await engine.discoverWindows()
            state.load(windows: Array(windows.prefix(5)))
            state.log("loaded \(state.group.tabs.count) mock windows")
        } catch {
            state.log("discover FAILED: \(error)")
        }
        push()
        focusActive()
    }

    private func focusActive() {
        state.refreshActive()
        if let id = tabBar?.viewModel.activeTabID {
            state.group.activeTabID = id
            if state.statuses[id] == .minimized {
                state.statuses[id] = nil
                state.log("de-minimize \(state.title(for: id) ?? "?")")
                push()
            }
            focusWindow(for: id)
        }
    }

    private func focusWindow(for id: GroupTab.ID) {
        state.refreshActive()
        guard let window = state.windowIDs[id] else { return }
        Task {
            do {
                try await engine.focus(window)
                state.log("focus \(state.title(for: id) ?? "?")")
            } catch {
                state.log("focus FAILED: \(error)")
                if case WindowEngineError.timeout? = error as? WindowEngineError { tabBar?.viewModel.setStatus(.unresponsive, for: id) }
            }
        }
    }

    /// What the "+" picker shows in the playground (any choice opens the next fake window).
    private static let fakePickerItems: [WindowPickerItem] = [
        WindowPickerItem(windowID: WindowIdentifier(pid: FakeWindowEngine.MockPID.terminal, token: 900), appName: "Terminal",
                         bundleIdentifier: "com.apple.Terminal", title: "swift test — 80×24"),
        WindowPickerItem(windowID: WindowIdentifier(pid: FakeWindowEngine.MockPID.terminal, token: 901), appName: "Terminal",
                         bundleIdentifier: "com.apple.Terminal", title: "ssh build-host", isMinimized: true),
        WindowPickerItem(windowID: WindowIdentifier(pid: FakeWindowEngine.MockPID.chrome, token: 902), appName: "Google Chrome",
                         bundleIdentifier: "com.google.Chrome",
                         title: "A very long page title that the picker truncates in the middle so both ends stay readable – Google Chrome"),
        WindowPickerItem(windowID: WindowIdentifier(pid: FakeWindowEngine.MockPID.finder, token: 903), appName: "Finder",
                         bundleIdentifier: "com.apple.finder", title: ""),
    ]

    private func openFakeWindow() async {
        let apps: [(pid_t, String, String, String)] = [
            (FakeWindowEngine.MockPID.chrome, "com.google.Chrome", "Google Chrome", "Swift Forums – Strict Concurrency"),
            (FakeWindowEngine.MockPID.terminal, "com.apple.Terminal", "Terminal", "swift test — 80×24"),
            (FakeWindowEngine.MockPID.vsCode, "com.microsoft.VSCode", "Code", "Package.swift — TandemKit"),
            (FakeWindowEngine.MockPID.finder, "com.apple.finder", "Finder", "Documents"),
            (FakeWindowEngine.MockPID.slack, "com.tinyspeck.slackmacgap", "Slack", "Direct message — Slack"),
            (2001, "com.example.missing", "Unknown App", "Window without an installed app icon"),
        ]
        let app = apps[state.openedCount % apps.count]
        state.openedCount += 1
        // The `.appeared` event adds the tab (see listenForEvents).
        await engine.simulateWindowOpened(pid: app.0, bundleIdentifier: app.1, appName: app.2, title: app.3)
    }

    private func setActiveStatus(_ status: TabStatus) {
        guard let id = tabBar?.viewModel.activeTabID else { return }
        state.statuses[id] = status
        state.log("status \(state.title(for: id) ?? "?") → \(status)")
        push()
    }

    private func clearStatuses() async {
        state.statuses.removeAll()
        for pid in await engine.unresponsivePIDs { await engine.simulateAppUnresponsive(pid, false) }
        state.log("all tabs bound")
        push()
    }

    private func hangActiveApp() async {
        guard let id = tabBar?.viewModel.activeTabID, let window = state.windowIDs[id] else { return }
        await engine.simulateAppUnresponsive(window.pid)
    }

    private func closeActiveExternally() async {
        guard let id = tabBar?.viewModel.activeTabID, let window = state.windowIDs[id] else { return }
        await engine.simulateWindowClosed(window)
    }

    private func retitleActive() async {
        guard let id = tabBar?.viewModel.activeTabID, let window = state.windowIDs[id] else { return }
        let titles = ["Inbox (3) — Mail", "A much longer window title that will need to be truncated in the tab", "Untitled"]
        await engine.simulateTitleChange(window, to: titles[Int.random(in: 0..<titles.count)])
    }

    private func listenForEvents() {
        let events = engine.events
        eventsTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: WindowEvent) {
        switch event {
        case let .appeared(descriptor):
            let id = state.appendTab(for: descriptor)
            state.log("window appeared → new tab \(descriptor.title)")
            push()
            tabBar?.viewModel.select(id)
        case let .disappeared(window):
            guard let id = state.tabID(for: window) else { return }
            state.log("window gone → tab removed: \(state.title(for: id) ?? "?")")
            state.removeTab(id)
            push()
            focusActive()
        case let .changed(descriptor, .titleChanged):
            guard let id = state.tabID(for: descriptor.id) else { return }
            state.setTitle(descriptor.title, for: id)
            push()
        case let .appUnresponsive(pid):
            for (tab, window) in state.windowIDs where window.pid == pid { state.statuses[tab] = .unresponsive }
            state.log("app \(pid) unresponsive")
            push()
        default:
            break
        }
    }
}

// MARK: - State

@MainActor
@Observable
final class PlaygroundState {
    var group = WindowGroup(name: "Playground")
    var windowIDs: [GroupTab.ID: WindowIdentifier] = [:]
    var statuses: [GroupTab.ID: TabStatus] = [:]
    var log: [String] = []
    var active: GroupTab?
    var openedCount = 0

    func load(windows: [WindowDescriptor]) {
        group = WindowGroup(id: group.id, name: group.name)
        windowIDs.removeAll()
        statuses.removeAll()
        for window in windows { appendTab(for: window) }
        group.activeTabID = group.tabs.first?.id
    }

    @discardableResult
    func appendTab(for descriptor: WindowDescriptor) -> GroupTab.ID {
        let tab = GroupTab(reference: WindowReference(
            bundleIdentifier: descriptor.bundleIdentifier ?? "",
            appDisplayName: descriptor.appName,
            lastKnownTitle: descriptor.title,
            lastKnownFrame: descriptor.frame
        ), preGroupFrame: descriptor.frame)
        group.tabs.append(tab)
        windowIDs[tab.id] = descriptor.id
        return tab.id
    }

    func removeTab(_ id: GroupTab.ID) {
        group.tabs.removeAll { $0.id == id }
        windowIDs[id] = nil
        statuses[id] = nil
        if group.activeTabID == id { group.activeTabID = group.tabs.first?.id }
    }

    func reorder(_ order: [GroupTab.ID]) {
        let byID = Dictionary(uniqueKeysWithValues: group.tabs.map { ($0.id, $0) })
        group.tabs = order.compactMap { byID[$0] }
    }

    func setTitle(_ title: String, for id: GroupTab.ID) {
        guard let index = group.tabs.firstIndex(where: { $0.id == id }) else { return }
        group.tabs[index].reference.lastKnownTitle = title
    }

    func tabID(for window: WindowIdentifier) -> GroupTab.ID? {
        windowIDs.first { $0.value == window }?.key
    }

    func title(for id: GroupTab.ID) -> String? {
        group.tabs.first { $0.id == id }?.reference.lastKnownTitle
    }

    func refreshActive() {
        active = group.tabs.first { $0.id == group.activeTabID }
    }

    func log(_ line: String) {
        let time = Date.now.formatted(date: .omitted, time: .standard)
        log.append("\(time)  \(line)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}

struct PlaygroundActions {
    let reset: () -> Void
    let addWindow: () -> Void
    let addMany: () -> Void
    let disconnectActive: () -> Void
    let ambiguousActive: () -> Void
    let searchingActive: () -> Void
    let minimizeActive: () -> Void
    let fullscreenActive: () -> Void
    let hangActiveApp: () -> Void
    let clearStatuses: () -> Void
    let closeActiveExternally: () -> Void
    let renameActiveExternally: () -> Void
    let keyboardFocus: () -> Void
}

// MARK: - View

private struct PlaygroundView: View {
    let state: PlaygroundState
    let actions: PlaygroundActions

    var body: some View {
        HSplitView {
            activeWindow
                .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
            controls
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 360, maxHeight: .infinity)
        }
    }

    /// Stands in for the real window of the active tab.
    private var activeWindow: some View {
        VStack(spacing: 10) {
            if let tab = state.active {
                Image(nsImage: AppIconProvider.shared.icon(forBundleIdentifier: tab.reference.bundleIdentifier))
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                Text(tab.reference.appDisplayName).font(.title2.weight(.semibold))
                Text(tab.reference.lastKnownTitle)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            } else {
                Text("No group").font(.title2.weight(.semibold))
                Text("Press Reset to load mock windows.").foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Simulate").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Button("Reset", action: actions.reset)
                    Button("Open window", action: actions.addWindow)
                }
                GridRow {
                    Button("Open 6 (overflow)", action: actions.addMany)
                    Button("Focus bar (keys)", action: actions.keyboardFocus)
                }
                GridRow {
                    Button("Disconnect active", action: actions.disconnectActive)
                    Button("Ambiguous active", action: actions.ambiguousActive)
                }
                GridRow {
                    Button("Searching active", action: actions.searchingActive)
                    Button("Hang active app", action: actions.hangActiveApp)
                }
                GridRow {
                    Button("Retitle active", action: actions.renameActiveExternally)
                    Button("Close active (app)", action: actions.closeActiveExternally)
                }
                GridRow {
                    Button("Minimize active", action: actions.minimizeActive)
                    Button("Fullscreen active", action: actions.fullscreenActive)
                }
                GridRow {
                    Button("All bound", action: actions.clearStatuses)
                }
            }
            .controlSize(.small)
            Divider()
            Text("Intents and engine log").font(.headline)
            ScrollViewReader { proxy in
                List(Array(state.log.enumerated()), id: \.offset) { item in
                    Text(item.element)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .id(item.offset)
                }
                .listStyle(.plain)
                .onChange(of: state.log.count) { _, count in
                    proxy.scrollTo(count - 1, anchor: .bottom)
                }
            }
        }
        .padding(12)
    }
}
#endif
