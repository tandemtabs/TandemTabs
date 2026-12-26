import CoreGraphics
import TandemCore
import WindowEngine

/// The ONE place the app chooses its window engine: the real Accessibility engine (M2).
/// It starts lazily on the first `discoverWindows()`.
func makeWindowEngine() -> any WindowManaging {
    AXWindowEngine()
}

/// Stand-in kept for tests and builds without the engine: it lists no windows, emits no events and refuses every
/// operation with `.unsupported`, so the coordinator surfaces a notice instead of pretending.
struct UnavailableWindowEngine: WindowManaging {
    let events = AsyncStream<WindowEvent> { _ in }

    func discoverWindows() async throws(WindowEngineError) -> [WindowDescriptor] { [] }

    func descriptor(for id: WindowIdentifier) async throws(WindowEngineError) -> WindowDescriptor? { nil }

    @discardableResult
    func setFrame(_ frame: CGRect, for id: WindowIdentifier) async throws(WindowEngineError) -> CGRect {
        throw .unsupported(id, operation: "setFrame")
    }

    func focus(_ id: WindowIdentifier) async throws(WindowEngineError) {
        throw .unsupported(id, operation: "focus")
    }

    func setVisibility(
        _ visibility: WindowVisibility,
        for id: WindowIdentifier,
        strategy: VisibilityStrategyKind
    ) async throws(WindowEngineError) {
        throw .unsupported(id, operation: "setVisibility")
    }

    func close(_ id: WindowIdentifier) async throws(WindowEngineError) {
        throw .unsupported(id, operation: "close")
    }

    func setFullscreen(_ fullscreen: Bool, for id: WindowIdentifier) async throws(WindowEngineError) {
        throw .unsupported(id, operation: "setFullscreen")
    }
}
