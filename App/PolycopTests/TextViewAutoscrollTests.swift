// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A drag held below the page goes on scrolling it once the lazy list takes
/// the row the drag began in out of the window, as it does far out of sight.
/// The press goes through AppKit's own tracking, which scrolls at its periodic
/// events; the release comes a second later.
@MainActor
@Test func aDragGoesOnScrollingOnceItsRowLeavesTheWindow() throws {
    // Away from the screen's edges, which AppKit's autoscroll also reads.
    let window = NSWindow(
        contentRect: NSRect(x: 200, y: 300, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 3000))
    window.contentView = scroll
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
    let below = NSPoint(x: press.x, y: -200)
    if let move = event(.leftMouseDragged, at: below) { NSApp.postEvent(move, atStart: false) }
    let leave = Timer(timeInterval: 0.2, repeats: false) { _ in
        MainActor.assumeIsolated { paragraph.removeFromSuperview() }
    }
    let release = Timer(timeInterval: 1.2, repeats: false) { _ in
        MainActor.assumeIsolated {
            if let up = event(.leftMouseUp, at: below) { NSApp.postEvent(up, atStart: false) }
        }
    }
    RunLoop.main.add(leave, forMode: .common)
    RunLoop.main.add(release, forMode: .common)
    paragraph.mouseDown(with: try #require(event(.leftMouseDown, at: press)))

    #expect(paragraph.window == nil)
    // Two screens and more, where it stopped as the row left.
    #expect(scroll.contentView.bounds.minY > 600)
}
