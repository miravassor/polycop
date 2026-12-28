// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// MARK: Undo and redo

extension AppModel {
    /// Keeps the text of `entry` as it is before a correction, for undo.
    func remember(_ entry: Entry, before kind: CorrectionHistory.Kind) {
        corrections[entry.id, default: CorrectionHistory()].remember(entry.revision, before: kind)
        noteUndoable(entry.id)
    }

    func canUndo(_ id: Entry.ID) -> Bool { undoable.contains(id) }

    /// The correction undo or redo would step over now: none while the text is
    /// being written.
    func nextCorrection(
        of id: Entry.ID, _ kind: KeyPath<CorrectionHistory, CorrectionHistory.Kind?>
    ) -> CorrectionHistory.Kind? {
        id == busyEntry || isShuttingDown ? nil : corrections[id]?[keyPath: kind]
    }

    /// Steps one correction back, as far as the text the engine wrote. A
    /// revert stepped back brings back the course corrections it cleared.
    func undo(_ id: Entry.ID) {
        step(id) { $0.undo(from: $1) }
    }

    /// Makes the correction last stepped back again.
    func redo(_ id: Entry.ID) {
        step(id) { $0.redo(from: $1) }
    }

    /// Typing is handed over first: it is the last correction, to take back
    /// before any other, and after it nothing is left to make again.
    private func step(
        _ id: Entry.ID,
        _ move: (inout CorrectionHistory, Entry.Revision) -> Entry.Revision?
    ) {
        TypingBuffer.flush()
        guard id != busyEntry, !isShuttingDown, let entry = entry(id),
            var history = corrections[id], let revision = move(&history, entry.revision)
        else { return }
        corrections[id] = history
        noteUndoable(id)
        // Written after a pause, as typing: the shortcut can be held.
        updateEntry(id, whileTyping: true) { $0.restore(revision) }
        guard pane == .entry(id) else { return }
        steppedOver = zip(entry.paragraphs, revision.paragraphs).enumerated().compactMap {
            index, texts in
            let (before, after) = (texts.0.text, texts.1.text)
            guard before != after else { return nil }
            return .init(paragraph: index, offset: Edits.endOfChange(from: before, to: after))
        }
    }

    func forgetCorrections(of id: Entry.ID) {
        corrections[id] = nil
        noteUndoable(id)
    }

    /// Tells the views reading `canUndo` when its answer changes, and only then.
    private func noteUndoable(_ id: Entry.ID) {
        let canUndo = corrections[id]?.toUndo != nil
        guard undoable.contains(id) != canUndo else { return }
        if canUndo { undoable.insert(id) } else { undoable.remove(id) }
    }
}
