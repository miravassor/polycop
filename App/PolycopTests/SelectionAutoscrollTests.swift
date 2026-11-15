// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private func place(_ paragraph: Int, _ offset: Int) -> TranscriptSelection.Position {
    TranscriptSelection.Position(paragraph: paragraph, offset: offset)
}

/// A drag event at `y` in the page's window, as AppKit's tracking of a drag
/// hands it to `autoscroll(with:)`.
@MainActor
private func drag(in page: SelectionPage, to y: CGFloat) -> NSEvent? {
    NSEvent.mouseEvent(
        with: .leftMouseDragged, location: NSPoint(x: 200, y: y), modifierFlags: [],
        timestamp: 0, windowNumber: page.window.windowNumber, context: nil, eventNumber: 0,
        clickCount: 1, pressure: 1)
}

/// A drag past the text the reader sees scrolls the page toward the pointer:
/// over the player floating at its foot, which covers the foot of the scroll
/// view as a content inset, further when further out, and above its top.
/// Inside that text it scrolls nothing.
@MainActor
@Test func aDragOverThePlayerOrAboveTheTextScrollsThePage() throws {
    let page = SelectionPage()
    defer { page.window.close() }
    // Away from the screen's edges, which AppKit's autoscroll also reads.
    page.window.setFrameOrigin(NSPoint(x: 200, y: 300))
    page.floatPlayer(height: 60)
    let first = page.paragraphs[0]
    /// How far one step of autoscrolling with the pointer at `y` moves the page.
    func step(to y: CGFloat) throws -> CGFloat {
        let before = page.scrolled
        _ = first.autoscroll(with: try #require(drag(in: page, to: y)))
        return page.scrolled - before
    }

    #expect(try step(to: 70) == 0)
    let near = try step(to: 50)
    #expect(near > 0)
    #expect(try step(to: 10) > near)
    #expect(try step(to: 320) < 0)
}

/// AppKit goes on tracking a drag in a paragraph the lazy list took out of
/// the window, and the selection goes on following the pointer: the page,
/// not that paragraph's text view, gives the window it is read in. The
/// presses and moves go through AppKit's own tracking; where they land does
/// not matter, since the view reads the pointer the test gives it.
@MainActor
@Test func aDragGoesOnSelectingOnceItsParagraphLeavesTheWindow() throws {
    let page = SelectionPage()
    defer { page.window.close() }
    defer { WordTextView.holdsCursor = false }
    let first = page.paragraphs[0]
    var pointer = page.point(in: 2, x: 60)
    first.pointerOnScreen = { page.window.convertPoint(toScreen: pointer) }
    let start = page.point(in: 0, x: 70)
    func event(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: start, modifierFlags: [], timestamp: 0,
            windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)
    }
    if let move = event(.leftMouseDragged) { NSApp.postEvent(move, atStart: false) }
    // Once the first move is tracked: the row leaves the window, the pointer
    // goes up into the second paragraph, then the button is released.
    let later = Timer(timeInterval: 0.1, repeats: false) { _ in
        MainActor.assumeIsolated {
            first.removeFromSuperview()
            pointer = page.point(in: 1, x: 30)
            if let move = event(.leftMouseDragged) { NSApp.postEvent(move, atStart: false) }
            if let release = event(.leftMouseUp) { NSApp.postEvent(release, atStart: false) }
        }
    }
    RunLoop.main.add(later, forMode: .common)
    let press = try #require(event(.leftMouseDown))
    first.mouseDown(with: press)

    #expect(first.window == nil)
    #expect(
        page.selection.range
            == TranscriptSelection(
                anchor: place(0, page.offset(in: 0, x: 70)),
                head: place(1, page.offset(in: 1, x: 30))))
    #expect(page.window.firstResponder === page.responder)
    #expect(first.selectedRange().length == 0)
}

/// Over the player floating at the foot of the page, a drag selects up to the
/// last paragraph in sight, not into text hidden under the player, which
/// autoscrolling brings into sight next.
@MainActor
@Test func aDragOverThePlayerSelectsToTheTextInSight() {
    let page = SelectionPage()
    defer { page.window.close() }
    // The player covers the third paragraph.
    page.floatPlayer(height: 150)
    page.paragraphs[0].selectAcross(
        from: NSRange(location: 4, length: 0), to: NSPoint(x: 200, y: 10))
    #expect(page.selection.range?.head == place(1, 18))
}
