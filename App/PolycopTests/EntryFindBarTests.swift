// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Polycop

/// Hosts `EntryFindBar` with its own focus binding so that
/// `NSHostingController` lays out and updates it as the transcript page does.
private struct HostedFindBar: View {
    let model: AppModel
    let entry: Entry
    let isRunning: Bool
    let find: TranscriptFind
    @FocusState private var isFocused: Bool

    var body: some View {
        EntryFindBar(
            model: model, entry: entry, isRunning: isRunning, find: find,
            isFocused: $isFocused, navigate: { find.step(forward: $0) })
    }
}

@MainActor
private func makeFind(
    query: String, paragraphs: [Transcript.Paragraph], isReplacing: Bool = false,
    replacement: String = ""
) -> TranscriptFind {
    let find = TranscriptFind()
    find.isShown = true
    find.query = query
    find.isReplacing = isReplacing
    find.replacement = replacement
    find.refresh(in: paragraphs, startingOver: true)
    return find
}

@MainActor
private func host(
    _ find: TranscriptFind, model: AppModel, entry: Entry, isRunning: Bool = false
) -> NSHostingController<HostedFindBar> {
    let controller = NSHostingController(
        rootView: HostedFindBar(model: model, entry: entry, isRunning: isRunning, find: find))
    // As wide as the text of the smallest window, where the bar has least room.
    let size = controller.sizeThatFits(
        in: CGSize(width: PlayerBar.narrowest, height: CGFloat.infinity))
    controller.view.frame = NSRect(origin: .zero, size: size)
    controller.view.layoutSubtreeIfNeeded()
    return controller
}

@MainActor
private func textFields(in view: NSView) -> [NSTextField] {
    (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
}

@MainActor
@Test func findBarRendersFindAndReplaceRowsInHostingController() async {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(
        history: folder.appending(path: "History"),
        glossaries: folder.appending(path: "Glossaries"),
        models: folder.appending(path: "Models"),
        playbackCopies: folder.appending(path: "Copies"),
        defaults: MemoryDefaults())
    let entry = Entry(
        recording: folder.appending(path: "lecture.m4a"),
        modelFile: ModelCatalog.recommended.id,
        glossary: Glossary(name: "Psychologie", text: ""),
        skipsSilence: false, subtitles: false)
    let paragraphs = [
        Transcript.Paragraph(start: 0, text: "Freud introduit la notion."),
        Transcript.Paragraph(start: 30_000, text: "On relit Freud au chapitre deux."),
    ]

    let findOnly = host(
        makeFind(query: "Freud", paragraphs: paragraphs),
        model: model, entry: entry)
    #expect(findOnly.view.frame.height > 0)
    #expect(textFields(in: findOnly.view).map(\.placeholderString) == ["Find in your text"])
    #expect(textFields(in: findOnly.view).map(\.stringValue) == ["Freud"])

    let withoutMatches = host(
        makeFind(query: "absent", paragraphs: paragraphs),
        model: model, entry: entry)
    #expect(withoutMatches.view.frame.height > 0)
    #expect(textFields(in: withoutMatches.view).map(\.stringValue) == ["absent"])

    let replacing = host(
        makeFind(
            query: "Freud", paragraphs: paragraphs, isReplacing: true, replacement: "Froid"),
        model: model, entry: entry)
    #expect(replacing.view.frame.height > findOnly.view.frame.height)
    #expect(
        textFields(in: replacing.view).map(\.placeholderString) == [
            "Find in your text", "Replace with",
        ])
    #expect(textFields(in: replacing.view).map(\.stringValue) == ["Freud", "Froid"])

    let replacingWithoutMatches = host(
        makeFind(query: "absent", paragraphs: paragraphs, isReplacing: true),
        model: model, entry: entry, isRunning: true)
    #expect(replacingWithoutMatches.view.frame.height > withoutMatches.view.frame.height)
    #expect(textFields(in: replacingWithoutMatches.view).count == 2)

    await model.shutDown()
}

/// When an edit removes the current match and leaves more than one result,
/// stepping backward moves before the waiting match instead of showing it.
@MainActor
@Test func backwardStepFromWaitingMatchMovesBeforeIt() {
    var paragraphs = [
        Transcript.Paragraph(start: 0, text: "mot un, mot deux"),
        Transcript.Paragraph(start: 30_000, text: "mot trois"),
    ]
    let find = makeFind(query: "mot", paragraphs: paragraphs)
    #expect(find.matches.count == 3)

    find.step(forward: true)
    #expect(find.index == 1)

    // Remove the middle match so index 1 now points at "mot trois", waiting.
    paragraphs[0].text = "mot un, deux"
    find.refresh(in: paragraphs, startingOver: false)
    #expect(find.matches.count == 2)
    #expect(find.index == 1)
    #expect(!find.showsCurrent)
    #expect(find.current == nil)

    find.step(forward: false)
    #expect(find.index == 0)
    #expect(find.showsCurrent)
    #expect(find.current == find.matches[0])
}

/// A button can be pressed before the model has the last keys, by a click soon
/// after them or by VoiceOver: what it replaces is found in the text as typed.
@MainActor
@Test(arguments: [false, true])
func replacingFindsTheTextAsTyped(everyResult: Bool) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var entry = Entry(
        recording: folder.appending(path: "lecture.m4a"),
        modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.paragraphs = [
        Transcript.Paragraph(start: 0, text: "Freud introduit la notion."),
        Transcript.Paragraph(start: 30_000, text: "On relit Freud au chapitre deux."),
    ]
    entry.state = .finished
    let history = folder.appending(path: "History")
    try HistoryStore.write(entry, in: history)
    let model = AppModel(history: history, glossaries: folder.appending(path: "Glossaries"))
    let find = makeFind(
        query: "Freud", paragraphs: entry.paragraphs, isReplacing: true, replacement: "Froid")
    let bar = EntryFindBar(
        model: model, entry: entry, isRunning: false, find: find,
        isFocused: FocusState<Bool>().projectedValue, navigate: { _ in })

    // Words typed before the result, which move it.
    holdTyping("Voilà. Freud introduit la notion.", inParagraph: 0, of: entry.id, in: model)
    if everyResult { bar.replaceAll() } else { bar.replaceCurrentMatch() }

    let second = everyResult ? "Froid" : "Freud"
    #expect(
        model.entry(entry.id)?.paragraphs.map(\.text) == [
            "Voilà. Froid introduit la notion.", "On relit \(second) au chapitre deux.",
        ])
    await model.shutDown()
}
