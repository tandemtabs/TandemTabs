import CoreGraphics
import Observation
import TandemCore

/// User intents raised by the tab bar. The coordinator wires these to `GroupManager` and the
/// window engine. Every closure runs on the main actor and has a no-op default.
public struct TabBarIntents {
    /// Make this tab the group's active tab (raise its window). Also sent when the active tab is
    /// clicked again, so the coordinator can re-raise a buried window.
    public var select: @MainActor (Tab.ID) -> Void = { _ in }
    /// The full tab order after a reorder (sent once per completed drag or keyboard move).
    public var reorder: @MainActor ([Tab.ID]) -> Void = { _ in }
    /// Remove the tab from the group. Must never close the window.
    public var remove: @MainActor (Tab.ID) -> Void = { _ in }
    /// Detach the tab into its own window position. The point is where the drag ended, in global
    /// top-left coordinates, or nil when detached from a menu.
    public var detach: @MainActor (Tab.ID, CGPoint?) -> Void = { _, _ in }
    /// Close the real window. Only sent after the user confirmed.
    public var closeWindow: @MainActor (Tab.ID) -> Void = { _ in }
    public var ungroupAll: @MainActor () -> Void = {}
    /// The new group name, or nil to clear it.
    public var rename: @MainActor (String?) -> Void = { _ in }
    /// The "+" button: add a window to this group.
    public var addTab: @MainActor () -> Void = {}
    /// Keyboard navigation ended (Escape). The coordinator should return focus to the active window.
    public var endKeyboardNavigation: @MainActor () -> Void = {}

    public init() {}
}

/// UI state for one group's tab bar.
///
/// The view model applies purely visual changes (selection, order, removal) immediately so the
/// bar feels instant, and reports each change through `intents`. The coordinator stays
/// authoritative: it pushes the real state back with `apply(group:statuses:)`.
@MainActor
@Observable
public final class TabBarViewModel {
    public struct DragState: Equatable, Sendable {
        public let tabID: Tab.ID
        public let originalOrder: [Tab.ID]
        /// The tab has been pulled far enough out of the bar that releasing it detaches it.
        public var isDetaching: Bool
    }

    public enum FocusMove: Sendable {
        case next, previous, first, last
    }

    public private(set) var groupID: WindowGroup.ID
    public private(set) var groupName: String?
    public private(set) var tabs: [TabItem]
    public private(set) var activeTabID: Tab.ID?
    /// The tab with the keyboard focus ring, when the bar is being navigated by keyboard.
    public private(set) var keyboardFocusedTabID: Tab.ID?
    /// True while the tab bar has keyboard focus.
    public var isKeyboardNavigating = false {
        didSet {
            guard isKeyboardNavigating != oldValue else { return }
            if isKeyboardNavigating {
                if keyboardFocusedTabID == nil { keyboardFocusedTabID = activeTabID ?? tabs.first?.id }
            }
        }
    }
    public private(set) var drag: DragState?

    @ObservationIgnored public var intents = TabBarIntents()
    /// Asks the user to confirm closing a real window. The controller installs an alert.
    @ObservationIgnored public var confirmCloseWindow: @MainActor (TabItem) async -> Bool = { _ in false }
    /// Asks the user for a group name. Returns nil when cancelled, "" to clear the name.
    @ObservationIgnored public var promptForGroupName: @MainActor (String?) async -> String? = { _ in nil }

    public init(group: WindowGroup, statuses: [Tab.ID: TabStatus] = [:]) {
        groupID = group.id
        groupName = group.name
        tabs = []
        apply(group: group, statuses: statuses)
    }

    // MARK: Coordinator updates

