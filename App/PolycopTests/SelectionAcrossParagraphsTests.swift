// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

private let transcript = [
    Transcript.Paragraph(start: 0, text: "Bonjour à tous."),
    Transcript.Paragraph(start: 5000, text: "Le cours commence."),
    Transcript.Paragraph(start: 9000, text: "Une carte du pays."),
]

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

/// Copied text has its paragraphs apart as the plain text export puts them,
/// and ends where the selection does.
@Test func copiedParagraphsAreSeparatedByABlankLine() {
    let selection = TranscriptSelection(anchor: place(2, 3), head: place(0, 8))
    #expect(selection.text(in: transcript) == "à tous.\n\nLe cours commence.\n\nUne")
    // Paragraphs gone since read nothing.
    #expect(selection.text(in: Array(transcript.prefix(2))) == "à tous.\n\nLe cours commence.")
    #expect(selection.text(in: []) == "")
}

/// Paragraphs an engine adds after a selection leave it; a change to one it
/// covers, as Replace All, Revert or a repair make, ends it.
@Test func aSelectionStandsUntilAParagraphItCoversChanges() {
    let selection = TranscriptSelection(anchor: place(0, 8), head: place(1, 3))
    let longer = transcript + [Transcript.Paragraph(start: 12000, text: "Puis la pause.")]
    #expect(selection.stands(from: transcript, to: longer))
    var corrected = transcript
    corrected[2].text = "Une carte des régions."
    #expect(selection.stands(from: transcript, to: corrected))
    corrected[1].text = "Le cours commençait."
    #expect(!selection.stands(from: transcript, to: corrected))
    #expect(!selection.stands(from: transcript, to: Array(transcript.prefix(1))))
}

/// A window that reads as the key one, the only one where AppKit shows a
/// text's cursor: the window of a test never is.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

/// Three paragraphs of a page, top down, with the page's selection and the
/// responder that holds the focus for it.
@MainActor
private struct Page {
    let window: NSWindow
    let paragraphs: [WordTextView]
    let selection = PageSelection()
    let responder = SelectionResponder()

    init(in window: NSWindow) {
        self.window = window
        window.isReleasedWhenClosed = false
        // Window coordinates grow upward: the first paragraph is at the top.
        paragraphs = transcript.indices.map { index in
            let view = ParagraphEditor.makeTextView()
            view.frame = NSRect(x: 20, y: 200 - CGFloat(index) * 80, width: 300, height: 40)
            view.string = transcript[index].text
            view.paragraph = index
            window.contentView?.addSubview(view)
            return view
        }
        for view in paragraphs { view.pageSelection = selection }
        responder.selection = selection
        responder.paragraphs = transcript
        selection.responder = responder
        window.contentView?.addSubview(responder)
    }

    /// A point of paragraph `index`, `x` points from its left edge on its
    /// line, in the window's coordinates.
    func point(in index: Int, x: CGFloat) -> NSPoint {
        paragraphs[index].convert(NSPoint(x: x, y: 8), to: nil)
    }

    /// The place AppKit gives a click at that point.
    func offset(in index: Int, x: CGFloat) -> Int {
        paragraphs[index].characterIndexForInsertion(at: NSPoint(x: x, y: 8))
    }
}

@MainActor
private func testWindow(_ type: NSWindow.Type = NSWindow.self) -> NSWindow {
    type.init(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
}

/// A drag that leaves its paragraph selects into the one under the pointer,
/// across the gap between two rows from the nearer one's edge, and back in
/// its own paragraph leaves the selection to it.
@MainActor
@Test func draggingIntoAnotherParagraphSelectsAcrossThem() {
    let page = Page(in: testWindow())
    defer { page.window.close() }
    let origin = NSRange(location: 4, length: 0)
    let first = page.paragraphs[0]

    first.selectAcross(from: origin, to: page.point(in: 2, x: 60))
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(0, 4), head: place(2, page.offset(in: 2, x: 60))))

    // Just under the second paragraph, in the gap before the third.
    let gap = page.paragraphs[1].convert(NSPoint(x: 60, y: 45), to: nil)
    first.selectAcross(from: origin, to: gap)
    #expect(page.selection.range?.head == place(1, 18))

    first.selectAcross(from: origin, to: page.point(in: 0, x: 60))
    #expect(page.selection.range == nil)
}

