import Darwin

public enum WindowChangeKind: Sendable, Equatable {
    case moved, resized, titleChanged, minimized, deminimized, fullscreenChanged
}

/// Events emitted by a `WindowManaging` engine. A single consumer (the
/// GroupCoordinator on the main actor) applies them to group state.
public enum WindowEvent: Sendable, Equatable {
    case appeared(WindowDescriptor)
    case disappeared(WindowIdentifier)
    case changed(WindowDescriptor, WindowChangeKind)
    case focused(WindowIdentifier?)
    case appLaunched(pid_t, bundleIdentifier: String?)
    case appTerminated(pid_t)
    case appUnresponsive(pid_t)
    case permissionChanged(granted: Bool)
}
