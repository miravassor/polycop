// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// A window whose own event source answers AppKit's tracking loop directly,
/// keeping a drag test off `NSApp`'s shared event queue. `NSWindow`'s own
/// `nextEvent(matching:until:inMode:dequeue:)` forwards straight to `NSApp`
/// regardless of window, so a click on the test host's window or an event left
/// by another test would otherwise end another window's drag early.
@MainActor
class TrackingWindow: NSWindow {
    private var eventSource: (() -> NSEvent?)?

    override required init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
    }

    /// Runs `body` while AppKit's event tracking calls on this window ask
    /// `next` instead of `NSApp`'s shared queue. The handler clears on return
    /// so nothing outlives the drag.
    func track(
        supplying next: @escaping () -> NSEvent?,
        _ body: () -> Void
    ) {
        eventSource = next
        defer { eventSource = nil }
        body()
    }

    override func nextEvent(
        matching mask: NSEvent.EventTypeMask,
        until expiration: Date?,
        inMode mode: RunLoop.Mode,
        dequeue deqFlag: Bool
    ) -> NSEvent? {
        if deqFlag, mode == .eventTracking, let eventSource {
            return eventSource()
        }
        return super.nextEvent(matching: mask, until: expiration, inMode: mode, dequeue: deqFlag)
    }
}
