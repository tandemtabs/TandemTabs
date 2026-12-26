import CoreGraphics
import Coordinator
import Foundation
import GroupManager
import TandemControl
import TandemCore

/// Executes control requests against the coordinator (ADR-0015). Main actor, like the coordinator.
@MainActor
public final class ControlHandler {
    public typealias Response = ControlProtocol.Response
    public typealias ControlError = ControlProtocol.ControlError

    let coordinator: GroupCoordinator
    let appVersion: String
    /// Visible frames of the displays, top-left coordinates, primary first.
    let displays: @MainActor () -> [CGRect]
    let setDiagnostics: @MainActor (Bool) -> Void
    /// Called for every request that changes something (the app counts them for its menu).
    public var onMutation: @MainActor (String) -> Void = { _ in }

    public init(
        coordinator: GroupCoordinator,
        appVersion: String,
        displays: @escaping @MainActor () -> [CGRect],
        setDiagnostics: @escaping @MainActor (Bool) -> Void
    ) {
        self.coordinator = coordinator
        self.appVersion = appVersion
        self.displays = displays
        self.setDiagnostics = setDiagnostics
    }

    public func handle(_ request: ControlProtocol.Request) async -> Response {
        guard let method = ControlProtocol.methods.first(where: { $0.name == request.method }) else {
            return Response(id: request.id, error: .unknownMethod)
        }
        coordinator.diagnostics?.log("control.request", ["method": request.method])
        if method.mutates { onMutation(request.method) }
        do {
            return Response(id: request.id, result: try await run(request.method, request.params))
        } catch let error as ControlError {
            return Response(id: request.id, error: error)
        } catch {
            return Response(id: request.id, error: .failed("\(error)"))
        }
    }

    // MARK: Methods

