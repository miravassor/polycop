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
/// them, with the page's selection and the responder that holds the focus
/// for it.
@MainActor
struct SelectionPage {
    nonisolated static let transcript = [
        Transcript.Paragraph(start: 0, text: "Bonjour à tous."),
        Transcript.Paragraph(start: 5000, text: "Le cours commence."),
        Transcript.Paragraph(start: 9000, text: "Une carte du pays."),
    ]

    let window: NSWindow
    let paragraphs: [WordTextView]
    let model: SelectionModel
    let selection: PageSelection
    let responder = SelectionResponder()

    init(_ type: NSWindow.Type = NSWindow.self) {
        window = type.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let model = SelectionModel()
        self.model = model
        selection = PageSelection { model.paragraphs }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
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
        for (index, view) in paragraphs.enumerated() { selection.register(view, as: index) }
        responder.selection = selection
        selection.responder = responder
        document.addSubview(responder)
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

    /// A press as the application sends it, so that its monitors see it
    /// before the window does. A release waits in the queue, so that a press
    /// reaching a paragraph ends AppKit's tracking at once; whatever is left
    /// of it is thrown away.
    func press(at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) {
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0)
        }
        if let release = event(.leftMouseUp) { NSApp.postEvent(release, atStart: false) }
        if let press = event(.leftMouseDown) { NSApp.sendEvent(press) }
        NSApp.discardEvents(matching: .leftMouseUp, before: nil)
    }

    /// A key as the keyboard sends it to the focus.
    func type(_ characters: String, code: UInt16) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
        if let event { window.firstResponder?.keyDown(with: event) }
    }
}
