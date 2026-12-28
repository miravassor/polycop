// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Polycop

@MainActor
private func textViews(in view: NSView) -> [NSTextView] {
    (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(textViews)
}

@MainActor
private func tableView(in view: NSView) -> NSTableView? {
    (view as? NSTableView) ?? view.subviews.lazy.compactMap(tableView).first
}

@MainActor
private func waitForTextView(
    in view: NSView, matching expected: String
) async throws -> NSTextView {
    for _ in 0..<500 {
        if let editor = textViews(in: view).first, editor.string == expected {
            return editor
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    let editor = try #require(
        textViews(in: view).first, "the glossary editor showed no text view")
    #expect(editor.string == expected)
    return editor
}

/// Hosts `GlossaryEditor` in a transparent, non-key window, or in a sheet over
/// it as the app does, backed by an isolated temporary folder and in-memory
/// settings, closing and shutting down whatever happens inside.
@MainActor
private func withGlossaryEditor(
    glossaries initial: [Glossary] = [],
    selected: String? = nil,
    inSheet: Bool = false,
    _ body: (URL, NSView) async throws -> Void
) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let glossaries = folder.appending(path: "Glossaries")
    for glossary in initial {
        try GlossaryStore.save(glossary, in: glossaries)
    }
    let model = AppModel(
        history: folder.appending(path: "History"),
        glossaries: glossaries,
        models: folder.appending(path: "Models"),
        playbackCopies: folder.appending(path: "Copies"),
        defaults: MemoryDefaults())
    model.glossaryName = selected
    let editor = GlossaryEditor(model: model)
    let content =
        inSheet
        ? NSHostingView(
            rootView: AnyView(Color.clear.sheet(isPresented: .constant(true)) { editor }))
        : NSHostingView(rootView: AnyView(editor))
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: GlossaryEditor.sheetSize),
        styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.contentView = content
    window.orderFront(nil)
    func close() async {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.close()
        await model.shutDown()
    }
    do {
        if inSheet {
            for _ in 0..<500 where window.attachedSheet == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            let sheet = try #require(window.attachedSheet)
            sheet.alphaValue = 0
            try await body(glossaries, #require(sheet.contentView))
        } else {
            try await body(glossaries, content)
        }
    } catch {
        await close()
        throw error
    }
    await close()
}

/// The sheet fits inside a half-screen window (735 by 600 on a 1470 pt screen)
/// and shows no terms editor when the library has no courses.
@MainActor
@Test func glossaryEditorFitsInsideAHalfScreenWindowWhenEmpty() async throws {
    try await withGlossaryEditor { _, view in
        await turns(2)
        let size = view.fittingSize
        #expect(size == GlossaryEditor.sheetSize)
        #expect(size.width <= 735)
        #expect(size.height <= 600)
        #expect(textViews(in: view).isEmpty)
    }
}

/// Opening the sheet selects the model's current course, loads its terms, and
/// saves edits typed in the editor without disturbing other courses.
@MainActor
@Test func glossaryEditorOpensSelectedCourseAndSavesEdits() async throws {
    let courses = [
        Glossary(name: "Anatomie", text: "cortex\ncervelet"),
        Glossary(name: "Philosophie", text: "Descartes\nPascal"),
    ]
    try await withGlossaryEditor(glossaries: courses, selected: "Philosophie") {
        glossaries, view in
        let editor = try await waitForTextView(
            in: view, matching: "Descartes\nPascal")
        #expect(view.fittingSize == GlossaryEditor.sheetSize)

        let end = (editor.string as NSString).length
        editor.insertText("\nSpinoza", replacementRange: NSRange(location: end, length: 0))

        var saved: [Glossary] = []
        for _ in 0..<500 {
            saved = GlossaryStore.all(in: glossaries).glossaries
            if saved.first(where: { $0.name == "Philosophie" })?.text
                == "Descartes\nPascal\nSpinoza"
            {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            saved.first(where: { $0.name == "Philosophie" })?.text
                == "Descartes\nPascal\nSpinoza")
        #expect(saved.first(where: { $0.name == "Anatomie" })?.text == "cortex\ncervelet")
    }
}

/// Typing in a glossary changed in another application meanwhile shows the file
/// as it is now, where the next edit is saved.
@MainActor
@Test func glossaryEditorShowsAFileChangedInAnotherApplication() async throws {
    let course = Glossary(name: "Philosophie", text: "Descartes")
    try await withGlossaryEditor(glossaries: [course]) { glossaries, view in
        let editor = try await waitForTextView(in: view, matching: "Descartes")
        let changed = "Descartes\nPascal"
        try GlossaryStore.save(Glossary(name: "Philosophie", text: changed), in: glossaries)

        editor.insertText("X", replacementRange: NSRange(location: 0, length: 0))
        let shown = try await waitForTextView(in: view, matching: changed)
        #expect(GlossaryStore.all(in: glossaries).glossaries.first?.text == changed)

        // Undo does not reach back to the text before the change.
        let undo = try #require(shown.undoManager)
        undo.undo()
        await turns(10)
        #expect(shown.string == changed)
        #expect(GlossaryStore.all(in: glossaries).glossaries.first?.text == changed)

        let end = (changed as NSString).length
        shown.insertText("\nSpinoza", replacementRange: NSRange(location: end, length: 0))
        for _ in 0..<500
        where GlossaryStore.all(in: glossaries).glossaries.first?.text == changed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            GlossaryStore.all(in: glossaries).glossaries.first?.text == changed + "\nSpinoza")
    }
}

/// Keys that come faster than the screen is drawn, as after a stall, are each
/// saved.
@MainActor
@Test func everyKeyOfABurstIsSaved() async throws {
    let course = Glossary(name: "Philosophie", text: "a")
    try await withGlossaryEditor(glossaries: [course]) { glossaries, view in
        let editor = try await waitForTextView(in: view, matching: "a")
        for length in 1...20 {
            editor.insertText("b", replacementRange: NSRange(location: length, length: 0))
            await turns(1)
            #expect(
                GlossaryStore.all(in: glossaries).glossaries.first?.text
                    == "a" + String(repeating: "b", count: length))
        }
    }
}