    /// Replaces the displayed state with the authoritative group. Cancels any drag whose tab vanished.
    public func apply(group: WindowGroup, statuses: [Tab.ID: TabStatus] = [:]) {
        groupID = group.id
        groupName = group.name
        tabs = group.tabs.map { TabItem(tab: $0, status: statuses[$0.id] ?? .bound) }
        if let active = group.activeTabID, contains(active) {
            activeTabID = active
        } else {
            activeTabID = tabs.first?.id
        }
        if let focused = keyboardFocusedTabID, !contains(focused) {
            keyboardFocusedTabID = isKeyboardNavigating ? activeTabID : nil
        }
        if let drag, !contains(drag.tabID) { self.drag = nil }
    }

    public func setStatus(_ status: TabStatus, for id: Tab.ID) {
        guard let index = index(of: id) else { return }
        tabs[index].status = status
    }

    public func setTitle(_ title: String, for id: Tab.ID) {
        guard let index = index(of: id) else { return }
        tabs[index].title = title
    }

    // MARK: Queries

    public func index(of id: Tab.ID) -> Int? { tabs.firstIndex { $0.id == id } }
    public func contains(_ id: Tab.ID) -> Bool { index(of: id) != nil }
    public var activeIndex: Int? { activeTabID.flatMap(index(of:)) }
    public var tabOrder: [Tab.ID] { tabs.map(\.id) }

    public var accessibilityLabel: String {
        if let groupName, !groupName.isEmpty { return "Tab group \(groupName)" }
        return "Tab group"
    }

    // MARK: Selection

    public func select(_ id: Tab.ID) {
        guard contains(id) else { return }
        activeTabID = id
        if isKeyboardNavigating { keyboardFocusedTabID = id }
        intents.select(id)
    }

    /// Selects the next tab, wrapping around.
    public func selectNext() { selectRelative(1) }
    /// Selects the previous tab, wrapping around.
    public func selectPrevious() { selectRelative(-1) }

    /// ⌃⌥1…9: numbers 1–8 pick that position, 9 always picks the last tab.
    public func selectTab(number: Int) {
        guard !tabs.isEmpty, (1...9).contains(number) else { return }
        let index = number == 9 ? tabs.count - 1 : number - 1
        guard tabs.indices.contains(index) else { return }
        select(tabs[index].id)
    }

    private func selectRelative(_ offset: Int) {
        guard !tabs.isEmpty else { return }
        let current = activeIndex ?? 0
        let next = (current + offset % tabs.count + tabs.count) % tabs.count
        select(tabs[next].id)
    }

    // MARK: Removal

    /// The ✕ button: removes the tab from the group. The window stays open.
    public func remove(_ id: Tab.ID) {
        guard removeLocally(id) else { return }
        intents.remove(id)
    }

    /// Detaches the tab. `point` is in global top-left coordinates.
    public func detach(_ id: Tab.ID, at point: CGPoint? = nil) {
        guard removeLocally(id) else { return }
        intents.detach(id, point)
    }

    /// "Close Window…": asks for confirmation, then asks the coordinator to close the real window.
    /// The tab stays until the engine reports the window gone (the app may show a save prompt).
    /// Returns true when the close was requested.
    @discardableResult
    public func requestCloseWindow(_ id: Tab.ID) async -> Bool {
        guard let item = tabs.first(where: { $0.id == id }) else { return false }
        guard await confirmCloseWindow(item), contains(id) else { return false }
        intents.closeWindow(id)
        return true
    }

    public func ungroupAll() {
        intents.ungroupAll()
    }

    public func addTab() {
        intents.addTab()
    }

    /// Removes the tab from local state and picks a neighbor if it was active.
    private func removeLocally(_ id: Tab.ID) -> Bool {
        guard let index = index(of: id) else { return false }
        if drag?.tabID == id { drag = nil }
        tabs.remove(at: index)
        let neighbor = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        if activeTabID == id { activeTabID = neighbor }
        if keyboardFocusedTabID == id { keyboardFocusedTabID = neighbor }
        return true
    }

    // MARK: Rename

    public func renameGroup(to name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard normalized != groupName else { return }
        groupName = normalized
        intents.rename(normalized)
    }

