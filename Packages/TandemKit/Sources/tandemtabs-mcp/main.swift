import Foundation
import TandemControl

/// tandemtabs-mcp: an MCP server (stdio, JSON-RPC 2.0, one message per line) that exposes the
/// TandemTabs control protocol as tools, so Claude and other agents can arrange and test windows
/// (ADR-0015). It forwards every call to the running app over the control socket; the app must
/// have automation turned on.
///
/// Claude Code:  claude mcp add tandemtabs -- /path/to/tandemtabs-mcp

let serverVersion = "0.1"
let supportedProtocols = ["2025-06-18", "2025-03-26", "2024-11-05"]

func toolName(_ method: String) -> String { method.replacingOccurrences(of: ".", with: "_") }

func tools() -> JSONValue {
    .array(ControlProtocol.methods.filter { $0.name != "help" }.map { method in
        var properties: [String: JSONValue] = [:]
        for param in method.params {
            var schema: [String: JSONValue] = ["type": .string(param.type), "description": .string(param.description)]
            if param.type == "array" { schema["items"] = ["type": "string"] }
            properties[param.name] = .object(schema)
        }
        return .object([
            "name": .string(toolName(method.name)),
            "title": .string(method.name),
            "description": .string(method.summary),
            "inputSchema": .object([
                "type": "object",
                "properties": .object(properties),
                "required": .array(method.params.filter(\.required).map { .string($0.name) }),
            ]),
            "annotations": .object([
                "readOnlyHint": .bool(!method.mutates),
                "destructiveHint": false, // windows are never closed; ungroup restores frames
                "openWorldHint": false,
            ]),
        ])
    })
}

let instructions = """
TandemTabs groups windows from different macOS apps into one tabbed container. Window ids look like \
"pid:token" (from windows_list); group and tab ids are UUIDs (a unique prefix of 4+ characters works). \
Typical flow: windows_list → groups_create {windows: [...]} → tabs_select / groups_fillScreen / \
groups_moveToDisplay. Frames are in points, top-left origin; a group's frame is its content area and \
the tab bar sits above it. Removing a tab or ungrouping never closes a window. When something looks \
wrong, diagnostics_set {on: true}, reproduce it, then diagnostics_tail.
"""

func send(_ message: JSONValue) {
    FileHandle.standardOutput.write(Data((message.jsonString() + "\n").utf8))
}

func reply(_ id: JSONValue, result: JSONValue) {
    send(["jsonrpc": "2.0", "id": id, "result": result])
}

func reply(_ id: JSONValue, code: Int, message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]])
}

func callTool(_ params: JSONValue) -> JSONValue {
    guard let name = params["name"]?.string,
          let method = ControlProtocol.methods.first(where: { toolName($0.name) == name }) else {
        return ["content": [["type": "text", "text": "Unknown tool."]], "isError": true]
    }
    do {
        let client = try ControlClient()
        let response = try client.call(method.name, params["arguments"] ?? .object([:]))
        if let error = response.error {
            return ["content": [["type": "text", "text": .string("\(error.code): \(error.message)")]], "isError": true]
        }
        let result = response.result ?? .null
        return ["content": [["type": "text", "text": .string(result.jsonString(pretty: true))]],
                "structuredContent": result.object != nil ? result : ["result": result], "isError": false]
    } catch {
        return ["content": [["type": "text", "text": .string("\(error)")]], "isError": true]
    }
}

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let message = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else { continue }
    let id = message["id"]
    let method = message["method"]?.string ?? ""
    guard let id, id != .null else { continue } // notifications (e.g. notifications/initialized)
    switch method {
    case "initialize":
        let requested = message["params"]?["protocolVersion"]?.string ?? supportedProtocols[0]
        reply(id, result: [
            "protocolVersion": .string(supportedProtocols.contains(requested) ? requested : supportedProtocols[0]),
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "tandemtabs", "title": "TandemTabs", "version": .string(serverVersion)],
            "instructions": .string(instructions),
        ])
    case "ping":
        reply(id, result: .object([:]))
    case "tools/list":
        reply(id, result: ["tools": tools()])
    case "tools/call":
        reply(id, result: callTool(message["params"] ?? .object([:])))
    default:
        reply(id, code: -32601, message: "Method not found: \(method)")
    }
}
