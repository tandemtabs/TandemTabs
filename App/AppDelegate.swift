import AppKit
import ApplicationServices
import TandemUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private lazy var onboarding = OnboardingWindowController()
    #if DEBUG
    private lazy var playground = UIPlaygroundController()
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "TandemTabs")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item

        if !AXIsProcessTrusted() {
            onboarding.show()
        }
        #if DEBUG
        // `-TTOpenPlayground YES` opens the UI Playground at launch (used for screenshots).
        if UserDefaults.standard.bool(forKey: "TTOpenPlayground") {
            playground.show()
        }
        switch UserDefaults.standard.string(forKey: "TTAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        if let path = UserDefaults.standard.string(forKey: "TTSnapshotPath") {
            playground.show()
            Task { @MainActor [playground] in
                try? await Task.sleep(for: .seconds(2))
                await playground.writeSnapshot(to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            }
        }
        #endif
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        menu.addItem(withTitle: "TandemTabs \(version)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if AXIsProcessTrusted() {
            menu.addItem(withTitle: "Accessibility: Granted", action: nil, keyEquivalent: "")
        } else {
            menu.addItem(withTitle: "Grant Accessibility Access…", action: #selector(showOnboarding), keyEquivalent: "")
        }
        #if DEBUG
        menu.addItem(.separator())
        menu.addItem(withTitle: "UI Playground (Debug)…", action: #selector(showPlayground), keyEquivalent: "")
        #endif
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit TandemTabs", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func showOnboarding() {
        onboarding.show()
    }

    #if DEBUG
    @objc private func showPlayground() {
        playground.show()
    }
    #endif
}