    /// Prompts for a name and applies it. Returns true when the name changed.
    @discardableResult
    public func requestRename() async -> Bool {
        guard let answer = await promptForGroupName(groupName) else { return false }
        let before = groupName
        renameGroup(to: answer)
        return groupName != before
    }

    // MARK: Reorder

    /// Moves a tab to `index` (clamped) and reports the new order.
    public func move(_ id: Tab.ID, to index: Int) {
        let before = tabOrder
        moveLocally(id, to: index)
        if tabOrder != before { intents.reorder(tabOrder) }
    }

    /// Moves a tab one or more positions left (negative) or right (positive).
    public func move(_ id: Tab.ID, by offset: Int) {
        guard let current = index(of: id) else { return }
        move(id, to: current + offset)
    }

    private func moveLocally(_ id: Tab.ID, to index: Int) {
        guard let from = self.index(of: id), !tabs.isEmpty else { return }
        let to = min(max(index, 0), tabs.count - 1)
        guard from != to else { return }
        let item = tabs.remove(at: from)
        tabs.insert(item, at: to)
    }

    // MARK: Drag

    public func beginDrag(_ id: Tab.ID) {
        guard contains(id) else { return }
        drag = DragState(tabID: id, originalOrder: tabOrder, isDetaching: false)
    }

    /// Live reorder while dragging. Reported once, in `endDrag`.
    public func dragMoved(to index: Int) {
        guard let drag, !drag.isDetaching else { return }
        moveLocally(drag.tabID, to: index)
    }

    /// Marks whether releasing now would detach the tab. While detaching, the tab returns to its
    /// original slot so the strip previews what stays behind.
    public func setDragDetaching(_ detaching: Bool) {
        guard var drag, drag.isDetaching != detaching else { return }
        if detaching { restoreOrder(drag.originalOrder) }
        drag.isDetaching = detaching
        self.drag = drag
    }

    /// Finishes a drag. `point` is the release point in global top-left coordinates.
    public func endDrag(at point: CGPoint? = nil) {
        guard let drag else { return }
        self.drag = nil
        if drag.isDetaching {
            restoreOrder(drag.originalOrder)
            detach(drag.tabID, at: point)
        } else if tabOrder != drag.originalOrder {
            intents.reorder(tabOrder)
        }
    }

    public func cancelDrag() {
        guard let drag else { return }
        self.drag = nil
        restoreOrder(drag.originalOrder)
    }

    private func restoreOrder(_ order: [Tab.ID]) {
        let byID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        let restored = order.compactMap { byID[$0] }
        // Keep tabs that arrived during the drag at the end.
        let extra = tabs.filter { !order.contains($0.id) }
        tabs = restored + extra
    }

    // MARK: Keyboard navigation

    public func moveKeyboardFocus(_ move: FocusMove) {
        guard !tabs.isEmpty else { keyboardFocusedTabID = nil; return }
        let current = keyboardFocusedTabID.flatMap(index(of:)) ?? activeIndex ?? 0
        let next: Int = switch move {
        case .next: min(current + 1, tabs.count - 1)
        case .previous: max(current - 1, 0)
        case .first: 0
        case .last: tabs.count - 1
        }
        keyboardFocusedTabID = tabs[next].id
    }

    public func setKeyboardFocus(_ id: Tab.ID?) {
        guard let id else { keyboardFocusedTabID = nil; return }
        if contains(id) { keyboardFocusedTabID = id }
    }

    public func activateKeyboardFocusedTab() {
        if let id = keyboardFocusedTabID { select(id) }
    }

    public func removeKeyboardFocusedTab() {
        if let id = keyboardFocusedTabID { remove(id) }
    }

    public func moveKeyboardFocusedTab(by offset: Int) {
        if let id = keyboardFocusedTabID { move(id, by: offset) }
    }

    public func endKeyboardNavigation() {
        isKeyboardNavigating = false
        keyboardFocusedTabID = nil
        intents.endKeyboardNavigation()
    }
}
