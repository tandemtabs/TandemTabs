import Foundation
import TandemControl

/// tandemctl: drive TandemTabs from the command line (ADR-0015).
///
///     tandemctl help
///     tandemctl windows.list
///     tandemctl groups.create windows=812:3,977:1 name=Work
///     tandemctl groups.fillScreen group=1A2B on=true
///
/// Arguments are key=value. Numbers and true/false are typed; `windows=` takes a comma list.
/// Prints the JSON result; exits 1 with the error on stderr.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func value(_ text: String, key: String) -> JSONValue {
    if key == "windows" { return .array(text.split(separator: ",").map { .string(String($0)) }) }
    if text == "true" { return .bool(true) }
    if text == "false" { return .bool(false) }
    if let number = Double(text), !text.contains(":") { return .number(number) }
    return .string(text)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let method = arguments.first, method != "-h", method != "--help" else {
    print("""
    usage: tandemctl <method> [key=value ...]

    Methods:
    \(ControlProtocol.methods.map { m in
        let params = m.params.map { $0.required ? "\($0.name)=…" : "[\($0.name)=…]" }.joined(separator: " ")
        return "  \(m.name) \(params)\n      \(m.summary)"
    }.joined(separator: "\n"))

    Turn automation on in TandemTabs → Settings → Automation.
    """)
    exit(0)
}

var params: [String: JSONValue] = [:]
for argument in arguments.dropFirst() {
    guard let equals = argument.firstIndex(of: "=") else { fail("arguments are key=value, got \(argument)") }
    let key = String(argument[..<equals])
    params[key] = value(String(argument[argument.index(after: equals)...]), key: key)
}

do {
    let client = try ControlClient()
    let response = try client.call(method, .object(params))
    if let error = response.error { fail("error (\(error.code)): \(error.message)") }
    print((response.result ?? .null).jsonString(pretty: true))
} catch {
    fail("\(error)")
}
