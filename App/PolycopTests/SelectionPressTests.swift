// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private let transcript = SelectionPage.transcript

private func place(_ paragraph: Int, _ offset: Int) -> TranscriptSelection.Position {
    TranscriptSelection.Position(paragraph: paragraph, offset: offset)
}

/// Shift-click in another paragraph selects from the cursor to the click,
/// then moves that end, and back in the first paragraph the selection is its
/// own. The presses go through the application, as the reader's do.
@MainActor
@Test func shiftClickInAnotherParagraphExtendsTheSelection() {
    let page = SelectionPage()
    defer { page.window.close() }
    let first = page.paragraphs[0]
    page.window.makeFirstResponder(first)
    first.setSelectedRange(NSRange(location: 8, length: 0))

    page.press(at: page.point(in: 2, x: 60), modifiers: .shift)
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(0, 8), head: place(2, page.offset(in: 2, x: 60))))
    #expect(page.window.firstResponder === page.responder)

    page.press(at: page.point(in: 1, x: 30), modifiers: .shift)
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(0, 8), head: place(1, page.offset(in: 1, x: 30))))

    page.press(at: page.point(in: 0, x: 30), modifiers: .shift)
    let head = page.offset(in: 0, x: 30)
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder === first)
    #expect(first.selectedRange() == NSRange(location: min(8, head), length: abs(8 - head)))
}

/// A Shift-click made while typing in a paragraph waits for the model to
/// have that text, which leaving the paragraph hands over: the selection is
/// made on the text the reader sees, and stands once the page shows it.
@MainActor
@Test func aSelectionMadeRightAfterTypingStands() {
    let page = SelectionPage()
    defer { page.window.close() }
    let first = page.paragraphs[0]
    let editor = ParagraphEditor.Coordinator(
        ParagraphEditor(
            text: transcript[0].text, original: transcript[0].text, size: 13, isEditable: true,
            edit: { page.model.paragraphs[0].text = $0 }))
    first.delegate = editor
    defer { first.delegate = nil }
    page.window.makeFirstResponder(first)
    first.setSelectedRange(NSRange(location: 8, length: 0))
    first.insertText("donc ", replacementRange: first.selectedRange())
    #expect(page.model.paragraphs[0].text == transcript[0].text)

    page.press(at: page.point(in: 2, x: 60), modifiers: .shift)
    let head = page.offset(in: 2, x: 60)
    #expect(page.model.paragraphs[0].text == "Bonjour donc à tous.")
    let selected = TranscriptSelection(anchor: place(0, 13), head: place(2, head))
    #expect(page.selection.range == selected)
    // The page's update with the text handed over, as SwiftUI makes it.
    page.selection.paragraphsChanged()
    #expect(page.selection.range == selected)
    #expect(page.selection.text?.hasPrefix("à tous.") == true)
}

/// A change to a paragraph the selection covers ends it, with the focus held
/// for it and the parts drawn; text added at the end of one, as an engine
/// still writing adds, leaves it.
@MainActor
@Test func aChangeToACoveredParagraphEndsTheSelection() {
    let page = SelectionPage()
    defer { page.window.close() }
    let selected = page.selectAcross()
    page.model.paragraphs[2].text += " Et des villes."
    page.selection.paragraphsChanged()
    #expect(page.selection.range == selected)

    page.model.paragraphs[1].text = "Le cours commençait."
    page.selection.paragraphsChanged()
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)
    var drawn = NSRange()
    let colour = page.paragraphs[1].layoutManager?.temporaryAttribute(
        .backgroundColor, atCharacterIndex: 0, effectiveRange: &drawn)
    #expect(colour == nil)
}

/// A press on the page outside its text, as between two rows, ends the
/// selection, as in an editor. One in the text ends it as the focus goes
/// there, which `onlyEscapeOrTheFocusLeavingEndTheSelection` shows.
@MainActor
@Test func aPressOutsideTheTextEndsTheSelection() {
    let page = SelectionPage()
    defer { page.window.close() }
    _ = page.selectAcross()
    page.press(at: page.point(in: 1, x: 100, y: -20))
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)
}

/// While a sheet is attached to the window, as a confirmation is, a press
/// behind it reaches neither the text nor the page: Shift-click selects
/// nothing and a press outside the text leaves the selection.
@MainActor
@Test func aPressBehindASheetLeavesTheSelection() {
    let page = SelectionPage()
    defer { page.window.close() }
    let sheet = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
        backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    page.window.beginSheet(sheet)
    defer { page.window.endSheet(sheet) }
    #expect(page.window.attachedSheet === sheet)

    let first = page.paragraphs[0]
    page.window.makeFirstResponder(first)
    first.setSelectedRange(NSRange(location: 8, length: 0))
    page.press(at: page.point(in: 2, x: 60), modifiers: .shift)
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder === first)

    let selected = page.selectAcross()
    page.press(at: page.point(in: 1, x: 100, y: -20))
    #expect(page.selection.range == selected)
    #expect(page.window.firstResponder === page.responder)
}

