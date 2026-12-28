// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// MARK: Writing the library

extension AppModel {
    /// Every change is written at once, off the main actor, so nothing waits
    /// on a save to survive quitting. Typing is the exception: encoding a
    /// whole transcript at each key made typing stutter, so it is written
    /// after a pause, or at `longestSaveWait` without one, and quitting writes
    /// what is left. A write that fails is kept in memory instead, and the queue
    /// waits until it can be retried.
    func updateEntry(
        _ id: Entry.ID, whileTyping: Bool = false, _ update: (inout Entry) -> Void
    ) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let before = entries[index]
        var updated = before
        update(&updated)
        guard updated != before else { return }
        // Written again by the engine, or laid out around lines put back, the
        // text no longer has the paragraphs its corrections were made on.
        if corrections[id] != nil, updated.original != before.original {
            forgetCorrections(of: id)
        }
        library.update(at: index, to: updated, entries: { entries }, folders: { folders }) {
            entries[index] = updated
        }
        if whileTyping {
            saveAfterPause(id)
        } else {
            store(updated)
        }
    }

    private func saveAfterPause(_ id: Entry.ID) {
        if pendingSaves.isEmpty { saveBy = .now + longestSaveWait }
        pendingSaves.insert(id)
        pendingSave?.cancel()
        let deadline = min(ContinuousClock.now + .seconds(1), saveBy)
        pendingSave = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.savePending()
        }
    }

    /// Writes the entries typed into since their last write.
    func savePending() {
        pendingSave?.cancel()
        pendingSave = nil
        for entry in entries where pendingSaves.contains(entry.id) {
            store(entry)
        }
    }

    /// Asks for the entry to be written. Its outcome arrives later, in the
    /// order writes were asked; `finishWrites()` waits for all of them.
    func store(_ entry: Entry) {
        pendingSaves.remove(entry.id)
        var written = entry
        if savedProgress.isAhead(of: entry) {
            written.decoded = savedProgress.segments
            // A stop is said once its text is laid out: until then the next
            // launch must find a job cut short, and lay it out itself.
            if written.state == .stopped { written.state = .running }
        }
        historyWriter.write(written) { [weak self] result in
            self?.written(entry.id, result)
        }
    }

    /// A failed write keeps the entry in memory and holds the queue until a
    /// later write succeeds. A job may already run when the failure arrives:
    /// what it writes is kept and retried the same way.
    private func written(_ id: Entry.ID, _ result: Result<Void, any Error>) {
        // Removed since: nothing is left to save.
        guard entries.contains(where: { $0.id == id }) else {
            if unsavedHistory.contains(id) { unsavedHistory.remove(id) }
            return
        }
        switch result {
        case .success:
            let recovered = unsavedHistory.contains(id)
            if recovered { unsavedHistory.remove(id) }
            if !hasUnsavedHistory {
                storageFailure = nil
                if recovered { startNext() }
            }
        case .failure(let error):
            if !unsavedHistory.contains(id) { unsavedHistory.insert(id) }
            storageFailure = error.localizedDescription
        }
    }

    /// Returns once every write asked so far has finished and been accounted for.
    func finishWrites() async {
        await historyWriter.finish()
    }

    @discardableResult
    func retrySavingHistory() async -> Bool {
        TypingBuffer.flush()
        savePending()
        for glossary in Array(unsavedGlossaries.values) {
            try? saveGlossary(glossary)
        }
        for entry in entries where unsavedHistory.contains(entry.id) {
            store(entry)
        }
        await finishWrites()
        if !hasUnsavedHistory { startNext() }
        return !hasUnsavedHistory
    }
}
