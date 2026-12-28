// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private let clip = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "Fixtures/formats/clip.wav")

/// Leaves `text` held in an editor of the paragraph, as typing does, its pause
/// put off, so that nothing but a hand over gives it to the model.
@MainActor
func holdTyping(_ text: String, inParagraph index: Int, of id: Entry.ID, in model: AppModel) {
    let editor = ParagraphEditor(
        text: "", original: "", size: 13, isEditable: true,
        edit: { model.edit(id, paragraphAt: index, text: $0) })
    let coordinator = editor.makeCoordinator()
    let view = WordTextView()
    view.string = text
    coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
    coordinator.commitAfterPause?.cancel()
}

/// The actions of `AppModel` that read or rewrite the text.
private nonisolated enum Action: Sendable {
    case replace, undo, revert, putBackCredits, resume, repair
    case duplicate, remove, export, retrySaving

    static let rewriting: [Action] = [.replace, .undo, .revert, .putBackCredits, .resume, .repair]
    static let takingTheTextAway: [Action] = [.duplicate, .remove, .export, .retrySaving]
}

/// A library holding one transcript that the action has something to do with.
@MainActor
private struct Library {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let history: URL
    let id: Entry.ID
    let model: AppModel

    init(for action: Action) throws {
        var entry = Entry(
            recording: clip,
            modelFile: action == .repair ? ModelCatalog.turbo.id : ModelCatalog.recommended.id,
            glossary: nil, skipsSilence: false, subtitles: false)
        let hello = Segment(start: 31, end: 33, text: "Bonjour à tous.")
        let result =
            switch action {
            case .putBackCredits:
                [Segment(start: 0, end: 30, text: "Sous-titrage Société Radio-Canada"), hello]
            case .repair:
                (0..<12).map {
                    Segment(start: Double($0) * 30, end: Double($0 + 1) * 30, text: "Merci.")
                }
            default: [hello]
            }
        entry.publish(result, partial: action == .resume)
        entry.state = action == .resume ? .stopped : .finished
        history = folder.appending(path: "History")
        try HistoryStore.write(entry, in: history)
        id = entry.id
        model = AppModel(
            history: history, glossaries: folder.appending(path: "Glossaries"),
            playbackCopies: folder.appending(path: "Copies"),
            engines: Opener(ScriptedEngine()).engines)
        // A correction already made, for undo to leave in place.
        if action == .undo { model.edit(id, paragraphAt: 0, text: "Bonjour à tous. Oui.") }
    }

    var text: String? { model.entry(id)?.paragraphs.first?.text }

    func close() async {
        await model.shutDown()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// VoiceOver and Voice Control press a button with no mouse, key or menu, so
/// only the action itself can hand typing over before it looks at the text.
@MainActor
@Test(arguments: Action.rewriting)
private func anActionWithNoEventRewritesTheTextAsTyped(_ action: Action) async throws {
    let library = try Library(for: action)
    let (model, id) = (library.model, library.id)
    let before = try #require(library.text)
    let matches = TranscriptSearch.matches(
        in: model.entry(id)?.paragraphs ?? [], query: "Bonjour")

    holdTyping(before + " Merci.", inParagraph: 0, of: id, in: model)
    switch action {
    case .replace: model.replace(id, matches: matches, with: "Salut")
    case .undo: model.undo(id)
    case .revert: model.revert(id)
    case .putBackCredits: model.putBackCredits(id)
    case .resume: model.resumeStopped(id)
    default: model.repairRepeats(id)
    }
    // As the next click would, which must find nothing left to put back.
    TypingBuffer.flush()

    let expected =
        switch action {
        case .replace: "Salut à tous. Merci."
        case .undo, .revert: before
        default: before + " Merci."
        }
    #expect(library.text == expected)
    // The paragraphs are not rebuilt over what was typed.
    #expect(model.entry(id)?.showsCredits == false)
    #expect(model.entry(id)?.state == (action == .resume ? .stopped : .finished))
    #expect(model.repairing == nil)
    await library.close()
}

@MainActor
@Test(arguments: Action.takingTheTextAway)
private func anActionWithNoEventTakesTheTextAsTyped(_ action: Action) async throws {
    let library = try Library(for: action)
    let (model, id) = (library.model, library.id)
    let typed = try #require(library.text) + " Merci."

    holdTyping(typed, inParagraph: 0, of: id, in: model)
    let taken: String?
    switch action {
    case .duplicate:
        let copy = try #require(model.duplicate(id))
        taken = model.entry(copy)?.paragraphs.first?.text
    case .remove:
        model.removeEntry(id)
        taken = model.recentlyDeleted.first?.paragraphs.first?.text
    case .export:
        let file = library.folder.appending(path: "cours.txt")
        model.export(id, to: file)
        taken = try String(contentsOf: file, encoding: .utf8)
    default:
        await model.retrySavingHistory()
        taken = HistoryStore.all(in: library.history).entries.first?.paragraphs.first?.text
    }
    #expect(taken?.contains(typed) == true)
    await library.close()
}

/// Hand overs that keep coming within the second the write waits for still
/// reach the disk.
@MainActor
@Test func textThatKeepsComingIsWrittenAllTheSame() async throws {
    let library = try Library(for: .replace)
    let (model, id) = (library.model, library.id)
    model.longestSaveWait = .milliseconds(200)
    let written = { HistoryStore.all(in: library.history).entries.first?.paragraphs.first?.text }
    let before = try #require(written())

    var keys = 0
    while keys < 200, written() == before {
        keys += 1
        model.edit(id, paragraphAt: 0, text: before + String(repeating: "a", count: keys))
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(written() != before)
    await library.close()
}
