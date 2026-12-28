// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

// Edit > Undo and Redo on the page hosted as the app shows it.

/// A transcript of `count` paragraphs, each different.
@MainActor
private func lesson(of count: Int = 8) -> Entry {
    var entry = Entry(
        recording: HostedPage.clipFR, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish(
        (0..<count).map {
            Segment(
                start: Double($0) * 3, end: Double($0) * 3 + 1.2,
                text: " Paragraphe \($0 + 1), le concept et ses causes.")
        }, partial: false)
    entry.state = .finished
    return entry
}

private let undo = #selector(WordTextView.undo(_:))
private let redo = #selector(WordTextView.redo(_:))

/// Presses Undo or Redo as its shortcut does: typing is handed over, then the
/// first view from the focus up that answers the command enables it and runs
/// it. Returns the title its item then has, nil when it is disabled.
@MainActor
private func press(_ action: Selector, on page: HostedPage) -> String? {
    page.handOver()
    var responder: NSResponder? = page.window.firstResponder
    while let next = responder, !next.responds(to: action) { responder = next.nextResponder }
    guard let responder else { return nil }
    let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
    let isEnabled =
        (responder as? NSMenuItemValidation)?.validateMenuItem(item)
        ?? (responder as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item) ?? true
    guard isEnabled else { return nil }
    _ = responder.perform(action, with: nil)
    return item.title
}

/// Waits, with a bound, for what the page does after a change.
@MainActor
private func waited(for condition: () -> Bool) async throws -> Bool {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

/// From the text, the last correction is taken back wherever it was made, and
/// made again.
@MainActor
@Test func undoInTheTextTakesBackTheLastCorrectionWhereverItWas() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let before = try #require(page.held)
        page.window.makeFirstResponder(try page.textView(of: 0))
        #expect(press(undo, on: page) == nil)

        try page.type(" fin", inParagraph: 2)
        page.handOver()
        let typed = try #require(page.held)
        page.model.replace(
            page.id,
            matches: TranscriptSearch.matches(
                in: page.entry?.paragraphs ?? [], query: "concept"),
            with: "principe")
        let replaced = try #require(page.held)
        #expect(try await waited { page.shown == replaced })
        page.window.makeFirstResponder(try page.textView(of: 5))

        #expect(press(redo, on: page) == nil)
        #expect(press(undo, on: page) == "Undo Replace")
        #expect(page.held == typed)
        #expect(press(undo, on: page) == "Undo Typing")
        #expect(page.held == before)
        #expect(press(undo, on: page) == nil)
        #expect(press(redo, on: page) == "Redo Typing")
        #expect(page.held == typed)
        #expect(press(redo, on: page) == "Redo Replace")
        #expect(page.held == replaced)
        #expect(try await waited { page.shown == replaced })
    }
}

/// Undo with text selected across paragraphs, which holds the focus instead of
/// a paragraph.
@MainActor
@Test func undoWorksWithTextSelectedAcrossParagraphs() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let before = try #require(page.held)
        page.model.edit(page.id, paragraphAt: 1, text: "Corrigé.")
        #expect(try await waited { page.shown == page.held })
        let view = try page.textView(of: 0)
        page.window.makeFirstResponder(view)
        try #require(view.pageSelection?.selectAll() == true)
        try #require(page.window.firstResponder is SelectionResponder)

        #expect(press(undo, on: page) == "Undo Typing")
        #expect(page.held == before)
    }
}

/// Text dragged from a paragraph into another is one correction: undo takes it
/// back from both.
@MainActor
@Test func aMoveBetweenParagraphsIsOneStep() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let before = try #require(page.held)
        let (from, to) = (try page.textView(of: 1), try page.textView(of: 4))
        page.window.makeFirstResponder(to)
        // As AppKit ends such a drag: put in here, then taken out there.
        to.insertText("Paragraphe ", replacementRange: NSRange(location: 0, length: 0))
        from.insertText("", replacementRange: NSRange(location: 0, length: 11))
        page.handOver()
        let moved = try await waited { page.held == page.shown }
        try #require(moved && page.held != before)

        page.model.undo(page.id)
        #expect(page.held == before)
        #expect(!page.model.canUndo(page.id))
        page.model.redo(page.id)
        #expect(page.held?[1] == "2, le concept et ses causes.")
        #expect(page.held?[4].hasPrefix("Paragraphe Paragraphe 5") == true)
    }
}

