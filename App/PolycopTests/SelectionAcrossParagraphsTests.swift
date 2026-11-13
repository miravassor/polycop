// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

private let transcript = SelectionPage.transcript

private func place(_ paragraph: Int, _ offset: Int) -> TranscriptSelection.Position {
    TranscriptSelection.Position(paragraph: paragraph, offset: offset)
}

/// From where the selection began to the end of its paragraph, the whole of
/// the ones between, and the last one up to where it ends, whichever way it
/// was made.
@Test func aSelectionAcrossParagraphsCoversTheirTextAsAnEditorDoes() {
    let down = TranscriptSelection(anchor: place(0, 8), head: place(2, 3))
    let up = TranscriptSelection(anchor: place(2, 3), head: place(0, 8))
    for selection in [down, up] {
        #expect(selection.part(ofParagraph: 0, length: 15) == NSRange(location: 8, length: 7))
        #expect(selection.part(ofParagraph: 1, length: 18) == NSRange(location: 0, length: 18))
        #expect(selection.part(ofParagraph: 2, length: 18) == NSRange(location: 0, length: 3))
        #expect(selection.part(ofParagraph: 3, length: 10) == nil)
    }
    // A paragraph shorter than when it was selected keeps a part inside it.
    #expect(down.part(ofParagraph: 0, length: 5) == NSRange(location: 5, length: 0))
}

/// Copied text has its paragraphs apart as the plain text export sets them,
/// and ends where the selection does; an empty part at either end adds nothing.
@Test func copiedParagraphsAreSeparatedByABlankLine() {
    let selection = TranscriptSelection(anchor: place(2, 3), head: place(0, 8))
    #expect(selection.text(in: transcript) == "à tous.\n\nLe cours commence.\n\nUne")
    // Paragraphs gone since read nothing.
    #expect(selection.text(in: Array(transcript.prefix(2))) == "à tous.\n\nLe cours commence.")
    #expect(selection.text(in: []) == "")
    let fromEndToStart = TranscriptSelection(anchor: place(0, 15), head: place(2, 0))
    #expect(fromEndToStart.text(in: transcript) == "Le cours commence.")
}

/// Paragraphs an engine adds after a selection, or text it adds at the end
/// of one, leave the selection; a change to one it covers, as Replace All,
/// Revert or a repair make, ends it.
@Test func aSelectionStandsUntilAParagraphItCoversChanges() {
    let selection = TranscriptSelection(anchor: place(0, 8), head: place(1, 3))
    let longer = transcript + [Transcript.Paragraph(start: 12000, text: "Puis la pause.")]
    #expect(selection.stands(from: transcript, to: longer))
    var grown = transcript
    grown[1].text += " Ouvrez vos cahiers."
    #expect(selection.stands(from: transcript, to: grown))
    var corrected = transcript
    corrected[2].text = "Une carte des régions."
    #expect(selection.stands(from: transcript, to: corrected))
    corrected[1].text = "Le cours commençait."
    #expect(!selection.stands(from: transcript, to: corrected))
    #expect(!selection.stands(from: transcript, to: Array(transcript.prefix(1))))
}

/// The page draws no part of a selection the paragraphs no longer bear, even
/// before it ends it.
@MainActor
@Test func thePageAsksWhetherTheSelectionStandsBeforeDrawing() {
    let selection = PageSelection { transcript }
    let selected = TranscriptSelection(anchor: place(0, 8), head: place(1, 3))
    selection.select(selected)
    #expect(selection.range(standingIn: transcript) == selected)
    var corrected = transcript
    corrected[0].text = "Bonsoir à tous."
    #expect(selection.range(standingIn: corrected) == nil)
}

/// A window that reads as the key one, the only one where AppKit shows a
/// text's cursor: the window of a test never is.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

/// A drag that leaves its paragraph selects into the one under the pointer,
/// across the gap between two rows from the nearer one's edge, and back in
/// its own paragraph leaves the selection to it.
@MainActor
@Test func draggingIntoAnotherParagraphSelectsAcrossThem() {
    let page = SelectionPage()
    defer { page.window.close() }
    let origin = NSRange(location: 4, length: 0)
    let first = page.paragraphs[0]

    first.selectAcross(from: origin, to: page.point(in: 2, x: 60))
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(0, 4), head: place(2, page.offset(in: 2, x: 60))))

    // Just under the second paragraph, in the gap before the third.
    first.selectAcross(from: origin, to: page.point(in: 1, x: 60, y: 45))
    #expect(page.selection.range?.head == place(1, 18))

    first.selectAcross(from: origin, to: page.point(in: 0, x: 60))
    #expect(page.selection.range == nil)
}

