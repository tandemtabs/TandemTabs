import AppKit
import FixtureProtocol

@MainActor
final class FixtureController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let options: FixtureOptions
    private var windows: [(id: String, window: NSWindow)] = []
    private var nextIndex = 1

    init(options: FixtureOptions) {
        self.options = options
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleDistributedCommand(_:)),
            name: Notification.Name(FixtureChannel.command),
            object: options.instance,
            // Deliver even while the app is in the background (NSApplication suspends
            // distributed notifications for inactive apps by default).
            suspensionBehavior: .deliverImmediately
        )
        if options.windows > 0 {
            openWindows(count: options.windows, prefix: options.titlePrefix)
        }
        for line in options.startupCommands {
            execute(line, seq: nil)
        }
        if options.readStdin {
            startStdinReader()
        }
        NSApp.activate()
        writeStateFile()
        emit("ready pid=\(ProcessInfo.processInfo.processIdentifier) instance=\(options.instance)", seq: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        if let path = options.stateFile {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    // MARK: Command channels

    @objc private func handleDistributedCommand(_ notification: Notification) {
        guard let line = notification.userInfo?["command"] as? String else { return }
        let seq = notification.userInfo?["seq"] as? String
        execute(line, seq: seq)
    }

    private func startStdinReader() {
        let thread = Thread {
            while let line = readLine(strippingNewline: true) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.execute(line, seq: nil)
                    }
                }
            }
            // EOF on stdin is not a quit request: tests may close the pipe and keep using
            // distributed notifications.
        }
        thread.name = "FixtureApp.stdin"
        thread.start()
    }

    private func emit(_ reply: String, seq: String?) {
        print(reply)
        var info: [String: String] = ["reply": reply]
        if let seq { info["seq"] = seq }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(FixtureChannel.reply),
            object: options.instance,
            userInfo: info,
            deliverImmediately: true
        )
    }

    // MARK: Execution

    func execute(_ line: String, seq: String?) {
        let command: FixtureCommand
        switch FixtureCommand.parse(line) {
        case .success(let parsed): command = parsed
        case .failure(.empty): return
        case .failure(let error):
            emit("error \(error)", seq: seq)
            return
        }

        switch command {
        case .open(let count, let prefix):
            let ids = openWindows(count: count, prefix: prefix ?? options.titlePrefix)
            reply("ok \(ids.joined(separator: " "))", seq)
        case .openTitled(let title):
            let id = openWindow(title: title)
            reply("ok \(id)", seq)
        case .rename(let id, let title):
            withWindow(id, seq) { $0.title = title }
        case .minSize(let target, let size):
            withTargets(target, seq) { window in
                window.contentMinSize = NSSize(width: size.width, height: size.height)
                let content = window.contentRect(forFrameRect: window.frame).size
                if content.width < size.width || content.height < size.height {
                    window.setContentSize(NSSize(width: max(content.width, size.width),
                                                 height: max(content.height, size.height)))
                }
            }
        case .maxSize(let target, let size):
            withTargets(target, seq) { window in
                window.contentMaxSize = NSSize(width: size.width, height: size.height)
                let content = window.contentRect(forFrameRect: window.frame).size
                if content.width > size.width || content.height > size.height {
                    window.setContentSize(NSSize(width: min(content.width, size.width),
                                                 height: min(content.height, size.height)))
                }
            }
        case .resizable(let target, let on):
            withTargets(target, seq) { window in
                if on { window.styleMask.insert(.resizable) } else { window.styleMask.remove(.resizable) }
            }
        case .frame(let id, let frame):
            withWindow(id, seq) { window in
                window.setFrame(Self.appKitRect(fromTopLeft: frame), display: true)
            }
        case .focus(let id):
            withWindow(id, seq) { window in
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        case .minimize(let id):
            withWindow(id, seq) { $0.miniaturize(nil) }
        case .close(let id):
            withWindow(id, seq) { $0.close() }
        case .hang(let seconds):
            // Reply first so the caller knows the hang has started, then block the main
            // thread. AX requests to this app will time out until the hang ends.
            reply("ok hanging \(seconds)", seq)
            Thread.sleep(forTimeInterval: seconds)
            emit("event hang-ended", seq: nil)
        case .list:
            let data = (try? JSONEncoder().encode(currentState())) ?? Data("{}".utf8)
            reply("ok \(String(decoding: data, as: UTF8.self))", seq)
        case .ping:
            reply("ok pong", seq)
        case .quit:
            reply("ok bye", seq)
            NSApp.terminate(nil)
        }
    }

    private func reply(_ text: String, _ seq: String?) {
        writeStateFile()
        emit(text, seq: seq)
    }

    private func withWindow(_ id: String, _ seq: String?, _ body: (NSWindow) -> Void) {
        guard let window = windows.first(where: { $0.id == id })?.window else {
            emit("error no window \(id)", seq: seq)
            return
        }
        body(window)
        reply("ok \(id)", seq)
    }

    private func withTargets(_ target: FixtureTarget, _ seq: String?, _ body: (NSWindow) -> Void) {
        switch target {
        case .window(let id):
            withWindow(id, seq, body)
        case .all:
            windows.forEach { body($0.window) }
            reply("ok \(windows.map(\.id).joined(separator: " "))", seq)
        }
    }

    // MARK: Windows

    @discardableResult
    private func openWindows(count: Int, prefix: String) -> [String] {
        (0..<count).map { _ in
            let id = "w\(nextIndex)"
            return openWindow(title: "\(prefix) \(id)")
        }
    }

    @discardableResult
    private func openWindow(title: String) -> String {
        let id = "w\(nextIndex)"
        nextIndex += 1

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: options.size.width, height: options.size.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = title
        window.delegate = self
        window.tabbingMode = .disallowed  // keep one AX window per NSWindow
        if let min = options.minSize {
            window.contentMinSize = NSSize(width: min.width, height: min.height)
        }
        if let max = options.maxSize {
            window.contentMaxSize = NSSize(width: max.width, height: max.height)
        }

        let label = NSTextField(labelWithString: "FixtureApp · \(options.instance) · \(id)")
        label.font = .monospacedSystemFont(ofSize: 18, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        window.contentView = content

        // Deterministic cascade from the top-left of the main screen's visible area.
        let offset = Double((nextIndex - 2) % 10) * 30
        if let visible = NSScreen.main?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: visible.minX + 80 + offset, y: visible.maxY - 40 - offset))
        }
        window.makeKeyAndOrderFront(nil)
        windows.append((id, window))
        return id
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let id = windows.first(where: { $0.window === window })?.id {
            windows.removeAll { $0.window === window }
            emit("event closed \(id)", seq: nil)
        }
        writeStateFile()
    }

    func windowDidMove(_ notification: Notification) { writeStateFile() }
    func windowDidResize(_ notification: Notification) { writeStateFile() }
    func windowDidBecomeKey(_ notification: Notification) { writeStateFile() }
    // Without this the state file keeps `key: true` after the window loses key status,
    // which makes key-window checks (E4 keystroke proxy) pass trivially.
    func windowDidResignKey(_ notification: Notification) { writeStateFile() }
    func windowDidMiniaturize(_ notification: Notification) { writeStateFile() }
    func windowDidDeminiaturize(_ notification: Notification) { writeStateFile() }

    // MARK: State

    private func currentState() -> FixtureState {
        FixtureState(
            instance: options.instance,
            pid: ProcessInfo.processInfo.processIdentifier,
            windows: windows.map { id, window in
                let topLeft = Self.topLeftRect(fromAppKit: window.frame)
                let minSize = window.contentMinSize
                let maxSize = window.contentMaxSize
                let unbounded: CGFloat = 1_000_000  // AppKit default is FLT_MAX
                return FixtureWindowState(
                    id: id, title: window.title,
                    x: topLeft.origin.x, y: topLeft.origin.y,
                    width: topLeft.width, height: topLeft.height,
                    minWidth: minSize.width, minHeight: minSize.height,
                    maxWidth: maxSize.width >= unbounded ? nil : maxSize.width,
                    maxHeight: maxSize.height >= unbounded ? nil : maxSize.height,
                    resizable: window.styleMask.contains(.resizable),
                    minimized: window.isMiniaturized,
                    key: window.isKeyWindow
                )
            }
        )
    }

    private func writeStateFile() {
        guard let path = options.stateFile else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(currentState()) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    // MARK: Coordinates (AX uses top-left origin relative to the primary screen)

    private static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    static func appKitRect(fromTopLeft frame: FixtureFrame) -> NSRect {
        NSRect(x: frame.x, y: primaryScreenHeight - frame.y - frame.height,
               width: frame.width, height: frame.height)
    }

    static func topLeftRect(fromAppKit rect: NSRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Menu (so ⌘Q / ⌘W work for manual testing)

    private func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit FixtureApp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let fileItem = NSMenuItem()
        main.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        NSApp.mainMenu = main
    }
}
