// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private func place(_ paragraph: Int, _ offset: Int) -> TranscriptSelection.Position {
    TranscriptSelection.Position(paragraph: paragraph, offset: offset)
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
    let press = try #require(event(.leftMouseDown))
    let firstMove = try #require(event(.leftMouseDragged))
    let secondMove = try #require(event(.leftMouseDragged))
    let release = try #require(event(.leftMouseUp))
    var step = 0
    var selectedBeforeLeaving: TranscriptSelection?
    // Once the first move is tracked: the row leaves the window, the pointer
    // goes up into the second paragraph, then the button is released.
    page.window.track(supplying: { _, _, _, _ in
        step += 1
        switch step {
        case 1:
            return firstMove
        case 2:
            selectedBeforeLeaving = page.selection.range
            first.removeFromSuperview()
            pointer = page.point(in: 1, x: 30)
            return secondMove
        default:
            return release
        }
    }) {
        first.mouseDown(with: press)
    }

    let anchor = place(0, page.offset(in: 0, x: 70))
    #expect(
        selectedBeforeLeaving
            == TranscriptSelection(anchor: anchor, head: place(2, page.offset(in: 2, x: 60))))
    #expect(first.window == nil)
    #expect(
        page.selection.range
            == TranscriptSelection(anchor: anchor, head: place(1, page.offset(in: 1, x: 30))))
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
