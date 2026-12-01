import CoreGraphics
import Foundation
import TandemCore
import Testing
@testable import TandemUI

/// Records every intent the view model raises.
@MainActor
final class IntentRecorder {
    enum Event: Equatable {
        case select(GroupTab.ID)
        case reorder([GroupTab.ID])
        case remove(GroupTab.ID)
        case detach(GroupTab.ID, CGPoint?)
        case closeWindow(GroupTab.ID)
        case ungroupAll
        case rename(String?)
        case addWindow(WindowIdentifier)
        case endKeyboardNavigation
        case moveGroup(CGSize, Bool)
    }

    var events: [Event] = []

    func install(on model: TabBarViewModel) {
        model.intents.select = { [unowned self] in events.append(.select($0)) }
        model.intents.reorder = { [unowned self] in events.append(.reorder($0)) }
        model.intents.remove = { [unowned self] in events.append(.remove($0)) }
        model.intents.detach = { [unowned self] in events.append(.detach($0, $1)) }
        model.intents.closeWindow = { [unowned self] in events.append(.closeWindow($0)) }
        model.intents.ungroupAll = { [unowned self] in events.append(.ungroupAll) }
        model.intents.rename = { [unowned self] in events.append(.rename($0)) }
        model.intents.addWindow = { [unowned self] in events.append(.addWindow($0)) }
        model.intents.endKeyboardNavigation = { [unowned self] in events.append(.endKeyboardNavigation) }
        model.intents.moveGroup = { [unowned self] in events.append(.moveGroup($0, $1)) }
    }
}

@MainActor
func makeGroup(_ count: Int = 4, activeIndex: Int? = 0, name: String? = nil) -> WindowGroup {
    let tabs = (0..<count).map { i in
        GroupTab(reference: WindowReference(
            bundleIdentifier: "com.example.app\(i)", appDisplayName: "App \(i)", lastKnownTitle: "Window \(i)"
        ))
    }
    return WindowGroup(name: name, tabs: tabs, activeTabID: activeIndex.map { tabs[$0].id })
}

@MainActor
@Suite struct TabBarViewModelTests {
    let group: WindowGroup
    let model: TabBarViewModel
    let recorder = IntentRecorder()
    var ids: [GroupTab.ID] { group.tabs.map(\.id) }

    init() {
        group = makeGroup()
        model = TabBarViewModel(group: group)
        recorder.install(on: model)
    }

    // MARK: Group move

    @Test func backgroundDragReportsMoveGroup() {
        model.moveGroup(by: CGSize(width: 12, height: -4), ended: false)
        model.moveGroup(by: CGSize(width: 20, height: 3), ended: true)
        #expect(recorder.events == [.moveGroup(CGSize(width: 12, height: -4), false), .moveGroup(CGSize(width: 20, height: 3), true)])
    }

    @Test func hiddenNativeTabStatusIsDimmed() {
        #expect(TabStatus.hiddenNativeTab.isDimmed)
        #expect(TabStatus.hiddenNativeTab.needsIndicator)
        #expect(TabStatus.hiddenNativeTab.localizedDescription != nil)
    }

    // MARK: Apply

    @Test func initialStateMirrorsGroup() {
        #expect(model.tabOrder == ids)
        #expect(model.activeTabID == ids[0])
        #expect(model.tabs[1].title == "Window 1")
        #expect(model.tabs[1].appName == "App 1")
        #expect(model.tabs.allSatisfy { $0.status == .bound })
    }

    @Test func applyFallsBackToFirstTabWhenActiveMissing() {
        var g = group
        g.activeTabID = UUID()
        model.apply(group: g)
        #expect(model.activeTabID == ids[0])
        model.apply(group: WindowGroup())
        #expect(model.activeTabID == nil)
        #expect(model.tabs.isEmpty)
    }

    @Test func applyMapsStatuses() {
        model.apply(group: group, statuses: [ids[1]: .disconnected, ids[2]: .ambiguous(candidates: 2)])
        #expect(model.tabs[1].status == .disconnected)
        #expect(model.tabs[2].status == .ambiguous(candidates: 2))
        model.setStatus(.unresponsive, for: ids[3])
        #expect(model.tabs[3].status == .unresponsive)
    }

