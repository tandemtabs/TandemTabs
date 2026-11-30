import ApplicationServices
import Foundation
import PrivateBridge
import TandemCore
import Testing
@testable import WindowEngine

@Suite struct CapabilityDerivationTests {
    @Test func allCapabilities() {
        let caps = AXWindowInspector.capabilities(
            positionSettable: true, sizeSettable: true, minimizedSettable: true,
            actions: ["AXRaise", "AXShowMenu"], hasCloseButton: true)
        #expect(caps == .all)
    }

    @Test func fixedSizeWindowWithoutRaise() {
        let caps = AXWindowInspector.capabilities(
            positionSettable: true, sizeSettable: false, minimizedSettable: false,
            actions: [], hasCloseButton: false)
        #expect(caps == [.move])
    }
}

@Suite struct SnapshotDescriptorTests {
    @Test func descriptorCarriesWindowIndex() {
        let app = AppInfo(pid: 42, name: "Fixture", bundleIdentifier: "test.fixture")
        let snapshot = AXWindowSnapshot(
            element: .application(pid: 42), app: app, index: 3, title: "Doc",
            frame: CGRect(x: 1, y: 2, width: 300, height: 200), role: "AXWindow", subrole: "AXStandardWindow",
            isMinimized: false, isFullscreen: false, isMain: true, isFocused: false,
            capabilities: [.move, .raise], cgWindowID: 99, errors: [])
        let d = snapshot.descriptor(token: 7)
        #expect(d.windowIndex == 3)
        #expect(d.id == WindowIdentifier(pid: 42, token: 7))
        #expect(d.id.cgWindowID == 99)
        #expect(d.title == "Doc")
        #expect(d.capabilities == [.move, .raise])
        #expect(d.isStandardWindow)
    }
}

@Suite struct AXFailureTests {
    let window = WindowIdentifier(pid: 5, token: 1)

    @Test func mapsToEngineErrors() {
        #expect(AXFailure(.apiDisabled, operation: "x").engineError(pid: 5, window: window) == .permissionDenied)
        #expect(AXFailure(.cannotComplete, operation: "x").engineError(pid: 5, window: window) == .timeout(5))
        #expect(AXFailure(.invalidUIElement, operation: "x").engineError(pid: 5, window: window) == .windowGone(window))
        #expect(AXFailure(.attributeUnsupported, operation: "set AXSize").engineError(pid: 5, window: window)
            == .unsupported(window, operation: "set AXSize"))
        #expect(AXFailure(.failure, operation: "x").engineError(pid: 5, window: window)
            == .axFailure(code: AXError.failure.rawValue, operation: "x"))
        // Without a window, element-level errors stay raw.
        #expect(AXFailure(.invalidUIElement, operation: "x").engineError(pid: 5, window: nil)
            == .axFailure(code: AXError.invalidUIElement.rawValue, operation: "x"))
    }

    @Test func describesCode() {
        #expect(AXFailure(.cannotComplete, operation: "get AXWindows").description
            == "get AXWindows failed: cannotComplete (-25204)")
    }
}

@Suite struct AXElementTests {
    @Test func equalityUsesCFEqual() {
        let a = AXElement.application(pid: 1)
        let b = AXElement.application(pid: 1)
        let c = AXElement.application(pid: 2)
        #expect(a == b)
        #expect(a != c)
        #expect(Set([a, b, c]).count == 2)
    }

    @Test func pidOfApplicationElement() throws {
        #expect(try AXElement.application(pid: 4242).pid() == 4242)
    }
}

/// Touches `UserDefaults.standard`, so it must not run in parallel with itself.
@Suite(.serialized) struct PrivateBridgeTests {
    @Test func symbolResolvesOnSupportedMacOS() {
        #expect(PrivateBridge.isSymbolLoaded, "_AXUIElementGetWindow not found; update ADR-0002")
    }

    @Test func killSwitchDisablesBridge() {
        let key = PrivateBridge.killSwitchDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }

        UserDefaults.standard.set(true, forKey: key)
        #expect(PrivateBridge.isDisabledByUser)
        #expect(!PrivateBridge.isAvailable)
        #expect(PrivateBridge.windowID(for: AXUIElementCreateApplication(getpid())) == nil)

        UserDefaults.standard.set(false, forKey: key)
        #expect(!PrivateBridge.isDisabledByUser)
        #expect(PrivateBridge.isAvailable == PrivateBridge.isSymbolLoaded)
    }

    @Test func applicationElementHasNoWindowID() {
        // An app element is not a window, so the call must fail rather than invent an ID.
        #expect(PrivateBridge.windowID(for: AXUIElementCreateApplication(getpid())) == nil)
    }
}
