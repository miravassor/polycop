// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A page taller than its window, with a paragraph near its top and the player
/// over its foot. The caller closes the window.
@MainActor
private func pageUnderThePlayer() -> (
    window: TrackingWindow, scroll: NSScrollView, paragraph: WordTextView
) {
    // Away from the screen's edges: AppKit's autoscroll reads the screen's
    // frame (-[NSView _autoscrollAmountForWindowPoint:], read on macOS 26).
    let window = TrackingWindow(
        contentRect: NSRect(x: 200, y: 300, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 3000))
    window.contentView = scroll
    scroll.automaticallyAdjustsContentInsets = false
    scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 200, right: 0)
    scroll.tile()
    let paragraph = ParagraphEditor.makeTextView()
    paragraph.frame = NSRect(x: 20, y: 40, width: 300, height: 40)
    paragraph.string = "Bonjour à tous."
    scroll.documentView?.addSubview(paragraph)
    return (window, scroll, paragraph)
}

/// A drag held over the player, which floats over the foot of the page as a
/// content inset of its scroll view, goes on scrolling the page once the lazy
/// list takes the row the drag began in out of the window, as it does far out
/// of sight. The press goes through AppKit's own tracking, which scrolls at
/// each periodic event. The window supplies those too, with the move and the
/// release, so the drag depends neither on the shared event queue nor on how
/// busy the machine is. The row leaves once scrolling has begun, and the
/// release comes once the page has gone on past where it was as the row left,
/// or after far more ticks than that takes.
@MainActor
@Test func aDragGoesOnScrollingOnceItsRowLeavesTheWindow() throws {
    let (window, scroll, paragraph) = pageUnderThePlayer()
    defer { window.close() }

    let press = paragraph.convert(NSPoint(x: 30, y: 8), to: nil)
    func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)
    }
    // Over the player, inside the window.
    let overPlayer = NSPoint(x: press.x, y: 10)
    let down = try #require(event(.leftMouseDown, at: press))
    let move = try #require(event(.leftMouseDragged, at: overPlayer))
    let up = try #require(event(.leftMouseUp, at: overPlayer))
    let tick = try #require(
        NSEvent.otherEvent(
            with: .periodic, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0))
    var sentMove = false
    var ticksLeft = 100
    var asTheRowLeft: CGFloat = 0
    window.track(supplying: {
        if !sentMove {
            sentMove = true
            return move
        }
        if paragraph.window != nil, scroll.contentView.bounds.minY > 0 {
            asTheRowLeft = scroll.contentView.bounds.minY
            paragraph.removeFromSuperview()
        }
        if paragraph.window == nil, scroll.contentView.bounds.minY > asTheRowLeft + 100 {
            return up
        }
        if ticksLeft == 0 { return up }
        ticksLeft -= 1
        return tick
    }) {
        paragraph.mouseDown(with: down)
    }

    #expect(paragraph.window == nil)
    #expect(asTheRowLeft > 0)
    // On past where it stopped as the row left.
    #expect(scroll.contentView.bounds.minY > asTheRowLeft + 100)
}
