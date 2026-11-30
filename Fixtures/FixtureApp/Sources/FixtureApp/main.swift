import AppKit
import FixtureProtocol

// FixtureApp: a deterministic, scriptable AppKit app for TandemTabs integration tests.
// See ../../README.md for the command reference.

setvbuf(stdout, nil, _IOLBF, 0)

let options: FixtureOptions
switch FixtureOptions.parse(Array(CommandLine.arguments.dropFirst())) {
case .success(let parsed): options = parsed
case .failure(let error):
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(64)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    // Regular policy: Dock icon + normal AX windows (kAXStandardWindowSubrole).
    app.setActivationPolicy(.regular)
    let controller = FixtureController(options: options)
    app.delegate = controller
    // Keep the controller alive for the app's lifetime.
    objc_setAssociatedObject(app, "FixtureController", controller, .OBJC_ASSOCIATION_RETAIN)
    app.run()
}