/// Going up, the selection runs from the pointer to where the drag began,
/// the whole word a double click took included.
@MainActor
@Test func draggingUpwardSelectsFromThePointerToWhereTheDragBegan() {
    let page = Page(in: testWindow())
    defer { page.window.close() }
    page.paragraphs[2].selectAcross(
        from: NSRange(location: 4, length: 5), to: page.point(in: 0, x: 30))
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(2, 9), head: place(0, page.offset(in: 0, x: 30))))
}

/// Past the last paragraph a drag reaches the end of the transcript, and
/// above the first one its start.
@MainActor
@Test func draggingPastTheTextReachesItsEnd() {
    let page = Page(in: testWindow())
    defer { page.window.close() }
    page.paragraphs[0].selectAcross(
        from: NSRange(location: 4, length: 0), to: NSPoint(x: 60, y: 5))
    #expect(page.selection.range?.head == place(2, 18))
    page.paragraphs[2].selectAcross(
        from: NSRange(location: 4, length: 0), to: NSPoint(x: 60, y: 295))
    #expect(page.selection.range?.head == place(0, 0))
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
    let page = Page(in: testWindow(KeyWindow.self))
    defer { page.window.close() }
    let first = page.paragraphs[0]
    page.window.makeFirstResponder(first)
    first.setSelectedRange(NSRange(location: 8, length: 7))
    page.selection.select(TranscriptSelection(anchor: place(0, 8), head: place(2, 3)))
    page.selection.hold()

    #expect(page.window.firstResponder === page.responder)
    #expect(first.selectedRange().length == 0)
    #expect(!page.paragraphs.contains(where: showsCursor))
    let copy = NSMenuItem(
        title: "Copy", action: #selector(SelectionResponder.copy(_:)), keyEquivalent: "c")
    #expect(page.responder.validateUserInterfaceItem(copy))

    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    page.responder.copy(to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "à tous.\n\nLe cours commence.\n\nUne")
}

/// Shift-click in another paragraph selects from the cursor to the click,
/// then moves that end, and back in the first paragraph the selection is its own.
@MainActor
@Test func shiftClickInAnotherParagraphExtendsTheSelection() {
    let page = Page(in: testWindow())
    defer { page.window.close() }
    let first = page.paragraphs[0]
    page.window.makeFirstResponder(first)
    first.setSelectedRange(NSRange(location: 8, length: 0))
    func shiftClick(_ index: Int, x: CGFloat) {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: page.point(in: index, x: x), modifierFlags: .shift,
            timestamp: 0, windowNumber: page.window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1)
        if let event { page.paragraphs[index].mouseDown(with: event) }
    }

    shiftClick(2, x: 60)
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(0, 8), head: place(2, page.offset(in: 2, x: 60))))
    #expect(page.window.firstResponder === page.responder)

    shiftClick(1, x: 30)
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: place(0, 8), head: place(1, page.offset(in: 1, x: 30))))

    shiftClick(0, x: 30)
    let head = page.offset(in: 0, x: 30)
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder === first)
    #expect(
        first.selectedRange() == NSRange(location: min(8, head), length: abs(8 - head)))
}

/// A key for the window, as the keyboard sends it.
@MainActor
private func key(_ characters: String, code: UInt16, in window: NSWindow) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
}