/// Undo after choosing another course leaves that course's terms alone: each
/// change is saved at once, so the first one's text would replace them.
@MainActor
@Test func glossaryEditorKeepsUndoWithinACourse() async throws {
    let courses = [
        Glossary(name: "Anatomie", text: "cortex"),
        Glossary(name: "Philosophie", text: "Descartes"),
    ]
    try await withGlossaryEditor(glossaries: courses, inSheet: true) { glossaries, view in
        let editor = try await waitForTextView(in: view, matching: "cortex")
        editor.insertText("\ncervelet", replacementRange: NSRange(location: 6, length: 0))
        _ = try await waitForTextView(in: view, matching: "cortex\ncervelet")
        await turns(3)

        let list = try #require(tableView(in: view))
        list.selectRowIndexes([1], byExtendingSelection: false)
        let shown = try await waitForTextView(in: view, matching: "Descartes")
        shown.undoManager?.undo()
        await turns(10)

        #expect(shown.string == "Descartes")
        let saved = GlossaryStore.all(in: glossaries).glossaries
        #expect(saved.map(\.text) == ["cortex\ncervelet", "Descartes"])
    }
}

/// When no glossary is active on the model, the sheet selects the first course
/// alphabetically.
@MainActor
@Test func glossaryEditorSelectsFirstCourseWhenNoneIsChosen() async throws {
    let courses = [
        Glossary(name: "Philosophie", text: "Descartes"),
        Glossary(name: "Anatomie", text: "cortex"),
    ]
    try await withGlossaryEditor(glossaries: courses) { _, view in
        let editor = try await waitForTextView(in: view, matching: "cortex")
        #expect(editor.string == "cortex")
    }
}

/// Appending terms from the finder skips terms already present regardless of
/// case, keeps the finder's order at the end, and returns `nil` when nothing is
/// new so untouched text is not rewritten.
@Test func appendingTermsDeduplicatesIgnoringCaseAndPreservesOrder() {
    #expect(
        GlossaryEditor.appending(
            ["descartes", "Spinoza", "Leibniz", "PASCAL"], to: "Descartes\nPascal")
            == "Descartes\nPascal\nSpinoza\nLeibniz")
    #expect(
        GlossaryEditor.appending(["descartes", "PASCAL"], to: "Descartes\nPascal") == nil)
    #expect(GlossaryEditor.appending(["Spinoza", "Leibniz"], to: "") == "Spinoza\nLeibniz")
}
