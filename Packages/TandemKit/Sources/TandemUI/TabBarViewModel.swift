import CoreGraphics
import GroupManager
import Observation
import TandemCore

/// User intents raised by the tab bar. The coordinator wires these to `GroupManager` and the
/// window engine. Every closure runs on the main actor and has a no-op default.
public struct TabBarIntents {
    /// Make this tab the group's active tab (raise its window). Also sent when the active tab is
    /// clicked again, so the coordinator can re-raise a buried window.
    public var select: @MainActor (GroupTab.ID) -> Void = { _ in }
    /// The full tab order after a reorder (sent once per completed drag or keyboard move).
    public var reorder: @MainActor ([GroupTab.ID]) -> Void = { _ in }
    /// Remove the tab from the group. Must never close the window.
    public var remove: @MainActor (GroupTab.ID) -> Void = { _ in }
    /// Detach the tab into its own window position. The point is where the drag ended, in global
    /// top-left coordinates, or nil when detached from a menu.
    public var detach: @MainActor (GroupTab.ID, CGPoint?) -> Void = { _, _ in }
    /// Close the real window. Only sent after the user confirmed.
    public var closeWindow: @MainActor (GroupTab.ID) -> Void = { _ in }
    public var ungroupAll: @MainActor () -> Void = {}
    /// The new group name, or nil to clear it.
    public var rename: @MainActor (String?) -> Void = { _ in }
    /// The "+" picker's candidates: windows that can join this group, in display order.
    /// Asked each time the picker opens.
    public var windowPickerItems: @MainActor () -> [WindowPickerItem] = { [] }
    /// The user picked a window in the "+" picker: add it to this group and select it.
    public var addWindow: @MainActor (WindowIdentifier) -> Void = { _ in }
    /// Keyboard navigation ended (Escape). The coordinator should return focus to the active window.
    public var endKeyboardNavigation: @MainActor () -> Void = {}
    /// The bar background is being dragged: move the whole group. The translation is in points
    /// (top-left convention, +y = down) from where the drag started; `ended` is true on release.
    public var moveGroup: @MainActor (_ translation: CGSize, _ ended: Bool) -> Void = { _, _ in }
    /// Fill the screen with the group, or restore its previous size (ADR-0010).
    public var toggleFillScreen: @MainActor () -> Void = {}
    /// Turn "Minimize Background Tabs" on or off for this group (ADR-0012).
    public var setMinimizesInactiveTabs: @MainActor (Bool) -> Void = { _ in }
    /// Show this tab side by side with the active one (ADR-0016).
    public var showSideBySide: @MainActor (GroupTab.ID) -> Void = { _ in }
    /// Back to one tab at a time.
    public var endSideBySide: @MainActor () -> Void = {}
    /// Show the tab's window in a picture-in-picture panel, or close it (ADR-0017).
    public var togglePictureInPicture: @MainActor (GroupTab.ID) -> Void = { _ in }

    public init() {}
}

/// UI state for one group's tab bar.
///
/// The view model keeps a local copy of the `WindowGroup` and applies selection, reorder and
/// removal to it immediately (through the `Workspace` group operations from `GroupManager`), so
/// the bar feels instant, then reports each change through `intents`. The coordinator stays
/// authoritative: it pushes the real state back with `apply(group:statuses:)`.
@MainActor
@Observable
public final class TabBarViewModel {
    public struct DragState: Equatable, Sendable {
        public let tabID: GroupTab.ID
        public let originalOrder: [GroupTab.ID]
        /// The tab has been pulled far enough out of the bar that releasing it detaches it.
        public var isDetaching: Bool
    }

    public enum FocusMove: Sendable {
        case next, previous, first, last
    }

    /// The local copy of the group. Tab order is display order.
    public private(set) var group: WindowGroup
    public private(set) var statuses: [GroupTab.ID: TabStatus] = [:]
    public var groupID: WindowGroup.ID { group.id }
    public var groupName: String? { group.name }
    public var activeTabID: GroupTab.ID? { group.activeTabID }
    public var minimizesInactiveTabs: Bool { group.minimizesInactiveTabs == true }
    /// The two tabs shown side by side, or empty (ADR-0016).
    public var splitTabIDs: Set<GroupTab.ID> { group.split.map { Set($0.tabIDs) } ?? [] }
    public var isSplit: Bool { group.split != nil }
    public var tabs: [TabItem] { group.tabs.map { TabItem(tab: $0, status: statuses[$0.id] ?? .bound) } }
    /// The tab with the keyboard focus ring, when the bar is being navigated by keyboard.
    public private(set) var keyboardFocusedTabID: GroupTab.ID?
    /// True while the tab bar has keyboard focus.
    public var isKeyboardNavigating = false {
        didSet {
            guard isKeyboardNavigating != oldValue else { return }
            if isKeyboardNavigating {
                if keyboardFocusedTabID == nil { keyboardFocusedTabID = activeTabID ?? group.tabs.first?.id }
            }
        }
    }
    public private(set) var drag: DragState?
    /// The group fills the screen (set by the coordinator; drives the menu title).
    public var isFilled = false