/// A secondary click on the selected text offers Copy, which copies the
/// page's selection; elsewhere it offers nothing of the page's. A
/// Control-click outside the text leaves the selection, as a right-click does.
@MainActor
@Test func aSecondaryClickOnTheSelectionOffersToCopyIt() throws {
    let page = SelectionPage()
    defer { page.window.close() }
    _ = page.selectAcross()
    let menu = try #require(
        page.responder.menu(at: page.point(in: 1, x: 20), in: page.paragraphs[1]))
    #expect(menu.items.map(\.action) == [#selector(SelectionResponder.copy(_:))])
    #expect(menu.items.first?.target === page.responder)
    // Before where the selection begins, and past the end of the text.
    #expect(page.responder.menu(at: page.point(in: 0, x: 2), in: page.paragraphs[0]) == nil)
    #expect(page.responder.menu(at: page.point(in: 2, x: 290), in: page.paragraphs[2]) == nil)

    page.press(at: page.point(in: 1, x: 100, y: -20), modifiers: .control)
    #expect(page.selection.range != nil)
    #expect(page.window.firstResponder === page.responder)
}

/// Typing or Delete change nothing while text is selected across paragraphs,
/// which would join them. Escape ends the selection, and so do the focus
/// going elsewhere and a change to the paragraphs it covers.
@MainActor
@Test func onlyEscapeOrTheFocusLeavingEndTheSelection() {
    let page = SelectionPage()
    defer { page.window.close() }
    let selected = page.selectAcross()
    page.type("a", code: 0)
    page.type("\u{7f}", code: 51)
    #expect(page.paragraphs.map(\.string) == transcript.map(\.text))
    #expect(page.selection.range == selected)

    page.type("\u{1b}", code: 53)
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)

    _ = page.selectAcross()
    page.window.makeFirstResponder(page.paragraphs[1])
    #expect(page.selection.range == nil)

    _ = page.selectAcross()
    page.selection.end()
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)
}

/// An arrow key ends the selection with the cursor at its start, Left or Up,
/// or at its end, Right or Down, as an editor does; Tab moves the focus on.
@MainActor
@Test func anArrowEndsTheSelectionAtItsStartOrEnd() {
    let page = SelectionPage()
    defer { page.window.close() }
    defer { WordTextView.holdsCursor = false }
    _ = page.selectAcross()
    page.type("\u{F702}", code: 123)
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder === page.paragraphs[0])
    #expect(page.paragraphs[0].selectedRange() == NSRange(location: 8, length: 0))

    _ = page.selectAcross()
    page.type("\u{F701}", code: 125)
    #expect(page.window.firstResponder === page.paragraphs[2])
    #expect(page.paragraphs[2].selectedRange() == NSRange(location: 3, length: 0))

    _ = page.selectAcross()
    page.type("\t", code: 48)
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)
}

/// The cursor that follows playback leaves a selection across paragraphs
/// where it is.
@MainActor
@Test func theCursorFollowingPlaybackLeavesTheSelectionAlone() {
    let page = SelectionPage()
    defer { page.window.close() }
    let held = WordTextView.holdsCursor
    defer { WordTextView.holdsCursor = held }
    let selected = page.selectAcross()
    WordTextView.holdsCursor = false
    page.paragraphs[1].follow(NSRange(location: 3, length: 5))
    #expect(page.window.firstResponder === page.responder)
    #expect(page.selection.range == selected)
}

/// Copy is offered while text is selected across paragraphs; Cut, Paste and
/// Delete find nothing along the responder chain that would act on them.
@MainActor
@Test func onlyCopyIsOfferedForASelectionAcrossParagraphs() {
    let page = SelectionPage()
    defer { page.window.close() }
    _ = page.selectAcross()
    func isOffered(_ action: Selector) -> Bool {
        var responder: NSResponder? = page.window.firstResponder
        while let next = responder {
            if next.responds(to: action) {
                let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
                let validation = next as? NSUserInterfaceValidations
                return validation?.validateUserInterfaceItem(item) ?? true
            }
            responder = next.nextResponder
        }
        return false
    }
    #expect(isOffered(#selector(SelectionResponder.copy(_:))))
    let edits = [
        #selector(NSText.cut(_:)), #selector(NSText.paste(_:)), #selector(NSText.delete(_:)),
    ]
    for action in edits {
        #expect(!isOffered(action))
    }
}

/// Space plays and pauses while the page holds a selection across
/// paragraphs, as anywhere outside the text being edited: nothing there types.
@MainActor
@Test func spacePlaysWhileTheSelectionHoldsTheFocus() {
    let page = SelectionPage()
    defer { page.window.close() }
    let watcher = SpaceToPlay.Watcher()
    page.window.contentView?.addSubview(watcher)
    _ = page.selectAcross()
    #expect(page.window.firstResponder === page.responder)
    let space = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: page.window.windowNumber, context: nil, characters: " ",
        charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
    #expect(space.map(watcher.plays(on:)) == true)
}