    private func run(_ method: String, _ p: JSONValue) async throws -> JSONValue {
        switch method {
        case "help":
            return .array(ControlProtocol.methods.map { m in
                .object(["name": .string(m.name), "summary": .string(m.summary),
                         "params": .array(m.params.map { .object(["name": .string($0.name), "type": .string($0.type),
                                                                    "description": .string($0.description), "required": .bool($0.required)]) })])
            })
        case "status":
            return .object([
                "version": .string(appVersion),
                "protocol": .number(Double(ControlProtocol.version)),
                "accessibility": .bool(coordinator.isPermissionGranted),
                "groups": .number(Double(coordinator.workspace.groups.count)),
                "windows": .number(Double(manageableWindows.count)),
                "diagnostics": .bool(coordinator.diagnostics != nil),
                "focusedWindow": coordinator.focusedWindow.map { .string($0.shortID) } ?? .null,
                "currentGroup": coordinator.currentGroupID.map { .string($0.uuidString) } ?? .null,
            ])
        case "displays.list":
            return .array(displays().enumerated().map { index, frame in
                .object(["index": .number(Double(index)), "frame": json(frame), "primary": .bool(index == 0)])
            })
        case "windows.list":
            return .array(manageableWindows.map(windowJSON))
        case "groups.list":
            return .array(coordinator.workspace.groups.map(groupJSON))
        case "groups.create":
            guard let ids = p["windows"]?.array?.compactMap(\.string), !ids.isEmpty else {
                throw ControlError.badParams("`windows` must be a non-empty array of window ids")
            }
            let windows = try ids.map(window)
            guard let groupID = await coordinator.createGroup(with: windows[0]) else { throw failure("create the group") }
            for extra in windows.dropFirst() {
                if await coordinator.addWindow(extra, to: groupID) == nil { throw failure("add \(extra.shortID)") }
            }
            if let name = p["name"]?.string { coordinator.renameGroup(groupID, to: name) }
            await coordinator.waitForFrameSync()
            return groupResult(groupID)
        case "groups.addWindow":
            let groupID = try group(p)
            let id = try window(try string(p, "window"))
            guard await coordinator.addWindow(id, to: groupID) != nil else { throw failure("add the window") }
            await coordinator.waitForFrameSync()
            return groupResult(groupID)
        case "groups.rename":
            let groupID = try group(p)
            let name = try string(p, "name")
            coordinator.renameGroup(groupID, to: name.isEmpty ? nil : name)
            return groupResult(groupID)
        case "groups.setFrame":
            let groupID = try group(p)
            let frame = CGRect(x: try number(p, "x"), y: try number(p, "y"), width: try number(p, "width"), height: try number(p, "height"))
            guard frame.width >= 100, frame.height >= 100 else { throw ControlError.badParams("width and height must be at least 100") }
            coordinator.setGroupContentFrame(groupID, to: frame)
            await coordinator.waitForFrameSync()
            return groupResult(groupID)
        case "groups.moveToDisplay":
            let groupID = try group(p)
            let screens = displays()
            let index = Int(try number(p, "display"))
            guard screens.indices.contains(index) else { throw ControlError.badParams("display must be 0..<\(screens.count)") }
            guard let content = coordinator.group(groupID)?.contentFrame else { throw ControlError.failed("the group has no frame yet") }
            let from = screens.max { overlap($0, content) < overlap($1, content) } ?? screens[0]
            let to = screens[index]
            let size = CGSize(width: min(content.width, to.width), height: min(content.height, to.height - coordinator.barHeight))
            let dx = content.minX - from.minX, dy = content.minY - from.minY
            let origin = CGPoint(x: to.minX + min(max(0, dx), to.width - size.width),
                                 y: to.minY + min(max(coordinator.barHeight, dy), to.height - size.height))
            coordinator.setGroupContentFrame(groupID, to: CGRect(origin: origin, size: size).integral)
            await coordinator.waitForFrameSync()
            return groupResult(groupID)
        case "groups.fillScreen":
            let groupID = try group(p)
            let on = try boolean(p, "on")
            if on != coordinator.isFilled(groupID) { await coordinator.toggleFillScreen(groupID) }
            return groupResult(groupID)
        case "groups.split":
            let tabID = try tab(p)
            let partner = try p["with"].map { _ in try resolve(try string(p, "with"), in: coordinator.workspace.allTabs.map(\.id), kind: "tab") { $0 } }
            guard let groupID = coordinator.workspace.group(containing: tabID)?.id else { throw ControlError.notFound("tab") }
            if let partner, coordinator.workspace.group(containing: partner)?.id != groupID {
                throw ControlError.badParams("`with` must be a tab in the same group")
            }
            await coordinator.showSideBySide(tabID, with: partner)
            guard coordinator.isSplit(groupID) else { throw failure("show the tabs side by side") }
            if let ratio = p["ratio"]?.double {
                coordinator.setSplitRatio(groupID, ratio)
                if let content = coordinator.group(groupID)?.contentFrame { coordinator.setGroupContentFrame(groupID, to: content) }
                await coordinator.waitForFrameSync()
            }
            return groupResult(groupID)
        case "groups.unsplit":
            let groupID = try group(p)
            await coordinator.endSideBySide(groupID)
            return groupResult(groupID)
        case "groups.ungroup":
            let groupID = try group(p)
            await coordinator.ungroup(groupID)
            return .object(["ungrouped": .string(groupID.uuidString)])
        case "tabs.select":
            let tabID = try tab(p)
            await coordinator.selectTab(tabID)
            guard let bound = coordinator.boundWindow(of: tabID), coordinator.focusedWindow == bound else { throw failure("show the tab") }
            return .object(["selected": .string(tabID.uuidString), "window": .string(bound.shortID)])
        case "tabs.remove":
            let tabID = try tab(p)
            await coordinator.removeTab(tabID)
            return .object(["removed": .string(tabID.uuidString)])
        case "windows.pip":
            let id = try window(try string(p, "window"))
            let on = try boolean(p, "on")
            guard await coordinator.setPictureInPicture(on, for: id) else { throw failure("change picture in picture") }
            return .object(["window": .string(id.shortID), "pictureInPicture": .bool(coordinator.isInPictureInPicture(id))])
        case "windows.focus":
            let id = try window(try string(p, "window"))
            if let tabID = coordinator.tabID(boundTo: id) {
                await coordinator.selectTab(tabID)
            } else {
                do throws(WindowEngineError) {
                    try await coordinator.engine.focus(id)
                } catch {
                    throw ControlError.failed(error.userDescription(subject: "the window"))
                }
            }
            return .object(["focused": .string(id.shortID)])
        case "diagnostics.tail":
            guard let recorder = coordinator.diagnostics else {
                throw ControlError("diagnostics_off", "Diagnostics are off. Call diagnostics.set {on: true} or use the menu bar item.")
            }
            let count = min(max(p["count"]?.int ?? 100, 1), DiagnosticsRecorder.ringCapacity)
            return try JSONValue.from(Array(recorder.entries.suffix(count)))
        case "diagnostics.set":
            setDiagnostics(try boolean(p, "on"))
            return .object(["diagnostics": .bool(coordinator.diagnostics != nil)])
        default:
            throw ControlError.unknownMethod
        }
    }

    // MARK: Lookup

    private var manageableWindows: [WindowDescriptor] {
        let me = ProcessInfo.processInfo.processIdentifier
        return coordinator.windows.values
            .filter { $0.id.pid != me }
            .sorted { ($0.appName, $0.id.pid, $0.id.token) < ($1.appName, $1.id.pid, $1.id.token) }
    }

