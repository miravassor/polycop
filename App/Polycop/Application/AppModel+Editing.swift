// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// MARK: Editing and undo

extension AppModel {
    /// Connects the system's media commands that act on the open transcript.
    func wirePlayerCommands() {
        // Only the transcript shown plays, and a key may arrive once the player stopped.
        player.stepParagraph = { [weak self] offset in
            guard let self, player.isOpen, case .entry(let id) = pane else { return false }
            return stepParagraph(of: id, by: offset, from: nil) != nil
        }
        player.stopPlayback = { [weak self] in
            self?.stopPlayback()
        }
    }

    /// Plays the paragraph `offset` places from the playhead, or, with no
    /// recording open or prepared, from `active`, the one the reader works in,
    /// and returns it; nil when there is none to play that way. The player bar,
    /// the Playback menu and the media keys step through this one.
    func stepParagraph(of id: Entry.ID, by offset: Int, from active: Int?) -> Int? {
        guard let entry = entry(id) else { return nil }
        let starts = entry.paragraphs.map(\.seconds)
        guard
            let next = TranscriptNavigation.paragraph(
                steppingBy: offset, at: player.playhead, from: active,
                starts: starts)
        else { return nil }
        replay(id, from: starts[next])
        return next
    }

    /// Plays an entry's recording from a point of its transcript.
    func replay(_ id: Entry.ID, from time: TimeInterval, leadIn: TimeInterval = 0.5) {
        guard !isShuttingDown, let entry = entry(id) else { return }
        player.play(recording(of: entry), from: max(0, time - leadIn))
    }

    /// Opens a recording paused where the reader left it, so that a video's
    /// picture shows before anything plays, while its transcript is still the
    /// one shown with that recording. Leaving a page stops the player at once;
    /// the page's own work, which reads the picture first, learns of it later.
    func prepare(_ recording: URL, of id: Entry.ID, at time: TimeInterval) {
        guard !isShuttingDown, pane == .entry(id), entry(id)?.resolved().url == recording
        else { return }
        player.prepare(recording, at: time)
    }

    /// Stops the recording of the transcript shown and keeps where it stood as
    /// the place the transcript resumes from, as leaving it does: the playhead
    /// stays there, and Play starts there again.
    func stopPlayback() {
        guard player.isOpen || player.isPreparing else { return }
        rememberPlace(in: pane)
        player.stop()
    }

    /// Keeps where the reader was in the transcript of `pane`, read and heard,
    /// with the next save.
    func rememberPlace(in pane: Pane) {
        guard case .entry(let id) = pane else { return }
        let paragraph = readingParagraph
        let position = player.playhead
        readingParagraph = nil
        updateEntry(id, whileTyping: true) { entry in
            if let paragraph { entry.readingParagraph = paragraph }
            if let position { entry.playbackPosition = position }
        }
    }