    @Test func tabStatusFromBindingState() {
        let window = WindowIdentifier(pid: 1, token: 1)
        #expect(TabStatus(binding: .bound(window)) == .bound)
        #expect(TabStatus(binding: .bound(window), isUnresponsive: true) == .unresponsive)
        #expect(TabStatus(binding: .searching) == .searching)
        #expect(TabStatus(binding: .disconnected) == .disconnected)
        #expect(TabStatus(binding: .ambiguous([window, window])) == .ambiguous(candidates: 2))
        #expect(TabStatus.bound.needsIndicator == false)
        let minimized = WindowDescriptor(
            id: window, bundleIdentifier: nil, appName: "A", title: "T", frame: .zero, isMinimized: true
        )
        var fullscreen = minimized
        fullscreen.isFullscreen = true
        #expect(TabStatus(binding: .bound(window), window: minimized) == .minimized)
        #expect(TabStatus(binding: .bound(window), window: fullscreen) == .fullscreenUnsupported)
        #expect(TabStatus(binding: .bound(window), isUnresponsive: true, window: fullscreen) == .unresponsive)
        #expect(TabStatus(binding: .disconnected, window: minimized) == .disconnected)
        #expect(TabStatus.minimized.isDimmed)
        #expect(!TabStatus.fullscreenUnsupported.isDimmed)
        #expect(TabStatus.disconnected.localizedDescription != nil)
    }

    @Test func displayTitleFallsBackToAppName() {
        let item = TabItem(id: UUID(), title: "  ", appName: "Finder", bundleIdentifier: nil)
        #expect(item.displayTitle == "Finder")
        #expect(item.accessibilityLabel == "Finder")
        let titled = TabItem(id: UUID(), title: "Docs", appName: "Chrome", bundleIdentifier: nil)
        #expect(titled.accessibilityLabel == "Chrome, Docs")
    }

    // MARK: Selection

    @Test func selectUpdatesActiveAndRaisesIntent() {
        model.select(ids[2])
        #expect(model.activeTabID == ids[2])
        #expect(recorder.events == [.select(ids[2])])
    }

    @Test func selectingActiveTabReRaises() {
        model.select(ids[0])
        #expect(recorder.events == [.select(ids[0])])
    }

    @Test func selectUnknownTabIsIgnored() {
        model.select(UUID())
        #expect(model.activeTabID == ids[0])
        #expect(recorder.events.isEmpty)
    }

    @Test func selectNextAndPreviousWrap() {
        model.selectPrevious()
        #expect(model.activeTabID == ids[3])
        model.selectNext()
        #expect(model.activeTabID == ids[0])
        model.selectNext()
        #expect(model.activeTabID == ids[1])
    }

    @Test func selectTabByNumberNineIsLast() {
        model.selectTab(number: 2)
        #expect(model.activeTabID == ids[1])
        model.selectTab(number: 9)
        #expect(model.activeTabID == ids[3])
        model.selectTab(number: 7) // Out of range: ignored.
        #expect(model.activeTabID == ids[3])
        model.selectTab(number: 0)
        #expect(recorder.events.count == 2)
    }

    // MARK: Reorder

    @Test func moveReordersAndReportsOnce() {
        model.move(ids[0], to: 2)
        #expect(model.tabOrder == [ids[1], ids[2], ids[0], ids[3]])
        #expect(recorder.events == [.reorder(model.tabOrder)])
        #expect(model.activeTabID == ids[0], "Reordering keeps the selection")
    }

    @Test func moveClampsAndSkipsNoOps() {
        model.move(ids[3], to: 99)
        model.move(ids[0], by: -1)
        #expect(model.tabOrder == ids)
        #expect(recorder.events.isEmpty)
        model.move(ids[3], to: -5)
        #expect(model.tabOrder.first == ids[3])
    }

    @Test func dragReordersLiveAndCommitsOnEnd() {
        model.beginDrag(ids[0])
        model.dragMoved(to: 1)
        model.dragMoved(to: 3)
        #expect(model.tabOrder == [ids[1], ids[2], ids[3], ids[0]])
        #expect(recorder.events.isEmpty, "No reorder until the drag ends")
        model.endDrag()
        #expect(recorder.events == [.reorder([ids[1], ids[2], ids[3], ids[0]])])
        #expect(model.drag == nil)
    }

    @Test func dragBackToStartReportsNothing() {
        model.beginDrag(ids[1])
        model.dragMoved(to: 3)
        model.dragMoved(to: 1)
        model.endDrag()
        #expect(recorder.events.isEmpty)
    }

    @Test func cancelDragRestoresOrder() {
        model.beginDrag(ids[0])
        model.dragMoved(to: 2)
        model.cancelDrag()
        #expect(model.tabOrder == ids)
        #expect(recorder.events.isEmpty)
    }

    // MARK: Detach