/// AppKit's own tracking of a press, given events that move the pointer, with
/// the pointer read where the test puts it: the drag begins where the press
/// was, a whole word for a double click, and ends at the pointer.
@MainActor
@Test func aDragTrackedByAppKitSelectsFromThePressToThePointer() {
    let page = SelectionPage()
    defer { page.window.close() }
    defer { WordTextView.holdsCursor = false }
    let first = page.paragraphs[0]
    let third = page.paragraphs[2]
    let pointer = page.point(in: 2, x: 60)
    first.pointerOnScreen = { page.window.convertPoint(toScreen: pointer) }
    page.track(in: first, at: page.point(in: 0, x: 70), clicks: 1)
    #expect(
        page.selection.range
            == TranscriptSelection(
                anchor: place(0, page.offset(in: 0, x: 70)),
                head: place(2, page.offset(in: 2, x: 60))))
    #expect(page.window.firstResponder === page.responder)

    // A double click on "carte", then up into the first paragraph.
    page.selection.end()
    let word = (transcript[2].text as NSString).range(of: "carte")
    let up = page.point(in: 0, x: 30)
    third.pointerOnScreen = { page.window.convertPoint(toScreen: up) }
    let inWord = page.point(in: 2, x: page.x(of: word.location + 2, in: 2))
    page.track(in: third, at: inWord, clicks: 2)
    #expect(
        page.selection.range
            == TranscriptSelection(
                anchor: place(2, NSMaxRange(word)), head: place(0, page.offset(in: 0, x: 30))))
}

/// Going up, the selection runs from the pointer to where the drag began,
/// the whole word a double click took included.
@MainActor
@Test func draggingUpwardSelectsFromThePointerToWhereTheDragBegan() {
    let page = SelectionPage()
    defer { page.window.close() }
    page.paragraphs[2].selectAcross(
        from: NSRange(location: 4, length: 5), to: page.point(in: 0, x: 30))
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(2, 9), head: place(0, page.offset(in: 0, x: 30))))
}

/// Past the last paragraph a drag reaches the end of the transcript, and
/// above the first one its start; a paragraph scrolled away is not looked for.
@MainActor
@Test func draggingPastTheTextReachesItsEnd() {
    let page = SelectionPage()
    defer { page.window.close() }
    let origin = NSRange(location: 4, length: 0)
    page.paragraphs[0].selectAcross(from: origin, to: page.point(in: 2, x: 60, y: 55))
    #expect(page.selection.range?.head == place(2, 18))
    page.paragraphs[2].selectAcross(from: origin, to: page.point(in: 0, x: 60, y: -30))
    #expect(page.selection.range?.head == place(0, 0))

    page.paragraphs[2].isHidden = true
    page.paragraphs[0].selectAcross(from: origin, to: page.point(in: 2, x: 60, y: 55))
    #expect(page.selection.range?.head == place(1, 18))
}

/// Whether a text view shows its cursor, which AppKit draws in a view of its own.
@MainActor
private func showsCursor(_ view: NSView) -> Bool {
    view.subviews.contains { subview in
        guard let cursor = subview as? NSTextInsertionIndicator else { return showsCursor(subview) }
        return cursor.displayMode != .hidden
    }
}

/// Once a drag ends across paragraphs the page holds the selection: no cursor
/// shows in any paragraph, Copy is offered, and copies the text selected.
@MainActor
@Test func aSelectionAcrossParagraphsCopiesTheirText() {
    let page = SelectionPage(KeyWindow.self)
    defer { page.window.close() }
    let first = page.paragraphs[0]
    page.window.makeFirstResponder(first)
    first.setSelectedRange(NSRange(location: 8, length: 7))
    page.selection.select(TranscriptSelection(anchor: place(0, 8), head: place(2, 3)))
    first.pressEnded()

    #expect(page.window.firstResponder === page.responder)
    #expect(first.selectedRange().length == 0)
    #expect(!page.paragraphs.contains(where: showsCursor))
    let copy = NSMenuItem(
        title: "Copy", action: #selector(SelectionResponder.copy(_:)), keyEquivalent: "c")
    #expect(page.responder.validateUserInterfaceItem(copy))
    #expect(
        page.responder.accessibilityValue() as? String == "à tous.\n\nLe cours commence.\n\nUne")

    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    page.responder.copy(to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "à tous.\n\nLe cours commence.\n\nUne")
}

/// A paragraph draws its part of a selection across paragraphs as a text
/// view draws its own selection: in the selection colour while the window has
/// the keyboard's focus, in the unemphasized one otherwise.
@MainActor
@Test func aSelectedPartIsDrawnInTheSelectionColour() {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let part = NSRange(location: 3, length: 9)
    for (isEmphasized, colour) in [
        (true, NSColor.selectedTextBackgroundColor),
        (false, NSColor.unemphasizedSelectedTextBackgroundColor),
    ] {
        let editor = NSHostingView(
            rootView: ParagraphEditor(
                text: transcript[1].text, original: transcript[1].text, size: 13,
                isEditable: true, edit: { _ in }, selectedPart: part,
                isSelectionEmphasized: isEmphasized))
        editor.frame = NSRect(x: 20, y: 100, width: 300, height: 40)
        window.contentView = editor
        editor.layoutSubtreeIfNeeded()
        let manager = editor.subviews(of: WordTextView.self).first?.layoutManager
        var drawn = NSRange()
        let attribute = manager?.temporaryAttribute(
            .backgroundColor, atCharacterIndex: part.location, effectiveRange: &drawn)
        #expect(attribute as? NSColor == colour)
        #expect(drawn == part)
    }
}

extension NSView {
    fileprivate func subviews<View: NSView>(of type: View.Type) -> [View] {
        subviews.flatMap { ($0 as? View).map { [$0] } ?? $0.subviews(of: type) }
    }
}
