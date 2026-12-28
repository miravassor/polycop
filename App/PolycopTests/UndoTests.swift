// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Polycop

/// A library holding one transcript of two paragraphs, after a line of credits
/// the app hides.
@MainActor
private func withTranscript(_ body: (AppModel, Entry.ID) throws -> Void) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let history = folder.appending(path: "History")
    var entry = Entry(
        recording: HostedPage.clipFR, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish(
        [
            Segment(start: 0, end: 30, text: " Sous-titrage Société Radio-Canada"),
            Segment(start: 31, end: 33, text: " Le concept de moi."),
            Segment(start: 61, end: 63, text: " Le concept de soi."),
        ], partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(
        history: history, glossaries: folder.appending(path: "Glossaries"),
        playbackCopies: folder.appending(path: "Copies"))
    let result = Result { try body(model, entry.id) }
    await model.shutDown()
    try? FileManager.default.removeItem(at: folder)
    try result.get()
}

/// Replace All, a sentence, then undo until the Replace All is gone: the
/// sentence is still there to make again.
@MainActor
@Test func whatWasTypedAfterAReplaceAllCanBeMadeAgain() async throws {
    try await withTranscript { model, id in
        let texts = { model.entry(id)?.paragraphs.map(\.text) ?? [] }
        let before = texts()
        model.replace(
            id,
            matches: TranscriptSearch.matches(
                in: model.entry(id)?.paragraphs ?? [], query: "concept"), with: "principe")
        let replaced = texts()
        model.edit(id, paragraphAt: 0, text: replaced[0] + " Une phrase.")
        let typed = texts()
        try #require(before != replaced && replaced != typed)

        model.undo(id)
        #expect(texts() == replaced)
        model.undo(id)
        #expect(texts() == before)
        #expect(!model.canUndo(id))

        model.redo(id)
        #expect(texts() == replaced)
        #expect(model.canUndo(id))
        model.redo(id)
        #expect(texts() == typed)
        // Nothing further, and the way back again.
        model.redo(id)
        #expect(texts() == typed)
        model.undo(id)
        #expect(texts() == replaced)

        // A new correction is made on this text, not on the one taken back.
        model.edit(id, paragraphAt: 1, text: "Autre chose.")
        let other = texts()
        model.redo(id)
        #expect(texts() == other)
    }
}

/// With every correction taken back, the paragraphs can be laid out again. What
/// was taken back is then forgotten: made again, it would put old paragraphs
/// over the new ones.
@MainActor
@Test func paragraphsLaidOutAgainForgetWhatWasTakenBack() async throws {
    try await withTranscript { model, id in
        model.edit(id, paragraphAt: 0, text: "Le concept de rien.")
        model.undo(id)
        model.putBackCredits(id)
        let laidOut = model.entry(id)?.paragraphs
        try #require(model.entry(id)?.showsCredits == true)

        model.redo(id)
        #expect(model.entry(id)?.paragraphs == laidOut)
    }
}

/// Typing not handed over yet is the last correction: undo takes it back first,
/// and redo has nothing left to make again.
@MainActor
@Test func typingIsHandedOverBeforeAStep() async throws {
    try await withTranscript { model, id in
        let before = try #require(model.entry(id)?.paragraphs[0].text)
        model.edit(id, paragraphAt: 0, text: before + " Oui.")
        model.undo(id)
        holdTyping(before + " Non.", inParagraph: 0, of: id, in: model)
        model.redo(id)
        #expect(model.entry(id)?.paragraphs[0].text == before + " Non.")
    }
}

@Test func onlyTheLastCorrectionsAreKept() {
    let texts = (0...CorrectionHistory.limit + 5).map {
        Entry.Revision(
            paragraphs: [Transcript.Paragraph(start: 0, text: "\($0)")], courseCorrections: nil)
    }
    var history = CorrectionHistory()
    for text in texts.dropLast() { history.remember(text, before: .typing) }
    var present = texts[texts.count - 1]
    var count = 0
    while let earlier = history.undo(from: present) {
        present = earlier
        count += 1
    }
    #expect(count == CorrectionHistory.limit)
    #expect(present == texts[5])
}

/// Where the cursor goes after an undo: the end of what changed, counted as a
/// text view counts.
@Test(arguments: [
    ("Le concept.", "Le grand concept.", 9),
    ("Le grand concept.", "Le concept.", 3),
    ("Le moi, le moi.", "Le soi, le soi.", 12),
    ("aa", "aaa", 3), ("aaa", "aa", 2), ("", "Oui", 3), ("Oui", "", 0),
    ("🙂 fin", "🙃 fin", 2), ("e\u{301}t", "a\u{300}t", 2),
])
func aChangeEndsWhereItsLastCharacterDoes(before: String, after: String, end: Int) {
    #expect(Edits.endOfChange(from: before, to: after) == end)
}

/// A step waits as typing does before it is written, so that Command-Z held
/// does not write the whole transcript at each.
@MainActor
@Test func aStepIsWrittenAfterAPause() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = folder.appending(path: "History")
    var entry = Entry(
        recording: HostedPage.clipFR, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish([Segment(start: 0, end: 2, text: " Bonjour.")], partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(
        history: history, glossaries: folder.appending(path: "Glossaries"),
        playbackCopies: folder.appending(path: "Copies"))
    let written = { HistoryStore.all(in: history).entries.first?.paragraphs.first?.text }
    model.edit(entry.id, paragraphAt: 0, text: "Bonsoir.")
    model.savePending()
    await model.finishWrites()

    model.undo(entry.id)
    await model.finishWrites()
    #expect(written() == "Bonsoir.")
    for _ in 0..<200 where written() != "Bonjour." {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(written() == "Bonjour.")
    await model.shutDown()
}