    @ObservationIgnored public var intents = TabBarIntents()
    /// Asks the user to confirm closing a real window. The controller installs an alert.
    @ObservationIgnored public var confirmCloseWindow: @MainActor (TabItem) async -> Bool = { _ in false }
    /// Shows the window picker for the given items (the controller installs a native menu
    /// anchored to the "+" button). Picking an item must call `addWindow(_:)`.
    @ObservationIgnored public var presentWindowPicker: @MainActor ([WindowPickerItem]) -> Void = { _ in }
    /// Frame of the "+" button in the strip's coordinates (top-left origin), set by the view so
    /// the picker can anchor to it.
    @ObservationIgnored public var addButtonFrame: CGRect?
    /// Asks the user for a group name. Returns nil when cancelled, "" to clear the name.
    @ObservationIgnored public var promptForGroupName: @MainActor (String?) async -> String? = { _ in nil }

    public init(group: WindowGroup, statuses: [GroupTab.ID: TabStatus] = [:]) {
        self.group = group
        apply(group: group, statuses: statuses)
    }

    // MARK: Coordinator updates

    /// Replaces the displayed state with the authoritative group. Cancels any drag whose tab vanished.
    public func apply(group: WindowGroup, statuses: [GroupTab.ID: TabStatus] = [:]) {
        var group = group
        if group.activeTabID.map({ id in !group.tabs.contains { $0.id == id } }) ?? true {
            group.activeTabID = group.tabs.first?.id
        }
        // The coordinator pushes state on every engine event; an unchanged push must not
        // invalidate the SwiftUI strip (performance: most events change nothing in the bar).
        if group == self.group, statuses == self.statuses { return }
        self.group = group
        self.statuses = statuses
        if let focused = keyboardFocusedTabID, !contains(focused) {
            keyboardFocusedTabID = isKeyboardNavigating ? activeTabID : nil
        }
        if let drag, !contains(drag.tabID) { self.drag = nil }
    }

    public func setStatus(_ status: TabStatus, for id: GroupTab.ID) {
        guard contains(id) else { return }
        statuses[id] = status == .bound ? nil : status
    }

    public func setTitle(_ title: String, for id: GroupTab.ID) {
        guard let index = index(of: id) else { return }
        group.tabs[index].reference.lastKnownTitle = title
    }

    // MARK: Queries

    public func index(of id: GroupTab.ID) -> Int? { group.tabs.firstIndex { $0.id == id } }
    public func contains(_ id: GroupTab.ID) -> Bool { index(of: id) != nil }
    public var activeIndex: Int? { activeTabID.flatMap(index(of:)) }
    public var tabOrder: [GroupTab.ID] { group.tabs.map(\.id) }

    public var accessibilityLabel: String {
        if let groupName, !groupName.isEmpty { return "Tab group \(groupName)" }
        return "Tab group"
    }

    // MARK: Selection

    public func select(_ id: GroupTab.ID) {
        guard (try? mutateGroup({ ws throws(GroupStoreError) in try ws.selectTab(id) })) != nil else { return }
        if isKeyboardNavigating { keyboardFocusedTabID = id }
        intents.select(id)
    }

    /// Selects the next tab, wrapping around.
    public func selectNext() { selectRelative(1) }
    /// Selects the previous tab, wrapping around.
    public func selectPrevious() { selectRelative(-1) }

    /// ⌃⌥1…9: numbers 1–8 pick that position, 9 always picks the last tab.
    public func selectTab(number: Int) {
        guard (1...9).contains(number) else { return }
        let index = number == 9 ? group.tabs.count - 1 : number - 1
        let groupID = group.id
        guard let id = try? mutateGroup({ ws throws(GroupStoreError) in try ws.selectTab(at: index, in: groupID) })
        else { return }
        select(id)
    }

    private func selectRelative(_ offset: Int) {
        let groupID = group.id
        guard let id = try? mutateGroup({ ws throws(GroupStoreError) in
            try ws.selectAdjacentTab(in: groupID, offset: offset)
        }) else { return }
        select(id)
    }

    /// Runs a `Workspace` group operation on the local group. Throws (and changes nothing)
    /// when the operation fails. An operation that deletes the group leaves an empty group.
    @discardableResult
    private func mutateGroup<T>(_ operation: (inout Workspace) throws(GroupStoreError) -> T) throws(GroupStoreError) -> T {
        var workspace = Workspace(groups: [group])
        let result = try operation(&workspace)
        if let updated = workspace.groups.first(where: { $0.id == group.id }) {
            group = updated
        } else {
            group.tabs.removeAll()
            group.activeTabID = nil
        }
        return result
    }

