// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

// Edit > Undo while the page scrolls: to a change out of sight, away from the
// paragraph edited, or with the shortcut held.

/// Waits, with a bound, until the page no longer scrolls: several looks in a
/// row find it at the same place, since an animation may stall for one.
@MainActor
private func stillPage(_ page: HostedPage) async throws -> Bool {
    let clip = try #require(page.textViews.first?.enclosingScrollView?.contentView)
    var (last, looks) = (CGFloat.nan, 0)
    return try await waited {
        looks = clip.bounds.minY == last ? looks + 1 : 0
        last = clip.bounds.minY
        return looks >= 4
    }
}

// What they ask of the page exists in Debug builds alone (`Redraws`).
#if DEBUG
    /// A page of 150 paragraphs with a correction at its top and the cursor
    /// far below, the row of the correction gone.
    @MainActor
    private func withCorrectionOutOfSight(
        _ body: (HostedPage) async throws -> Void
    ) async throws {
        try await withHostedPage(lessonToUndo(of: 150)) { page in
            try await page.open()
            let watch = focusTrace(of: page.window)
            defer { watch.invalidate() }
            try page.type(" fin", inParagraph: 0)
            page.handOver()
            #expect(try await waited { page.shown.first == page.held?.first })
            try await go(to: 120, on: page)
            page.window.makeFirstResponder(try page.textView(of: 120))
            try await body(page)
        }
    }

    /// Prints what takes the focus of `window`, and from where.
    @MainActor
    private func focusTrace(of window: NSWindow) -> NSKeyValueObservation {
        window.observe(\.firstResponder) { window, _ in
            MainActor.assumeIsolated {
                let holder = window.firstResponder.map { String(describing: type(of: $0)) }
                let calls = Thread.callStackSymbols
                    .filter { !$0.contains("KeyValue") && !$0.contains("assumeIsolated") }
                    .map { $0.split(separator: " ").dropFirst(3).prefix(2).joined(separator: " ") }
                print("FOCUS \(holder ?? "none") <", calls.prefix(18).joined(separator: " < "))
            }
        }
    }

    /// Brings a paragraph into view, as a step of Find does.
    @MainActor
    private func go(to paragraph: Int, on page: HostedPage) async throws {
        let navigation = try #require(Redraws.navigation(of: page.model))
        navigation.jump(paragraph, false)
        let text = try #require(page.held?[paragraph])
        #expect(try await waited { page.shown.contains(text) })
        #expect(try await stillPage(page))
    }

    /// Whether the cursor comes to the end of the paragraph at `index`, in
    /// sight on a page that has stopped.
    @MainActor
    private func cursorArrives(atTheEndOf index: Int, on page: HostedPage) async throws -> Bool {
        let text = try #require(page.held?[index])
        guard
            try await waited(for: { (page.window.firstResponder as? WordTextView)?.string == text }
            ),
            try await stillPage(page)
        else { return false }
        let view = try #require(page.window.firstResponder as? WordTextView)
        return view.string == text && !view.visibleRect.isEmpty
            && view.selectedRange() == NSRange(location: (text as NSString).length, length: 0)
    }

    /// An undo far from what the page shows brings its paragraph into view, with
    /// the cursor, whose row was gone from the page.
    @MainActor
    @Test func anUndoOutOfSightBringsItsParagraphIntoView() async throws {
        try await withCorrectionOutOfSight { page in
            #expect(press(undo, on: page) == "Undo Typing")
            let arrives = try await cursorArrives(atTheEndOf: 0, on: page)
            #expect(arrives)
        }
    }

    /// Playback reaching another word, which moves the cursor along, does not
    /// take it from an undo on its way to a row out of sight.
    @MainActor
    @Test func playbackLeavesTheCursorToAnUndoOnItsWay() async throws {
        try await withCorrectionOutOfSight { page in
            let heard = try page.textView(of: 121)
            #expect(press(undo, on: page) == "Undo Typing")
            heard.follow(NSRange(location: 0, length: 10))
            let arrives = try await cursorArrives(atTheEndOf: 0, on: page)
            #expect(arrives)
        }
    }

    /// Scrolled away from the paragraph being edited, whose row hides, the
    /// reader still has undo, and the cursor comes back with it.
    @MainActor
    @Test func undoWorksOnceTheParagraphEditedIsOutOfSight() async throws {
        try await withCorrectionOutOfSight { page in
            try await go(to: 60, on: page)
            try #require(!(page.window.firstResponder is WordTextView))
            print(
                "FOCUS at the press:", page.window.firstResponder as Any,
                "can undo:", page.model.canUndo(page.id), "key:", page.window.isKeyWindow,
                "first rows:", page.shown.prefix(2))
            #expect(press(undo, on: page) == "Undo Typing")
            let arrives = try await cursorArrives(atTheEndOf: 0, on: page)
            #expect(arrives)
        }
    }

    /// Escape once the paragraph edited is out of sight leaves the text as it
    /// does in sight: undo does not bring the cursor back.
    @MainActor
    @Test func escapeLeavesAParagraphOutOfSight() async throws {
        try await withCorrectionOutOfSight { page in
            try await go(to: 60, on: page)
            let holder = try #require(page.window.firstResponder as? SelectionResponder)
            type("\u{1b}", code: 53, in: page.window)
            #expect(press(undo, on: page) == "Undo Typing")
            #expect(try await waited { page.shown.first == page.held?.first })
            await turns(4)
            #expect(page.window.firstResponder === holder)
        }
    }

    /// The original's row scrolled away leaves undo in reach too, for a reader
    /// who was not in the text.
    @MainActor
    @Test func undoWorksOnceTheOriginalReadIsOutOfSight() async throws {
        try await withCorrectionOutOfSight { page in
            page.model.reading.isComparing = true
            #expect(try await waited { page.textViews.contains { !$0.isEditable } })
            page.window.makeFirstResponder(page.textViews.first { !$0.isEditable })
            try await go(to: 40, on: page)
            let holder = page.window.firstResponder
            #expect(press(undo, on: page) == "Undo Typing")
            #expect(try await waited { page.shown.first == page.held?.first })
            await turns(4)
            #expect(page.window.firstResponder === holder)
        }
    }

    /// A page the reader leaves is freed, with its paragraphs and words.
    @MainActor
    @Test func aPageLeftIsFreed() async throws {
        try await withHostedPage(lessonToUndo()) { page in
            try await page.open()
            weak let navigation = Redraws.navigation(of: page.model)
            weak let selection = try page.textView(of: 0).pageSelection
            try #require(navigation != nil && selection != nil)
            page.model.pane = .new
            #expect(try await waited { page.textViews.isEmpty })
            #expect(try await waited { navigation == nil && selection == nil })
            #expect(page.model.showStep.isEmpty)
        }
    }

    /// Command-Z held: each press takes a correction back, while the page
    /// scrolls to the ones before, and the cursor ends at the last.
    @MainActor
    @Test func everyPressOfAHeldUndoCounts() async throws {
        try await withCorrectionOutOfSight { page in
            let before = try #require(page.held)
            for step in 0..<40 {
                let paragraph = step.isMultiple(of: 2) ? 121 : 0
                page.model.edit(
                    page.id, paragraphAt: paragraph, text: before[paragraph] + " \(step)")
            }
            #expect(try await waited { page.shown.contains(before[121] + " 38") })
            var pressed = 0
            for _ in 0..<38 {
                if press(undo, on: page) != nil { pressed += 1 }
                turnOnce()
                await turns(1)
            }
            // The last two wait in the queue: both come before the page draws.
            let isBack = try await cursorArrives(atTheEndOf: 121, on: page)
            #expect(isBack)
            for _ in 0..<2 where press(undo, on: page) != nil { pressed += 1 }
            #expect(pressed == 40)
            #expect(page.held == before)
            let arrives = try await cursorArrives(atTheEndOf: 121, on: page)
            #expect(arrives)
        }
    }

    /// One pass of the run loop that does not wait, as between two keys.
    @MainActor
    private func turnOnce() { RunLoop.main.run(mode: .default, before: Date()) }
#endif
