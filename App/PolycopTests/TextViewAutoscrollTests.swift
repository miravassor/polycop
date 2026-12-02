// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A drag held over the player, which floats over the foot of the page as a
/// content inset of its scroll view, goes on scrolling the page once the lazy
/// list takes the row the drag began in out of the window, as it does far out
/// of sight. The press goes through AppKit's own tracking, which scrolls at
/// its periodic events; the release comes once the page has gone on past where
/// it was as the row left, or after thirty seconds: other tests and the thread
/// sanitizer space those events out, so a distance in a fixed time would test
/// the load.
@MainActor
@Test func aDragGoesOnScrollingOnceItsRowLeavesTheWindow() throws {
    // Away from the screen's edges: AppKit's autoscroll reads the screen's
    // frame (-[NSView _autoscrollAmountForWindowPoint:], read on macOS 26).
    let window = NSWindow(
        contentRect: NSRect(x: 200, y: 300, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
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

    let press = paragraph.convert(NSPoint(x: 30, y: 8), to: nil)
    func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)
    }
    // Over the player, inside the window.
    let overPlayer = NSPoint(x: press.x, y: 10)
    if let move = event(.leftMouseDragged, at: overPlayer) { NSApp.postEvent(move, atStart: false) }
    var asTheRowLeft: CGFloat = 0
    TrackingTimer.run(after: 0.2) {
        asTheRowLeft = scroll.contentView.bounds.minY
        paragraph.removeFromSuperview()
    }
    let deadline = Date.now.addingTimeInterval(30)
    func releaseOnceScrolled() {
        guard scroll.contentView.bounds.minY > asTheRowLeft + 100 || Date.now > deadline else {
            return TrackingTimer.run(after: 0.05, releaseOnceScrolled)
        }
        if let up = event(.leftMouseUp, at: overPlayer) { NSApp.postEvent(up, atStart: false) }
    }
    TrackingTimer.run(after: 0.3, releaseOnceScrolled)
    paragraph.mouseDown(with: try #require(event(.leftMouseDown, at: press)))

    #expect(paragraph.window == nil)
    // On past where it stopped as the row left.
    #expect(scroll.contentView.bounds.minY > asTheRowLeft + 100)
}
