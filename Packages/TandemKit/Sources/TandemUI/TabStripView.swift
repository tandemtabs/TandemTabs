import AppKit
import SwiftUI
import TandemCore

/// The tab bar content: tabs, overflow scrolling, "+" button, drag to reorder/detach,
/// context menus, keyboard navigation and VoiceOver support.
struct TabStripView: View {
    @Bindable var model: TabBarViewModel
    let icons: AppIconProvider
    var appearance: TabBarAppearance = .shared

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var dragTranslation: CGSize = .zero
    @State private var dragStartIndex: Int?
    /// Mouse location (AppKit screen coordinates) where a drag of the bar background started.
    @State private var groupDragStart: CGPoint?

    /// How far (vertically) a tab must be pulled out of the bar before release detaches it.
    private var detachDistance: CGFloat { appearance.barHeight * 1.4 }
    private static let plusButtonWidth: CGFloat = 28
    private static let horizontalPadding: CGFloat = 6
    /// Coordinate space of the whole strip (the hosting view), used to anchor the window picker.
    private static let stripSpace = "TabStrip"

    private var animation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.12)
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            // Transparent, so clicks here go through to the window below.
            Color.clear.frame(height: TabBarGeometry.windowGap).allowsHitTesting(false)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var bar: some View {
        GeometryReader { geometry in
            let available = geometry.size.width - Self.plusButtonWidth - Self.horizontalPadding * 3
            let layout = TabStripLayout(
                tabCount: model.tabs.count, availableWidth: available,
                minTabWidth: appearance.minTabWidth, maxTabWidth: appearance.maxTabWidth
            )
            HStack(spacing: Self.horizontalPadding) {
                tabScroller(layout: layout)
                    .frame(width: max(0, min(available, layout.contentWidth)), alignment: .leading)
                plusButton
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.horizontalPadding)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(groupDragGesture)
        }
        .frame(minHeight: barShapeHeight, maxHeight: barShapeHeight)
        .coordinateSpace(.named(Self.stripSpace))
        .background(barBackground)
        .contentShape(Rectangle())
        .contextMenu { groupMenuItems }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: handleKey)
        .onChange(of: model.isKeyboardNavigating) { _, navigating in
            if isFocused != navigating { isFocused = navigating }
        }
        .onChange(of: isFocused) { _, focused in
            // Keyboard navigation is started only by `TabBarController.beginKeyboardNavigation()`;
            // SwiftUI may focus the strip on its own in the non-key panel, so only losing focus ends it.
            if !focused, model.isKeyboardNavigating { model.endKeyboardNavigation() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityAddTraits(.isTabBar)
    }

    // MARK: Pieces

    /// The drawn bar: the panel height minus the gap above the window.
    private var barShapeHeight: CGFloat { appearance.barHeight - TabBarGeometry.windowGap }

    private var barBackground: some View {
        let shape = RoundedRectangle(cornerRadius: TabBarGeometry.cornerRadius, style: .continuous)
        return shape
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay {
                if appearance.tinted {
                    shape.fill(appearance.accentColor.opacity(0.14))
                }
            }
            .overlay { innerBorder(shape) }
    }

    /// A hairline just inside the edge, brighter at the top, like the inner border macOS and
    /// VS Code draw on dark windows. In light mode it is a soft dark line instead.
    @Environment(\.colorScheme) private var colorScheme

    private func innerBorder(_ shape: RoundedRectangle) -> some View {
        let dark = colorScheme == .dark
        let base: Color = dark ? .white : .black
        let gradient = LinearGradient(
            colors: dark ? [base.opacity(0.18), base.opacity(0.07)] : [base.opacity(0.10), base.opacity(0.14)],
            startPoint: .top, endPoint: .bottom
        )
        return shape.strokeBorder(gradient, lineWidth: 1)
    }

    private func tabScroller(layout: TabStripLayout) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: layout.spacing) {
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, item in
                        tabCell(item, index: index, layout: layout)
                    }
                }
                .frame(height: appearance.barHeight - 6)
            }
            .scrollDisabled(!layout.isOverflowing)
            .scrollClipDisabled(false)
            .animation(animation, value: model.tabOrder)
            .onChange(of: model.activeTabID) { _, id in reveal(id, proxy: proxy) }
            .onChange(of: model.keyboardFocusedTabID) { _, id in reveal(id, proxy: proxy) }
            .onAppear { reveal(model.activeTabID, proxy: proxy) }
        }
    }

    private func reveal(_ id: GroupTab.ID?, proxy: ScrollViewProxy) {
        guard let id else { return }
        withAnimation(animation) { proxy.scrollTo(id) }
    }

    private func tabCell(_ item: TabItem, index: Int, layout: TabStripLayout) -> some View {
        let isDragged = model.drag?.tabID == item.id
        let isDetaching = isDragged && (model.drag?.isDetaching ?? false)
        return TabCell(
            item: item,
            icon: icons.icon(forBundleIdentifier: item.bundleIdentifier),
            isActive: model.activeTabID == item.id,
            isOtherPane: model.activeTabID != item.id && model.splitTabIDs.contains(item.id),
            isKeyboardFocused: isFocused && model.isKeyboardNavigating && model.keyboardFocusedTabID == item.id,
            isDragged: isDragged,
            isDetaching: isDetaching,
            animation: animation,
            accent: appearance.accentColor,
            fontSize: appearance.titleFontSize,
            iconSize: appearance.iconSize,
            onSelect: { model.select(item.id) },
            onRemove: { model.remove(item.id) }
        )
        .frame(width: layout.tabWidth)
        .offset(isDragged ? dragOffset(for: index, layout: layout) : .zero)
        .zIndex(isDragged ? 1 : 0)
        .id(item.id)
        .gesture(dragGesture(for: item, layout: layout))
        .contextMenu { tabMenuItems(item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(accessibilityValue(for: item, index: index))
        // "selected" is spoken through the value: the SwiftUI trait is not reliably exposed by macOS AX.
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows this window")
        .accessibilityAction { model.select(item.id) }
        .accessibilityAction(named: "Remove from Group") { model.remove(item.id) }
        .accessibilityAction(named: "Detach") { model.detach(item.id) }
        .accessibilityAction(named: "Move Left") { model.move(item.id, by: -1) }
        .accessibilityAction(named: "Move Right") { model.move(item.id, by: 1) }
        .accessibilityAction(named: "Close Window…") { Task { await model.requestCloseWindow(item.id) } }
    }

    private func accessibilityValue(for item: TabItem, index: Int) -> String {
        var parts = ["Tab \(index + 1) of \(model.tabs.count)"]
        if model.activeTabID == item.id { parts.append("selected") }
        if model.splitTabIDs.contains(item.id) { parts.append("side by side") }
        if let status = item.status.localizedDescription { parts.append(status) }
        return parts.joined(separator: ", ")
    }

    private var plusButton: some View {
        Button(action: model.addTab) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: Self.plusButtonWidth - 4, height: Self.plusButtonWidth - 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .foregroundStyle(.secondary)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.stripSpace)) } action: { frame in
            model.addButtonFrame = frame
        }
        .help("Add a window to this group")
        .accessibilityLabel("Add Window to Group")
        .accessibilityHint("Shows the windows you can add")
    }

    @ViewBuilder
    private func tabMenuItems(_ item: TabItem) -> some View {
        if model.splitTabIDs.contains(item.id) {
            Button("End Side by Side") { model.endSideBySide() }
        } else if model.tabs.count >= 2, model.activeTabID != item.id || model.isSplit == false {
            Button(model.activeTabID == item.id ? "Show Side by Side" : "Show Side by Side with Current Tab") {
                model.showSideBySide(item.id)
            }
        }
        if item.status == .pictureInPicture || item.status == .bound {
            Button(item.status == .pictureInPicture ? "Close Picture in Picture" : "Picture in Picture") {
                model.togglePictureInPicture(item.id)
            }
        }
        Divider()
        Button("Detach") { model.detach(item.id) }
        Button("Remove from Group") { model.remove(item.id) }
        Divider()
        Button("Close Window…") { Task { await model.requestCloseWindow(item.id) } }
        Divider()
        groupMenuItems
    }

    @ViewBuilder
    private var groupMenuItems: some View {
        Button(model.isFilled ? "Restore Size" : "Fill Screen") { model.toggleFillScreen() }
        Toggle("Minimize Background Tabs", isOn: Binding(
            get: { model.minimizesInactiveTabs },
            set: { if $0 != model.minimizesInactiveTabs { model.toggleMinimizesInactiveTabs() } }
        ))
        .help("Only the selected tab stays on screen and in Mission Control; switching plays the minimize animation")
        Button("Rename Group…") { Task { await model.requestRename() } }
        Button("Ungroup All") { model.ungroupAll() }
    }

    // MARK: Drag

    private func dragOffset(for index: Int, layout: TabStripLayout) -> CGSize {
        let start = dragStartIndex ?? index
        // The live reorder already moved the tab `index - start` slots; compensate for that.
        let x = dragTranslation.width - CGFloat(index - start) * layout.stride
        let y = (model.drag?.isDetaching ?? false) ? dragTranslation.height : 0
        return CGSize(width: x, height: y)
    }

    private func dragGesture(for item: TabItem, layout: TabStripLayout) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { value in
                if model.drag?.tabID != item.id {
                    model.beginDrag(item.id)
                    dragStartIndex = model.index(of: item.id)
                    if model.activeTabID != item.id { model.select(item.id) }
                }
                dragTranslation = value.translation
                model.setDragDetaching(abs(value.translation.height) > detachDistance)
                if let start = dragStartIndex, !(model.drag?.isDetaching ?? false) {
                    let target = layout.targetIndex(draggingFrom: start, translation: value.translation.width)
                    withAnimation(animation) { model.dragMoved(to: target) }
                }
            }
            .onEnded { _ in
                let point = TabBarGeometry.topLeftPoint(
                    fromAppKit: NSEvent.mouseLocation,
                    primaryScreenHeight: NSScreen.screens.first?.frame.maxY ?? 0
                )
                withAnimation(animation) {
                    model.endDrag(at: point)
                    dragTranslation = .zero
                }
                dragStartIndex = nil
            }
    }

    /// Dragging the empty bar background moves the whole group. Uses the global mouse location,
    /// because the panel itself moves while dragging.
    private var groupDragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in
                let location = NSEvent.mouseLocation
                let start = groupDragStart ?? location
                if groupDragStart == nil { groupDragStart = location }
                model.moveGroup(by: CGSize(width: location.x - start.x, height: start.y - location.y), ended: false)
            }
            .onEnded { _ in
                let location = NSEvent.mouseLocation
                let start = groupDragStart ?? location
                groupDragStart = nil
                model.moveGroup(by: CGSize(width: location.x - start.x, height: start.y - location.y), ended: true)
            }
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let moveTab = press.modifiers.contains(.option)
        switch press.key {
        case .leftArrow:
            moveTab ? model.moveKeyboardFocusedTab(by: -1) : model.moveKeyboardFocus(.previous)
        case .rightArrow:
            moveTab ? model.moveKeyboardFocusedTab(by: 1) : model.moveKeyboardFocus(.next)
        case .home, .upArrow:
            model.moveKeyboardFocus(.first)
        case .end, .downArrow:
            model.moveKeyboardFocus(.last)
        case .return, .space:
            model.activateKeyboardFocusedTab()
        case .delete, .deleteForward:
            model.removeKeyboardFocusedTab()
        case .escape:
            if model.drag != nil { model.cancelDrag() } else { model.endKeyboardNavigation() }
        default:
            if press.characters == "+" { model.addTab(); return .handled }
            return .ignored
        }
        return .handled
    }
}