    private func window(_ text: String) throws -> WindowIdentifier {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let pid = Int32(parts[0]), let token = UInt64(parts[1]) else {
            throw ControlError.badParams("window ids look like pid:token (from windows.list), got \(text)")
        }
        guard let id = coordinator.windows.keys.first(where: { $0.pid == pid && $0.token == token }) else {
            throw ControlError.notFound("no open window \(text); call windows.list")
        }
        return id
    }

    /// Full UUID or a unique prefix of at least 4 characters.
    private func resolve<ID>(_ text: String, in ids: [ID], kind: String, uuid: (ID) -> UUID) throws -> ID {
        let needle = text.uppercased()
        let matches = ids.filter { uuid($0).uuidString == needle || (needle.count >= 4 && uuid($0).uuidString.hasPrefix(needle)) }
        guard let first = matches.first else { throw ControlError.notFound("no \(kind) \(text)") }
        guard matches.count == 1 else { throw ControlError.badParams("\(kind) id \(text) is ambiguous") }
        return first
    }

    private func group(_ p: JSONValue) throws -> WindowGroup.ID {
        try resolve(try string(p, "group"), in: coordinator.workspace.groups.map(\.id), kind: "group") { $0 }
    }

    private func tab(_ p: JSONValue) throws -> GroupTab.ID {
        try resolve(try string(p, "tab"), in: coordinator.workspace.allTabs.map(\.id), kind: "tab") { $0 }
    }

    private func string(_ p: JSONValue, _ key: String) throws -> String {
        guard let value = p[key]?.string else { throw ControlError.badParams("`\(key)` (string) is required") }
        return value
    }

    private func number(_ p: JSONValue, _ key: String) throws -> CGFloat {
        guard let value = p[key]?.double else { throw ControlError.badParams("`\(key)` (number) is required") }
        return CGFloat(value)
    }

    private func boolean(_ p: JSONValue, _ key: String) throws -> Bool {
        guard let value = p[key]?.bool else { throw ControlError.badParams("`\(key)` (boolean) is required") }
        return value
    }

    /// A failure, with the coordinator's latest notice as the reason when there is one.
    private func failure(_ action: String) -> ControlError {
        ControlError.failed("Could not \(action)" + (coordinator.notices.last.map { ": \($0.message)" } ?? "."))
    }

    // MARK: JSON

    private func json(_ rect: CGRect?) -> JSONValue {
        guard let rect else { return .null }
        return .object(["x": .number(rect.minX), "y": .number(rect.minY), "width": .number(rect.width), "height": .number(rect.height)])
    }

    private func windowJSON(_ d: WindowDescriptor) -> JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(d.id.shortID), "app": .string(d.appName), "bundleId": d.bundleIdentifier.map(JSONValue.string) ?? .null,
            "title": .string(d.title), "frame": json(d.frame), "minimized": .bool(d.isMinimized), "fullscreen": .bool(d.isFullscreen),
            "focused": .bool(coordinator.focusedWindow == d.id),
            "pictureInPicture": .bool(coordinator.isInPictureInPicture(d.id)),
        ]
        if let tabID = coordinator.tabID(boundTo: d.id) {
            object["tab"] = .string(tabID.uuidString)
            object["group"] = coordinator.workspace.group(containing: tabID).map { .string($0.id.uuidString) } ?? .null
        }
        return .object(object)
    }

    private func groupJSON(_ group: WindowGroup) -> JSONValue {
        let statuses = coordinator.statuses(for: group)
        return .object([
            "id": .string(group.id.uuidString),
            "name": group.name.map(JSONValue.string) ?? .null,
            "frame": json(group.contentFrame),
            "filled": .bool(coordinator.isFilled(group.id)),
            "split": group.split.map { .object(["left": .string($0.leading.uuidString), "right": .string($0.trailing.uuidString), "ratio": .number($0.ratio)]) } ?? .null,
            "activeTab": group.activeTabID.map { .string($0.uuidString) } ?? .null,
            "current": .bool(coordinator.currentGroupID == group.id),
            "tabs": .array(group.tabs.map { tab in
                .object([
                    "id": .string(tab.id.uuidString), "app": .string(tab.reference.appDisplayName),
                    "title": .string(tab.reference.lastKnownTitle),
                    "window": coordinator.boundWindow(of: tab.id).map { .string($0.shortID) } ?? .null,
                    "status": statuses[tab.id].map { .string("\($0)") } ?? .string("ok"),
                ])
            }),
        ])
    }

    private func groupResult(_ groupID: WindowGroup.ID) -> JSONValue {
        coordinator.group(groupID).map(groupJSON) ?? .object(["group": .string(groupID.uuidString), "gone": .bool(true)])
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }
}