/// Typing or Delete change nothing while text is selected across paragraphs,
/// which would join them; Escape ends the selection, and so does the focus
/// going elsewhere, as a click in the text takes it.
@MainActor
@Test func onlyEscapeOrTheFocusLeavingEndTheSelection() {
    let page = Page(in: testWindow())
    defer { page.window.close() }
    let selected = TranscriptSelection(anchor: place(0, 8), head: place(2, 3))
    page.selection.select(selected)
    page.selection.hold()

    for (characters, code) in [("a", UInt16(0)), ("\u{7f}", 51)] {
        if let event = key(characters, code: code, in: page.window) {
            page.responder.keyDown(with: event)
        }
    }
    #expect(page.paragraphs.map(\.string) == transcript.map(\.text))
    #expect(page.selection.range == selected)

    if let escape = key("\u{1b}", code: 53, in: page.window) {
        page.responder.keyDown(with: escape)
    }
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)

    page.selection.select(selected)
    page.selection.hold()
    page.window.makeFirstResponder(page.paragraphs[1])
    #expect(page.selection.range == nil)

    // As when the paragraphs it covers change.
    page.selection.select(selected)
    page.selection.hold()
    page.selection.end()
    #expect(page.selection.range == nil)
    #expect(page.window.firstResponder !== page.responder)
}

/// The cursor that follows playback leaves a selection across paragraphs
/// where it is.
@MainActor
@Test func theCursorFollowingPlaybackLeavesTheSelectionAlone() {
    let page = Page(in: testWindow())
    defer { page.window.close() }
    let selected = TranscriptSelection(anchor: place(0, 8), head: place(2, 3))
    page.selection.select(selected)
    page.selection.hold()
    WordTextView.holdsCursor = false
    page.paragraphs[1].follow(NSRange(location: 3, length: 5))
    #expect(page.window.firstResponder === page.responder)
    #expect(page.selection.range == selected)
}

/// The colour at the middle of the first line's selected text.
@MainActor
private func selectionColour(in view: NSTextView, at range: NSRange) -> NSColor? {
    guard let manager = view.layoutManager, let container = view.textContainer,
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { return nil }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
    // Between two letters' strokes is hard to find; the line's top edge is
    // inside the selection and above the letters.
    return bitmap.colorAt(x: Int(rect.midX * scale), y: Int((rect.minY + 1) * scale))?
        .usingColorSpace(.sRGB)
}

/// A paragraph's part of a selection across paragraphs looks as the
/// selection of the paragraph being edited does, in light and dark.
@MainActor
@Test func aSelectedPartLooksLikeTheParagraphsOwnSelection() {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        let window = testWindow(KeyWindow.self)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: appearance)
        let range = NSRange(location: 3, length: 9)
        let own = ParagraphEditor.makeTextView()
        own.frame = NSRect(x: 20, y: 200, width: 300, height: 40)
        own.string = transcript[1].text
        window.contentView?.addSubview(own)
        window.makeFirstResponder(own)
        own.setSelectedRange(range)
        let part = NSHostingView(
            rootView: ParagraphEditor(
                text: transcript[1].text, original: transcript[1].text, size: 13,
                isEditable: true, edit: { _ in }, selectedPart: range))
        part.frame = NSRect(x: 20, y: 100, width: 300, height: 40)
        window.contentView?.addSubview(part)
        part.layoutSubtreeIfNeeded()
        guard let drawn = part.subviews(of: WordTextView.self).first,
            let expected = selectionColour(in: own, at: range),
            let colour = selectionColour(in: drawn, at: range)
        else {
            Issue.record("Nothing drawn to compare")
            return
        }
        #expect(abs(colour.redComponent - expected.redComponent) < 0.01)
        #expect(abs(colour.greenComponent - expected.greenComponent) < 0.01)
        #expect(abs(colour.blueComponent - expected.blueComponent) < 0.01)
        // Not the page's background: a selection is drawn.
        #expect(expected.alphaComponent > 0.5)
    }
}

extension NSView {
    fileprivate func subviews<View: NSView>(of type: View.Type) -> [View] {
        subviews.flatMap { ($0 as? View).map { [$0] } ?? $0.subviews(of: type) }
    }
}
