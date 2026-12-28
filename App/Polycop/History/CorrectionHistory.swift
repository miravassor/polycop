// SPDX-License-Identifier: GPL-3.0-or-later

/// The corrections of one transcript that can be taken back, and those taken
/// back that can be made again. Not an `UndoManager`: with `allowsUndo` off a
/// text view has none, whatever its delegate returns, and one it is given by
/// overriding `undoManager` records each key too, which would keep typing
/// twice (tried on macOS 27).
nonisolated struct CorrectionHistory {
    /// What a correction did, as Edit > Undo names it.
    enum Kind: Sendable {
        case typing, replacement, revert
    }

    /// A correction, with the text to put back in place of the present one.
    private struct Step {
        let kind: Kind
        let revision: Entry.Revision
    }

    /// The most corrections kept. Each keeps a revision, whose unchanged
    /// paragraphs share their storage with the next one's.
    static let limit = 200

    private var done: [Step] = []
    private var undone: [Step] = []

    /// The correction to take back next, and the one to make again.
    var toUndo: Kind? { done.last?.kind }
    var toRedo: Kind? { undone.last?.kind }

    /// Keeps the text as it was before a correction. What was taken back until
    /// now can no longer be made again: it was made on another text.
    mutating func remember(_ revision: Entry.Revision, before kind: Kind) {
        done.append(Step(kind: kind, revision: revision))
        if done.count > Self.limit { done.removeFirst() }
        undone = []
    }

    /// Takes the last correction back from `present`, and returns the text
    /// before it; nil when none is left.
    mutating func undo(from present: Entry.Revision) -> Entry.Revision? {
        guard let step = done.popLast() else { return nil }
        undone.append(Step(kind: step.kind, revision: present))
        return step.revision
    }

    /// Makes the correction last taken back again on `present`, and returns
    /// the text after it; nil when there is none.
    mutating func redo(from present: Entry.Revision) -> Entry.Revision? {
        guard let step = undone.popLast() else { return nil }
        done.append(Step(kind: step.kind, revision: present))
        return step.revision
    }
}