    // MARK: Removal

    /// The ✕ button: removes the tab from the group. The window stays open.
    public func remove(_ id: GroupTab.ID) {
        guard removeLocally(id) else { return }
        intents.remove(id)
    }

    /// Detaches the tab. `point` is in global top-left coordinates.
    public func detach(_ id: GroupTab.ID, at point: CGPoint? = nil) {
        guard removeLocally(id) else { return }
        intents.detach(id, point)
    }

    /// "Close Window…": asks for confirmation, then asks the coordinator to close the real window.
    /// The tab stays until the engine reports the window gone (the app may show a save prompt).
    /// Returns true when the close was requested.
    @discardableResult
    public func requestCloseWindow(_ id: GroupTab.ID) async -> Bool {
        guard let tab = group.tabs.first(where: { $0.id == id }) else { return false }
        let item = TabItem(tab: tab, status: statuses[id] ?? .bound)
        guard await confirmCloseWindow(item), contains(id) else { return false }
        intents.closeWindow(id)
        return true
    }

    public func ungroupAll() {
        intents.ungroupAll()
    }

    /// The "+" button (or "+" key): opens the window picker with fresh candidates.
    public func addTab() {
        presentWindowPicker(windowPickerItems())
    }

    /// The candidates the picker would show right now.
    public func windowPickerItems() -> [WindowPickerItem] {
        intents.windowPickerItems()
    }

    /// A window was picked: ask the coordinator to add it to this group.
    public func addWindow(_ item: WindowPickerItem) {
        intents.addWindow(item.windowID)
    }

    /// Dragging the bar background moves the group (the coordinator owns the move).
    public func toggleFillScreen() { intents.toggleFillScreen() }
    public func showSideBySide(_ tabID: GroupTab.ID) { intents.showSideBySide(tabID) }
    public func endSideBySide() { intents.endSideBySide() }
    public func togglePictureInPicture(_ tabID: GroupTab.ID) { intents.togglePictureInPicture(tabID) }

    public func toggleMinimizesInactiveTabs() {
        let enabled = !minimizesInactiveTabs
        group.minimizesInactiveTabs = enabled ? true : nil
        intents.setMinimizesInactiveTabs(enabled)
    }

    public func moveGroup(by translation: CGSize, ended: Bool) {
        intents.moveGroup(translation, ended)
    }

    /// Removes the tab from local state and picks a neighbor if it was active.
    private func removeLocally(_ id: GroupTab.ID) -> Bool {
        guard let index = index(of: id),
              (try? mutateGroup({ ws throws(GroupStoreError) in try ws.removeTab(id) })) != nil
        else { return false }
        if drag?.tabID == id { drag = nil }
        statuses[id] = nil
        if keyboardFocusedTabID == id {
            keyboardFocusedTabID = group.tabs.isEmpty ? nil : group.tabs[min(index, group.tabs.count - 1)].id
        }
        return true
    }

    // MARK: Rename

    public func renameGroup(to name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard normalized != groupName else { return }
        group.name = normalized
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
    public func move(_ id: GroupTab.ID, to index: Int) {
        let before = tabOrder
        moveLocally(id, to: index)
        if tabOrder != before { intents.reorder(tabOrder) }
    }

    /// Moves a tab one or more positions left (negative) or right (positive).
    public func move(_ id: GroupTab.ID, by offset: Int) {
        guard let current = index(of: id) else { return }
        move(id, to: current + offset)
    }

    private func moveLocally(_ id: GroupTab.ID, to index: Int) {
        guard let from = self.index(of: id) else { return }
        let to = min(max(index, 0), group.tabs.count - 1)
        guard from != to else { return }
        try? mutateGroup { ws throws(GroupStoreError) in try ws.moveTab(id, toIndex: to) }
    }

    // MARK: Drag

    public func beginDrag(_ id: GroupTab.ID) {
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

    private func restoreOrder(_ order: [GroupTab.ID]) {
        let byID = Dictionary(uniqueKeysWithValues: group.tabs.map { ($0.id, $0) })
        let restored = order.compactMap { byID[$0] }
        // Keep tabs that arrived during the drag at the end.
        let extra = group.tabs.filter { !order.contains($0.id) }
        group.tabs = restored + extra
    }

    // MARK: Keyboard navigation

    public func moveKeyboardFocus(_ move: FocusMove) {
        let tabs = group.tabs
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

    public func setKeyboardFocus(_ id: GroupTab.ID?) {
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