/// What was undone shows where it was: the cursor goes to the end of it, and a
/// page that has it in sight stays where it is.
@MainActor
@Test func theCursorGoesToWhatWasUndoneInSight() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let view = try page.textView(of: 1)
        page.window.makeFirstResponder(view)
        // "Paragraphe 2, le" becomes "Paragraphe 2 bis, le".
        view.insertText(" bis", replacementRange: NSRange(location: 12, length: 0))
        page.handOver()
        #expect(try await waited { page.shown == page.held })
        page.window.makeFirstResponder(try page.textView(of: 6))
        let clip = try #require(view.enclosingScrollView?.contentView)
        let top = clip.bounds.minY

        _ = press(undo, on: page)
        #expect(try await waited { page.window.firstResponder === view })
        #expect(view.selectedRange() == NSRange(location: 12, length: 0))
        page.window.makeFirstResponder(try page.textView(of: 6))
        _ = press(redo, on: page)
        #expect(try await waited { page.window.firstResponder === view })
        #expect(view.selectedRange() == NSRange(location: 16, length: 0))
        #expect(page.shown == page.held)
        #expect(clip.bounds.minY == top)
    }
}

/// An undo while an accent waits for its letter ends the accent, and the cursor
/// goes to what was undone, where the letter typed next lands.
@MainActor
@Test func anUndoEndsAnAccentWaitingForItsLetter() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let before = try #require(page.held?[0])
        page.model.edit(page.id, paragraphAt: 0, text: before + " Fin.")
        #expect(try await waited { page.shown == page.held })
        let view = try page.textView(of: 0)
        page.window.makeFirstResponder(view)
        view.setMarkedText(
            "^", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 2, length: 0))

        #expect(press(undo, on: page) == "Undo Typing")
        #expect(try await waited { page.shown == page.held })
        #expect(!view.hasMarkedText())
        view.insertText("e", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == before + "e")
    }
}

/// Beside the text, the original's column has the same undo.
@MainActor
@Test func undoWorksFromTheOriginalBesideTheText() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let before = try #require(page.held)
        page.model.edit(page.id, paragraphAt: 1, text: "Corrigé.")
        page.model.reading.isComparing = true
        #expect(try await waited { page.textViews.contains { !$0.isEditable } })
        let original = try #require(page.textViews.first { !$0.isEditable })
        page.window.makeFirstResponder(original)

        #expect(press(undo, on: page) == "Undo Typing")
        #expect(page.held == before)
    }
}

/// An accent waiting in one paragraph while an undo changes another is no
/// typing: it goes, and what was undone can be made again.
@MainActor
@Test func anAccentWaitingElsewhereIsNotRecordedByAnUndo() async throws {
    try await withHostedPage(lesson()) { page in
        try await page.open()
        let before = try #require(page.held)
        page.model.edit(page.id, paragraphAt: 3, text: "Corrigé.")
        #expect(try await waited { page.shown == page.held })
        let view = try page.textView(of: 0)
        let changed = try page.textView(of: 3)
        page.window.makeFirstResponder(view)
        view.setMarkedText(
            "^", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 2, length: 0))

        #expect(press(undo, on: page) == "Undo Typing")
        #expect(try await waited { page.window.firstResponder === changed })
        page.handOver()
        #expect(page.held == before)
        #expect(page.shown == before)
        #expect(press(redo, on: page) == "Redo Typing")
    }
}

// What it asks of the page exists in Debug builds alone (`Redraws`).
#if DEBUG
    /// An undo far from what the page shows brings its paragraph into view, with
    /// the cursor, whose row was gone from the page.
    @MainActor
    @Test func anUndoOutOfSightBringsItsParagraphIntoView() async throws {
        try await withHostedPage(lesson(of: 150)) { page in
            try await page.open()
            try page.type(" fin", inParagraph: 0)
            page.handOver()
            #expect(try await waited { page.shown.first == page.held?.first })
            let navigation = try #require(Redraws.navigation(of: page.model))
            navigation.jump(120, false)
            let far = try #require(page.held?[120])
            #expect(try await waited { page.shown.contains(far) })
            try await Task.sleep(for: .milliseconds(400))
            page.window.makeFirstResponder(try page.textView(of: 120))

            #expect(press(undo, on: page) == "Undo Typing")
            let first = try #require(page.held?[0])
            let arrived = try await waited {
                (page.window.firstResponder as? WordTextView)?.string == first
            }
            #expect(arrived)
            try await Task.sleep(for: .milliseconds(400))
            let view = try #require(page.window.firstResponder as? WordTextView)
            #expect(!view.visibleRect.isEmpty && page.shown.first == first)
            #expect(
                view.selectedRange() == NSRange(location: (first as NSString).length, length: 0))
        }
    }
#endif