// MARK: - Tab cell

private struct TabCell: View {
    let item: TabItem
    let icon: NSImage
    let isActive: Bool
    /// The other window of a side-by-side pair: on screen, but without the focus (ADR-0016).
    let isOtherPane: Bool
    let isKeyboardFocused: Bool
    let isDragged: Bool
    let isDetaching: Bool
    let animation: Animation?
    let accent: Color
    let fontSize: CGFloat
    let iconSize: CGFloat
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    private var showsCloseButton: Bool { isHovered || isKeyboardFocused }

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .saturation(item.status.isDimmed ? 0 : 1)
                .opacity(item.status.isDimmed ? 0.55 : 1)
            Text(item.displayTitle)
                .font(.system(size: fontSize, weight: isActive ? .semibold : .regular))
                .foregroundStyle(item.status.isDimmed ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            statusIndicator
            closeButton
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(maxHeight: .infinity)
        .background(background)
        .overlay(alignment: .bottom) {
            if isActive || isOtherPane {
                Capsule().fill(accent.opacity(isActive ? 1 : 0.4)).frame(height: 2).padding(.horizontal, 6)
            }
        }
        .overlay {
            if isKeyboardFocused {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
            }
        }
        .opacity(isDetaching ? 0.6 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: isDragged ? 4 : 0, y: 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(animation) { isHovered = hovering }
        }
        .help(item.status.localizedDescription.map { "\(item.displayTitle)\n\($0)" } ?? item.displayTitle)
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(backgroundColor)
            .shadow(color: .black.opacity(isActive ? 0.12 : 0), radius: 1, y: 0.5)
    }

    private var backgroundColor: Color {
        if isActive || isDragged { return Color(nsColor: .controlBackgroundColor) }
        if isOtherPane { return Color(nsColor: .controlBackgroundColor).opacity(0.6) }
        if isHovered { return Color.primary.opacity(0.07) }
        return .clear
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if item.status == .searching {
            ProgressView().controlSize(.mini).frame(width: 14, height: 14)
        } else if let symbol = item.status.symbolName {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(item.status == .disconnected || item.status == .minimized || item.status == .hiddenNativeTab
                    || item.status == .pictureInPicture
                    ? Color.secondary : Color.orange)
        }
    }

    private var closeButton: some View {
        Button(action: onRemove) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle(cornerRadius: 4))
        .foregroundStyle(.secondary)
        .opacity(showsCloseButton ? 1 : 0)
        .allowsHitTesting(showsCloseButton)
        .help("Remove from Group (the window stays open)")
        .accessibilityHidden(true) // Exposed as the tab's "Remove from Group" action instead.
    }
}

/// A borderless button that shows a subtle fill on hover and press.
private struct HoverButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        HoverButtonBody(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct HoverButtonBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : (isHovered ? 0.09 : 0)))
                )
                .onHover { isHovered = $0 }
        }
    }
}
