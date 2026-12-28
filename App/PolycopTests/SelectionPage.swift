// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

@testable import Polycop

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The transcript as the model holds it, which the page's selection reads.
@MainActor
final class SelectionModel {
    var paragraphs = SelectionPage.transcript
}

/// Three paragraphs of a page, top down, in a scroll view as the list has
/// them, with the page's selection, its cursor and the responder that holds
/// the focus for the selection.
@MainActor
struct SelectionPage {
    nonisolated static let transcript = [
        Transcript.Paragraph(start: 0, text: "Bonjour à tous."),
        Transcript.Paragraph(start: 5000, text: "Le cours commence."),
        Transcript.Paragraph(start: 9000, text: "Une carte du pays."),
    ]

    let window: TrackingWindow
    /// The page's scroll view, where the player floats over its foot.
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let paragraphs: [WordTextView]
    let model: SelectionModel
    let selection: PageSelection
    let cursor = ParagraphCursor()
    let responder = SelectionResponder()

    init(_ type: TrackingWindow.Type = TrackingWindow.self) {
        window = type.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let model = SelectionModel()
        self.model = model
        selection = PageSelection { model.paragraphs }
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scroll.documentView = document
        window.contentView = scroll
        paragraphs = Self.transcript.indices.map { index in
            let view = ParagraphEditor.makeTextView()
            view.frame = NSRect(x: 60, y: 40 + CGFloat(index) * 80, width: 300, height: 40)
            view.string = Self.transcript[index].text
            document.addSubview(view)
            return view
        }
        for (index, view) in paragraphs.enumerated() {
            selection.register(view, as: index)
            view.cursor = cursor
        }
        responder.selection = selection
        selection.responder = responder
        cursor.responder = responder
        document.addSubview(responder)
    }

    /// Covers the foot of the page as the floating player does: SwiftUI gives
    /// its height to the scroll view as a content inset.
    func floatPlayer(height: CGFloat) {
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: height, right: 0)
        scroll.tile()
    }

    /// A point `y` points down from the top of paragraph `index`, `x` from
    /// its left edge, in the window's coordinates.
    func point(in index: Int, x: CGFloat, y: CGFloat = 8) -> NSPoint {
        paragraphs[index].convert(NSPoint(x: x, y: y), to: nil)
    }

    /// The place AppKit gives a click at that point.
    func offset(in index: Int, x: CGFloat) -> Int {
        paragraphs[index].characterIndexForInsertion(at: NSPoint(x: x, y: 8))
    }

    /// Selects from the eighth character of the first paragraph to the
    /// fourth of the last, and gives the page the focus for it.
    func selectAcross() -> TranscriptSelection {
        let selected = TranscriptSelection(
            anchor: .init(paragraph: 0, offset: 8), head: .init(paragraph: 2, offset: 3))
        selection.select(selected)
        selection.hold()
        return selected
    }

    /// Where character `index` of paragraph `paragraph` begins, from its
    /// left edge.
    func x(of index: Int, in paragraph: Int) -> CGFloat {
        let view = paragraphs[paragraph]
        guard let manager = view.layoutManager, let container = view.textContainer else {
            return 0
        }
        let glyphs = manager.glyphRange(
            forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        return manager.boundingRect(forGlyphRange: glyphs, in: container).minX
    }

    /// A press in `view` at `point`, the last of `clicks`, tracked by AppKit
    /// through three moves and a release fed straight to this window, off the
    /// application's shared event queue. The view reads the pointer the test
    /// gives it.
    func track(in view: WordTextView, at point: NSPoint, clicks: Int) {
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)
        }
        let moves = (1...3).compactMap { step in
            event(
                .leftMouseDragged,
                at: NSPoint(x: point.x + CGFloat(step) * 15, y: point.y - CGFloat(step) * 30))
        }
        guard let press = event(.leftMouseDown, at: point),
            let release = event(.leftMouseUp, at: point)
        else { return }
        var index = 0
        window.track(supplying: {
            guard index < moves.count else { return release }
            defer { index += 1 }
            return moves[index]
        }) {
            view.mouseDown(with: press)
        }
    }

    /// A press in this page's window, as the application sends it.
    func press(at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) {
        PolycopTests.press(at: point, modifiers: modifiers, in: window)
    }

    /// A key as the keyboard sends it to the focus of this page's window.
    func type(_ characters: String, code: UInt16) {
        PolycopTests.type(characters, code: code, in: window)
    }
}

/// A press in `window` as the application sends it, so that its monitors see
/// it before the window does. The window answers any tracking call with the
/// release, off `NSApp`'s shared queue, so a press reaching a paragraph ends
/// AppKit's tracking at once.
@MainActor
func press(at point: NSPoint, modifiers: NSEvent.ModifierFlags = [], in window: TrackingWindow) {
    func event(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0)
    }
    guard let press = event(.leftMouseDown), let release = event(.leftMouseUp) else { return }
    window.track(supplying: { release }) {
        NSApp.sendEvent(press)
    }
}

/// A key as the keyboard sends it to the focus of `window`.
@MainActor
func type(_ characters: String, code: UInt16, in window: NSWindow) {
    let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
    if let event { window.firstResponder?.keyDown(with: event) }
}