    @Test func dragOutDetachesAtPointAndRestoresOrder() {
        let point = CGPoint(x: 400, y: 300)
        model.beginDrag(ids[1])
        model.dragMoved(to: 3)
        model.setDragDetaching(true)
        #expect(model.tabOrder == ids, "Pulling out previews the remaining order")
        model.endDrag(at: point)
        #expect(model.tabOrder == [ids[0], ids[2], ids[3]])
        #expect(recorder.events == [.detach(ids[1], point)])
    }

    @Test func dragBackIntoBarCancelsDetach() {
        model.beginDrag(ids[1])
        model.setDragDetaching(true)
        model.setDragDetaching(false)
        model.dragMoved(to: 2)
        model.endDrag(at: .zero)
        #expect(recorder.events == [.reorder([ids[0], ids[2], ids[1], ids[3]])])
    }

    @Test func detachActiveTabSelectsNeighbor() {
        model.select(ids[3])
        recorder.events.removeAll()
        model.detach(ids[3])
        #expect(model.activeTabID == ids[2], "The last tab falls back to its left neighbor")
        #expect(recorder.events == [.detach(ids[3], nil)])
    }

    // MARK: Remove / close

    @Test func removeActiveTabSelectsRightNeighbor() {
        model.select(ids[1])
        recorder.events.removeAll()
        model.remove(ids[1])
        #expect(model.tabOrder == [ids[0], ids[2], ids[3]])
        #expect(model.activeTabID == ids[2])
        #expect(recorder.events == [.remove(ids[1])])
    }

    @Test func removeInactiveTabKeepsSelection() {
        model.remove(ids[2])
        #expect(model.activeTabID == ids[0])
    }

    @Test func singleTabGroupStaysAGroup() {
        let single = makeGroup(1)
        let model = TabBarViewModel(group: single)
        model.select(single.tabs[0].id)
        model.selectNext()
        #expect(model.activeTabID == single.tabs[0].id)
        #expect(model.groupID == single.id)
    }

    @Test func selectingMinimizedTabStillRaisesSelectIntent() {
        model.setStatus(.minimized, for: ids[2])
        model.select(ids[2])
        #expect(recorder.events == [.select(ids[2])], "The coordinator de-minimizes on select")
        #expect(model.tabs[2].status == .minimized)
    }

    @Test func localGroupStaysConsistentWithModel() {
        model.move(ids[0], to: 3)
        model.remove(ids[1])
        model.setTitle("Renamed", for: ids[2])
        #expect(model.group.tabs.map(\.id) == [ids[2], ids[3], ids[0]])
        #expect(model.group.activeTabID == ids[0])
        #expect(model.group.tabs[0].reference.lastKnownTitle == "Renamed")
    }

    @Test func removeLastRemainingTabLeavesEmptyBar() {
        let single = makeGroup(1)
        let model = TabBarViewModel(group: single)
        model.remove(single.tabs[0].id)
        #expect(model.tabs.isEmpty)
        #expect(model.activeTabID == nil)
    }

    @Test func removeUnknownTabIsIgnored() {
        model.remove(UUID())
        #expect(model.tabs.count == 4)
        #expect(recorder.events.isEmpty)
    }

    @Test func closeWindowRequiresConfirmationAndKeepsTab() async {
        var asked: [String] = []
        model.confirmCloseWindow = { item in asked.append(item.displayTitle); return true }
        let requested = await model.requestCloseWindow(ids[2])
        #expect(requested)
        #expect(asked == ["Window 2"])
        #expect(recorder.events == [.closeWindow(ids[2])])
        #expect(model.contains(ids[2]), "The tab stays until the engine reports the window gone")
    }

    @Test func closeWindowCancelledDoesNothing() async {
        model.confirmCloseWindow = { _ in false }
        let requested = await model.requestCloseWindow(ids[2])
        #expect(!requested)
        #expect(recorder.events.isEmpty)
    }

    @Test func closeWindowDefaultsToNotClosing() async {
        // Without a presenter installed nothing is ever closed.
        #expect(await model.requestCloseWindow(ids[0]) == false)
        #expect(recorder.events.isEmpty)
    }

    // MARK: Group actions

    @Test func renameTrimsAndClears() async {
        model.renameGroup(to: "  Research ")
        #expect(model.groupName == "Research")
        model.renameGroup(to: "Research")
        model.renameGroup(to: "   ")
        #expect(model.groupName == nil)
        #expect(recorder.events == [.rename("Research"), .rename(nil)])

        model.promptForGroupName = { current in
            #expect(current == nil)
            return "Work"
        }
        #expect(await model.requestRename())
        #expect(model.groupName == "Work")
        model.promptForGroupName = { _ in nil }
        #expect(await model.requestRename() == false)
        #expect(model.groupName == "Work")
    }

