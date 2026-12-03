// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private let transcript = SelectionPage.transcript

/// Select All, as the menu sends it to the focus and along the responder chain.
@MainActor
private func selectAll(in page: SelectionPage) {
    _ = page.window.firstResponder?.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
}

/// Whether the focus offers Select All, as the Edit menu asks before showing it.
@MainActor
private func offersSelectAll(in page: SelectionPage) -> Bool {
    let action = #selector(NSResponder.selectAll(_:))
    var responder: NSResponder? = page.window.firstResponder
    while let next = responder {
        if next.responds(to: action) {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            return (next as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item) ?? true
        }
        responder = next.nextResponder
    }
    return false
}

private let whole = TranscriptSelection(
    anchor: .init(paragraph: 0, offset: 0),
    head: .init(paragraph: 2, offset: (transcript[2].text as NSString).length))

/// Select All in a paragraph selects that paragraph; again once all of it is
/// selected, the whole transcript, held by the page as any selection across
/// paragraphs: Copy copies it all, and Escape ends it.
@MainActor
@Test func selectAllGoesFromTheParagraphToTheWholeTranscript() {
    let page = SelectionPage()
    defer { page.window.close() }
    let second = page.paragraphs[1]
    page.window.makeFirstResponder(second)
    second.setSelectedRange(NSRange(location: 3, length: 0))

    #expect(offersSelectAll(in: page))
    selectAll(in: page)
    #expect(second.selectedRange() == NSRange(location: 0, length: 18))
    #expect(page.selection.range == nil)

    #expect(offersSelectAll(in: page))
    selectAll(in: page)
    #expect(page.selection.range == whole)
    #expect(page.window.firstResponder === page.responder)
    #expect(second.selectedRange().length == 0)
    #expect(offersSelectAll(in: page))
    selectAll(in: page)
    #expect(page.selection.range == whole)

    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    page.responder.copy(to: pasteboard)
    #expect(
        pasteboard.string(forType: .string)
            == transcript.map(\.text).joined(separator: Transcript.paragraphEnd))
    page.type("\u{1b}", code: 53)
    #expect(page.selection.range == nil)
}

/// Select All while text is selected across paragraphs takes the whole
/// transcript at once.
@MainActor
@Test func selectAllWithASelectionAcrossParagraphsTakesTheWholeTranscript() {
    let page = SelectionPage()
    defer { page.window.close() }
    _ = page.selectAcross()
    selectAll(in: page)
    #expect(page.selection.range == whole)
    #expect(page.window.firstResponder === page.responder)
}

/// In a transcript of one paragraph, that paragraph is the whole of it: Select
/// All selects it and stays there.
@MainActor
@Test func selectAllInATranscriptOfOneParagraphSelectsIt() {
    let page = SelectionPage()
    defer { page.window.close() }
    page.model.paragraphs = [transcript[0]]
    let first = page.paragraphs[0]
    page.window.makeFirstResponder(first)
    selectAll(in: page)
    selectAll(in: page)
    #expect(first.selectedRange() == NSRange(location: 0, length: 15))
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder === first)
}

/// In an empty paragraph the cursor is already all of its text, and there is
/// nothing of its own to select: the first Select All takes the transcript.
@MainActor
@Test func selectAllInAnEmptyParagraphTakesTheWholeTranscript() {
    let page = SelectionPage()
    defer { page.window.close() }
    page.model.paragraphs[1].text = ""
    let second = page.paragraphs[1]
    second.string = ""
    page.window.makeFirstResponder(second)
    selectAll(in: page)
    #expect(
        page.selection.range
            == TranscriptSelection(
                anchor: .init(paragraph: 0, offset: 0),
                head: .init(paragraph: 2, offset: (transcript[2].text as NSString).length)))
    #expect(page.window.firstResponder === page.responder)
}