    /// Points a transcript at its recording again, after the user found it
    /// themselves. Nothing is transcribed again, and the text is untouched.
    func locateRecording(_ id: Entry.ID, at file: URL) {
        guard !isShuttingDown, id != busyEntry, entry(id) != nil else { return }
        guard file.isFileURL,
            (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else {
            entryFailure = EntryFailure(
                id: id, message: String(localized: "Choose the recording itself, not a folder."))
            return
        }
        if entryFailure?.id == id { entryFailure = nil }
        if pane == .entry(id) { player.stop() }
        updateEntry(id) { $0.relink(to: file) }
    }

    func edit(_ id: Entry.ID, paragraphAt index: Int, text: String) {
        guard id != busyEntry, !isShuttingDown, let entry = entry(id),
            entry.paragraphs.indices.contains(index), entry.paragraphs[index].text != text
        else { return }
        rememberCorrection(entry)
        updateEntry(id, whileTyping: true) { $0.edit(paragraphAt: index, text: text) }
    }

    /// Replaces matches as one correction, so a single undo takes all of them back.
    /// The matches are places in the text as it is once typing is handed over.
    func replace(_ id: Entry.ID, matches: [TranscriptSearch.Match], with replacement: String) {
        TypingBuffer.flush()
        guard id != busyEntry, !isShuttingDown, let entry = entry(id) else { return }
        var replaced = entry
        guard replaced.replace(matches, with: replacement) else { return }
        rememberCorrection(entry)
        updateEntry(id) { $0 = replaced }
    }

    private func rememberCorrection(_ entry: Entry) {
        var steps = undoSteps[entry.id] ?? []
        steps.append(entry.revision)
        // Bound undo snapshots; unchanged strings share their storage.
        undoSteps[entry.id] = steps.suffix(200)
        if !undoable.contains(entry.id) { undoable.insert(entry.id) }
    }

    func toggleReview(_ id: Entry.ID, paragraphAt index: Int) {
        guard id != busyEntry, !isShuttingDown, let entry = entry(id),
            entry.paragraphs.indices.contains(index)
        else { return }
        updateEntry(id) { $0.toggleReview(paragraphAt: index) }
    }

    func canUndo(_ id: Entry.ID) -> Bool { undoable.contains(id) }

    /// Steps one correction back, as far as the text the engine wrote. A
    /// revert stepped back brings back the course corrections it cleared.
    func undo(_ id: Entry.ID) {
        TypingBuffer.flush()
        guard id != busyEntry, !isShuttingDown, var steps = undoSteps[id],
            let previous = steps.popLast()
        else { return }
        undoSteps[id] = steps.isEmpty ? nil : steps
        if steps.isEmpty, undoable.contains(id) { undoable.remove(id) }
        updateEntry(id) { $0.restore(previous) }
    }

    func clearUndo(_ id: Entry.ID) {
        undoSteps[id] = nil
        if undoable.contains(id) { undoable.remove(id) }
    }

    /// Throws every correction away and shows the transcript as it came out of
    /// the engine. The recording and the exports already written are untouched.
    func revert(_ id: Entry.ID) {
        TypingBuffer.flush()
        guard id != busyEntry, !isShuttingDown, let entry = entry(id), entry.isEdited else {
            return
        }
        rememberCorrection(entry)
        updateEntry(id) { entry in
            entry.paragraphs = entry.original
            entry.isEdited = false
            entry.isSaved = false
            // Rebuilt paragraphs would otherwise take the corrections back.
            entry.courseCorrections = []
        }
    }

    /// Names the transcript in the library. Only the title changes: the
    /// recording, the text, the corrections, the exports and the folder stay
    /// as they are. The recording's own file name clears the title, so the
    /// transcript follows it again. A Markdown or Word export heads its text
    /// with the name, so it then needs updating.
    func rename(_ id: Entry.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isShuttingDown, !name.isEmpty, let entry = entry(id), name != entry.name else {
            return
        }
        let headsWithName = [.markdown, .word].contains(entry.exportLayout)
        updateEntry(id) {
            $0.title = name == $0.recording.lastPathComponent ? nil : name
            if headsWithName { $0.isSaved = false }
        }
    }

    /// A second transcript of the same recording, to correct it another way
    /// without losing the first. Nothing is transcribed again.
    @discardableResult
    func duplicate(_ id: Entry.ID) -> Entry.ID? {
        TypingBuffer.flush()
        guard !isShuttingDown, id != busyEntry, let entry = entry(id),
            entry.state != .waiting, entry.state != .running
        else { return nil }
        let copy = entry.duplicated(among: Set(entries.map(\.name)))
        entries.insert(copy, at: 0)
        store(copy)
        return copy.id
    }

    /// Whether the paragraphs can be laid out again from what the engine
    /// wrote, as putting credits back and repairing repeats do. Refused while
    /// corrections can be stepped back, even after a revert: rebuilding the
    /// paragraphs would discard them. The course corrections, run over the
    /// whole text, are checked last.
    func canRebuildParagraphs(of entry: Entry) -> Bool {
        entry.id != busyEntry && !canUndo(entry.id) && entry.hasOnlyCourseCorrections
    }

    func setDismissed(_ warnings: [Entry.Warning], _ isDismissed: Bool, on id: Entry.ID) {
        guard !isShuttingDown, id != busyEntry else { return }
        updateEntry(id) { entry in
            for warning in warnings { entry.setDismissed(warning, isDismissed) }
        }
    }

    func putBackCredits(_ id: Entry.ID) {
        TypingBuffer.flush()
        guard !isShuttingDown, let entry = entry(id), canRebuildParagraphs(of: entry) else {
            return
        }
        var restored = false
        updateEntry(id) { restored = $0.putBackCredits() }
        // The paragraphs are rebuilt around the lines that came back, so the
        // corrections recorded against the old ones no longer fit. A refusal
        // changes nothing and keeps them.
        if restored { clearUndo(id) }
    }

    /// The export's format and whether it times its paragraphs, remembered
    /// for the transcripts added next.
    func setExport(_ format: Transcript.Format, times: Bool, for id: Entry.ID) {
        guard !isShuttingDown else { return }
        updateEntry(id) { $0.chooseExport(format, times: times) }
        defaults.set(format.rawValue, forKey: Self.exportFormatKey)
        defaults.set(times, forKey: Self.exportTimecodesKey)
    }

    /// A new transcript starts with the export chosen last. Filler words stay,
    /// where the language is not known, since some are words elsewhere.
    func adoptingLastExport(_ entry: Entry) -> Entry {
        var entry = entry
        if let name = defaults.string(forKey: Self.exportFormatKey),
            let format = Transcript.Format(rawValue: name)
        {
            entry.chooseExport(
                format, times: defaults.object(forKey: Self.exportTimecodesKey) as? Bool ?? true)
        }
        if defaults.bool(forKey: Self.removesHesitationsKey), entry.toldLanguage != nil {
            entry.removesHesitations = true
        }
        return entry
    }

    func setRemovesHesitations(_ on: Bool, for id: Entry.ID) {
        guard !isShuttingDown else { return }
        updateEntry(id) {
            $0.removesHesitations = on
            $0.isSaved = false
        }
        defaults.set(on, forKey: Self.removesHesitationsKey)
    }
}
