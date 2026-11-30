import Foundation
import FixtureProtocol

// fixturectl [--instance ID] [--timeout SECONDS] <command…>
// Sends one command to a running FixtureApp over DistributedNotificationCenter and prints
// the reply. Exit codes: 0 ok, 1 error reply, 2 no reply before timeout, 64 usage.

var arguments = Array(CommandLine.arguments.dropFirst())
var instance = FixtureChannel.defaultInstance
var timeout = 5.0

while let first = arguments.first, first.hasPrefix("--") {
    arguments.removeFirst()
    switch first {
    case "--instance" where !arguments.isEmpty: instance = arguments.removeFirst()
    case "--timeout" where !arguments.isEmpty:
        guard let t = Double(arguments.removeFirst()) else { exit(64) }
        timeout = t
    default:
        FileHandle.standardError.write(Data("usage: fixturectl [--instance ID] [--timeout S] <command…>\n".utf8))
        exit(64)
    }
}

let line = arguments.joined(separator: " ")
if case .failure(let error) = FixtureCommand.parse(line) {
    FileHandle.standardError.write(Data("fixturectl: \(error)\n".utf8))
    exit(64)
}

final class ReplyBox: @unchecked Sendable {
    var reply: String?
}
let box = ReplyBox()
let seq = UUID().uuidString
let center = DistributedNotificationCenter.default()
let token = center.addObserver(forName: Notification.Name(FixtureChannel.reply), object: instance, queue: nil) { note in
    guard note.userInfo?["seq"] as? String == seq else { return }
    box.reply = note.userInfo?["reply"] as? String
}
center.postNotificationName(
    Notification.Name(FixtureChannel.command),
    object: instance,
    userInfo: ["command": line, "seq": seq],
    deliverImmediately: true
)

let deadline = Date().addingTimeInterval(timeout)
while box.reply == nil, Date() < deadline {
    RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.05)))
}
center.removeObserver(token)

guard let reply = box.reply else {
    FileHandle.standardError.write(Data("fixturectl: no reply from instance '\(instance)' within \(timeout)s\n".utf8))
    exit(2)
}
print(reply)
exit(reply.hasPrefix("ok") ? 0 : 1)
