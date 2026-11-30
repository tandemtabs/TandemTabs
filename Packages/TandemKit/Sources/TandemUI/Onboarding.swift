import AppKit
import ApplicationServices
import Observation
import SwiftUI

/// Tracks whether TandemTabs is trusted for Accessibility, polling while someone is watching.
@MainActor
@Observable
public final class AccessibilityPermissionMonitor {
    public private(set) var isTrusted: Bool
    public private(set) var isPolling = false

    @ObservationIgnored private let check: @MainActor () -> Bool
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Called on the main actor whenever `isTrusted` changes.
    @ObservationIgnored public var onChange: @MainActor (Bool) -> Void = { _ in }

    public init(interval: Duration = .seconds(1), check: @escaping @MainActor () -> Bool = { AXIsProcessTrusted() }) {
        self.check = check
        self.interval = interval
        isTrusted = check()
    }

    public func refresh() {
        let trusted = check()
        guard trusted != isTrusted else { return }
        isTrusted = trusted
        onChange(trusted)
    }

    public func startPolling() {
        guard pollTask == nil else { return }
        isPolling = true
        refresh()
        let interval = interval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        isPolling = false
    }
}

/// The onboarding window explaining why TandemTabs needs Accessibility access.
/// It polls the permission while visible and stops when closed.
@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    public static let accessibilitySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    public let monitor: AccessibilityPermissionMonitor
    private var window: NSWindow?

    public init(monitor: AccessibilityPermissionMonitor = AccessibilityPermissionMonitor()) {
        self.monitor = monitor
    }

    public var isVisible: Bool { window?.isVisible ?? false }

    public func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        monitor.startPolling()
        NSApp.activate()
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        monitor.stopPolling()
    }

    private func makeWindow() -> NSWindow {
        let view = OnboardingView(
            monitor: monitor,
            openSettings: {
                // Registers the app in the list so the user only has to flip the switch.
                AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                NSWorkspace.shared.open(Self.accessibilitySettingsURL)
            },
            done: { [weak self] in self?.close() }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to TandemTabs"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.delegate = self
        return window
    }
}

struct OnboardingView: View {
    let monitor: AccessibilityPermissionMonitor
    let openSettings: () -> Void
    let done: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to TandemTabs").font(.title2.weight(.semibold))
                    Text("Group windows from different apps behind one tab bar.")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 10) {
                Text("TandemTabs needs Accessibility access").font(.headline)
                bullet("arrow.up.and.down.and.arrow.left.and.right", "To move and resize the windows in a group so they share one frame.")
                bullet("macwindow.on.rectangle", "To bring the selected tab's window to the front.")
                bullet("lock", "It never reads window contents or keystrokes, and nothing leaves your Mac.")
            }

            statusRow
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: monitor.isTrusted)

            Spacer(minLength: 0)

            HStack {
                if !monitor.isTrusted {
                    Text("In System Settings, turn on TandemTabs under Privacy & Security › Accessibility.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if monitor.isTrusted {
                    Button("Done", action: done)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Open System Settings", action: openSettings)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityHint("Opens Privacy and Security, Accessibility")
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
        .padding(.bottom, 22)
        .frame(width: 480, height: 400)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func bullet(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if monitor.isTrusted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Accessibility access granted. You're all set.")
            } else {
                ProgressView().controlSize(.small)
                Text("Waiting for permission…")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(monitor.isTrusted ? "Accessibility access granted" : "Waiting for Accessibility permission")
        .accessibilityAddTraits(.updatesFrequently)
    }
}
