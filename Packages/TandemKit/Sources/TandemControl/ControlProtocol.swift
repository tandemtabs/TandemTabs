import Foundation

/// The TandemTabs control protocol (ADR-0015): newline-delimited JSON over a Unix domain socket
/// that only the user's own processes can open. One request per line, one response per line.
public enum ControlProtocol {
    public static let version = 1

    /// `~/Library/Application Support/TandemTabs/control.sock`.
    public static var socketURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TandemTabs/control.sock")
    }

    public struct Request: Codable, Sendable, Equatable {
        public var id: Int
        public var method: String
        public var params: JSONValue

        public init(id: Int, method: String, params: JSONValue = .object([:])) {
            self.id = id
            self.method = method
            self.params = params
        }
    }

    public struct Response: Codable, Sendable, Equatable {
        public var id: Int
        public var result: JSONValue?
        public var error: ControlError?

        public init(id: Int, result: JSONValue? = nil, error: ControlError? = nil) {
            self.id = id
            self.result = result
            self.error = error
        }
    }

    public struct ControlError: Codable, Sendable, Equatable, Error {
        public var code: String
        public var message: String

        public init(_ code: String, _ message: String) {
            self.code = code
            self.message = message
        }

        public static func badParams(_ message: String) -> ControlError { .init("bad_params", message) }
        public static func notFound(_ message: String) -> ControlError { .init("not_found", message) }
        public static func failed(_ message: String) -> ControlError { .init("failed", message) }
        public static let unknownMethod = ControlError("unknown_method", "Unknown method. Call `help` for the list.")
        public static let disabled = ControlError("disabled", "Automation is off. Turn it on in TandemTabs → Settings → Automation.")
    }

    /// Every method, with a one-line description and its parameters (served by `help` and turned
    /// into MCP tools).
    public struct Method: Sendable {
        public let name: String
        public let summary: String
        /// Parameter name → (JSON type, description, required).
        public let params: [(name: String, type: String, description: String, required: Bool)]
        /// Whether the method changes windows or groups (MCP annotations).
        public let mutates: Bool
    }

    public static let methods: [Method] = [
        Method(name: "status", summary: "TandemTabs version, permission state and counts.", params: [], mutates: false),
        Method(name: "displays.list", summary: "Connected displays with their visible frames (top-left coordinates, points).", params: [], mutates: false),
        Method(name: "windows.list", summary: "Open windows TandemTabs can manage: id (pid:token), app, title, frame, state, and the group/tab holding it.", params: [], mutates: false),
        Method(name: "groups.list", summary: "Groups with their tabs, active tab, frame and state.", params: [], mutates: false),
        Method(name: "groups.create", summary: "Create a group from one or more windows (the first becomes the active tab).", params: [
            ("windows", "array", "Window ids (pid:token) from windows.list.", true),
            ("name", "string", "Optional group name.", false),
        ], mutates: true),
        Method(name: "groups.addWindow", summary: "Add a window to a group as a new tab.", params: [
            ("group", "string", "Group id.", true), ("window", "string", "Window id (pid:token).", true),
        ], mutates: true),
        Method(name: "groups.rename", summary: "Rename a group (empty name clears it).", params: [
            ("group", "string", "Group id.", true), ("name", "string", "New name.", true),
        ], mutates: true),
        Method(name: "groups.setFrame", summary: "Move/resize a group's content area (top-left coordinates, points; the bar sits above it).", params: [
            ("group", "string", "Group id.", true), ("x", "number", "Left.", true), ("y", "number", "Top.", true),
            ("width", "number", "Width.", true), ("height", "number", "Height.", true),
        ], mutates: true),
        Method(name: "groups.moveToDisplay", summary: "Move a group to another display, keeping its relative position and size where possible.", params: [
            ("group", "string", "Group id.", true), ("display", "number", "Display index from displays.list.", true),
        ], mutates: true),
        Method(name: "groups.fillScreen", summary: "Fill the group's screen (on) or restore its earlier size (off).", params: [
            ("group", "string", "Group id.", true), ("on", "boolean", "true = fill, false = restore.", true),
        ], mutates: true),
        Method(name: "groups.split", summary: "Show two tabs of a group side by side: `tab` on the right (focused), `with` (default: the active or previous tab) on the left. Selecting a third tab ends it.", params: [
            ("tab", "string", "Tab id for the right pane.", true), ("with", "string", "Tab id for the left pane.", false),
            ("ratio", "number", "Left pane width as a fraction, 0.15–0.85 (default 0.5).", false),
        ], mutates: true),
        Method(name: "groups.unsplit", summary: "End side by side: both windows take the whole group frame again.", params: [
            ("group", "string", "Group id.", true),
        ], mutates: true),
        Method(name: "groups.ungroup", summary: "Dissolve a group; every window gets its original frame back.", params: [
            ("group", "string", "Group id.", true),
        ], mutates: true),
        Method(name: "tabs.select", summary: "Show a tab: its window comes to the front in the group.", params: [
            ("tab", "string", "Tab id.", true),
        ], mutates: true),
        Method(name: "tabs.remove", summary: "Remove a tab from its group. Never closes the window.", params: [
            ("tab", "string", "Tab id.", true),
        ], mutates: true),
        Method(name: "windows.pip", summary: "Show a window live in a small floating picture-in-picture panel (shown inside the window's group while that group is in use), or close it. Use it to keep a build, test run or log in view for the user. Needs Screen Recording permission for TandemTabs.", params: [
            ("window", "string", "Window id (pid:token) from windows.list.", true), ("on", "boolean", "true = open, false = close.", true),
        ], mutates: true),
        Method(name: "windows.focus", summary: "Bring a window to the front (selects its tab if it is grouped).", params: [
            ("window", "string", "Window id (pid:token).", true),
        ], mutates: true),
        Method(name: "diagnostics.tail", summary: "The most recent diagnostics entries (needs Record Diagnostics on).", params: [
            ("count", "number", "How many (default 100, max 2000).", false),
        ], mutates: false),
        Method(name: "diagnostics.set", summary: "Turn diagnostics recording on or off.", params: [
            ("on", "boolean", "true = record.", true),
        ], mutates: true),
        Method(name: "help", summary: "This list of methods.", params: [], mutates: false),
    ]
}
