import Foundation
import TandemCore

/// Failures of the pure group operations on `Workspace`.
///
/// Every operation validates its input before mutating, so a thrown error
/// always leaves the workspace unchanged.
public enum GroupStoreError: Error, Sendable, Equatable {
    /// No group with this ID exists in the workspace.
    case groupNotFound(WindowGroup.ID)
    /// No tab with this ID exists in any group of the workspace.
    case tabNotFound(GroupTab.ID)
    /// A tab with this ID is already in a group. A tab can only be in one group.
    case duplicateTab(GroupTab.ID)
    /// The insertion or destination index is outside the valid range.
    case indexOutOfRange(Int, validRange: ClosedRange<Int>)
    /// The source and destination groups are the same (use the in-group move instead).
    case sameGroup(WindowGroup.ID)
    /// The group has no tabs (only possible if the invariants were broken outside these operations).
    case emptyGroup(WindowGroup.ID)
}