    @Test func ungroupForwardsIntent() {
        model.ungroupAll()
        #expect(recorder.events == [.ungroupAll])
    }

    // MARK: Window picker

    static let pickerItems = [
        WindowPickerItem(windowID: WindowIdentifier(pid: 10, token: 1), appName: "Terminal",
                         bundleIdentifier: "com.apple.Terminal", title: "zsh"),
        WindowPickerItem(windowID: WindowIdentifier(pid: 11, token: 2), appName: "Notes",
                         bundleIdentifier: "com.apple.Notes", title: "", isMinimized: true),
    ]

    @Test func addButtonPresentsPickerWithFreshItems() {
        var provided = Self.pickerItems
        model.intents.windowPickerItems = { provided }
        var presented: [[WindowPickerItem]] = []
        model.presentWindowPicker = { presented.append($0) }

        model.addTab()
        provided.removeFirst()
        model.addTab()

        #expect(presented == [Self.pickerItems, [Self.pickerItems[1]]])
        #expect(recorder.events.isEmpty) // opening the picker adds nothing
    }

    @Test func addButtonPresentsEmptyPicker() {
        var presented: [[WindowPickerItem]] = []
        model.presentWindowPicker = { presented.append($0) }
        model.addTab()
        #expect(presented == [[]])
    }

    @Test func choosingAPickerItemRaisesAddWindow() {
        model.addWindow(Self.pickerItems[1])
        #expect(recorder.events == [.addWindow(WindowIdentifier(pid: 11, token: 2))])
    }

    @Test func pickerItemLabels() {
        #expect(Self.pickerItems[0].displayTitle == "zsh")
        #expect(Self.pickerItems[0].accessibilityLabel == "Terminal, zsh")
        #expect(Self.pickerItems[1].displayTitle == "Notes window")
        #expect(Self.pickerItems[1].accessibilityLabel == "Notes, Notes window, minimized")
    }

    @Test func accessibilityLabelUsesGroupName() {
        #expect(model.accessibilityLabel == "Tab group")
        model.renameGroup(to: "Docs")
        #expect(model.accessibilityLabel == "Tab group Docs")
    }

    // MARK: Keyboard

    @Test func keyboardNavigationStartsOnActiveTab() {
        model.select(ids[2])
        model.isKeyboardNavigating = true
        #expect(model.keyboardFocusedTabID == ids[2])
    }

    @Test func keyboardFocusMovesAndClamps() {
        model.isKeyboardNavigating = true
        model.moveKeyboardFocus(.previous)
        #expect(model.keyboardFocusedTabID == ids[0])
        model.moveKeyboardFocus(.next)
        model.moveKeyboardFocus(.next)
        #expect(model.keyboardFocusedTabID == ids[2])
        model.moveKeyboardFocus(.last)
        model.moveKeyboardFocus(.next)
        #expect(model.keyboardFocusedTabID == ids[3])
        model.moveKeyboardFocus(.first)
        #expect(model.keyboardFocusedTabID == ids[0])
        #expect(recorder.events.isEmpty, "Moving focus does not switch tabs")
    }

    @Test func keyboardActivateRemoveAndMove() {
        model.isKeyboardNavigating = true
        model.moveKeyboardFocus(.next)
        model.activateKeyboardFocusedTab()
        #expect(model.activeTabID == ids[1])
        model.moveKeyboardFocusedTab(by: 1)
        #expect(model.tabOrder == [ids[0], ids[2], ids[1], ids[3]])
        #expect(model.keyboardFocusedTabID == ids[1], "Focus follows the moved tab")
        model.removeKeyboardFocusedTab()
        #expect(model.keyboardFocusedTabID == ids[3])
        #expect(recorder.events == [
            .select(ids[1]),
            .reorder([ids[0], ids[2], ids[1], ids[3]]),
            .remove(ids[1]),
        ])
    }

    @Test func endKeyboardNavigationClearsFocus() {
        model.isKeyboardNavigating = true
        model.endKeyboardNavigation()
        #expect(!model.isKeyboardNavigating)
        #expect(model.keyboardFocusedTabID == nil)
        #expect(recorder.events == [.endKeyboardNavigation])
    }

    @Test func applyMovesKeyboardFocusOffRemovedTab() {
        model.isKeyboardNavigating = true
        model.moveKeyboardFocus(.last)
        var g = group
        g.tabs.removeLast()
        model.apply(group: g)
        #expect(model.keyboardFocusedTabID == ids[0])
    }
}
