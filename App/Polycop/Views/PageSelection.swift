// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Text selected across paragraphs on a transcript's page. The page owns it,
/// not the text views: a paragraph it covers may have none, scrolled far away,
/// so each row is given its part to show. Text selected within one paragraph
/// stays that paragraph's own.
@Observable
final class PageSelection {
    private(set) var range: TranscriptSelection?
    /// Holds the focus for the selection once the drag ends: the paragraph it
    /// began in loses the focus when scrolling hides it.
    @ObservationIgnored weak var responder: SelectionResponder?

    /// Set only when it changes, since the page reads it to draw its rows and
    /// a drag reports the pointer at each move.
    func select(_ range: TranscriptSelection?) {
        if self.range != range { self.range = range }
    }

    /// Gives the focus to the page while text is selected across paragraphs.
    /// The paragraph that had it drops its own selection, as any paragraph
    /// left does, and draws its part as the others do.
    func hold() {
        guard range != nil, let responder, let window = responder.window else { return }
        window.makeFirstResponder(responder)
        // The reader holds a selection, not a cursor to bring back.
        WordTextView.lostCursor = false
    }

    /// Ends the selection, and the focus held for it.
    func end() {
        if let responder, let window = responder.window, window.firstResponder === responder {
            window.makeFirstResponder(nil)
        } else {
            select(nil)
        }
    }
}

/// Places the page's responder for a selection across paragraphs, and keeps
/// it given the text Copy reads.
struct SelectionHolder: NSViewRepresentable {
    let selection: PageSelection
    let paragraphs: [Transcript.Paragraph]

    func makeNSView(context: Context) -> SelectionResponder {
        SelectionResponder()
    }

    func updateNSView(_ view: SelectionResponder, context: Context) {
        view.selection = selection
        view.paragraphs = paragraphs
        selection.responder = view
    }
}

/// The focus while text is selected across paragraphs: Copy copies it, Escape
/// ends it, and so does the focus going anywhere else, a click in the text
/// among them. Typing, Delete, Cut and Paste find nothing here to act on, so
/// they change nothing: joining paragraphs would change their times.
final class SelectionResponder: NSView, NSUserInterfaceValidations {
    var selection: PageSelection?
    /// The transcript as the page shows it, for the text Copy writes.
    var paragraphs: [Transcript.Paragraph] = []

    override var acceptsFirstResponder: Bool { selection?.range != nil }

    /// Never reached with Tab: nothing here is selected with the keyboard.
    override var canBecomeKeyView: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resignFirstResponder() -> Bool {
        selection?.select(nil)
        return super.resignFirstResponder()
    }

    /// Escape comes as a cancel command; keys that would edit come as
    /// commands nothing here performs, or as text, which is refused.
    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func insertText(_ insertString: Any) {
        NSSound.beep()
    }

    override func cancelOperation(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }

    @objc func copy(_ sender: Any?) {
        copy(to: .general)
    }

    /// Writes the selected text to `pasteboard`; tests give one of their own.
    func copy(to pasteboard: NSPasteboard) {
        guard let range = selection?.range else { return }
        pasteboard.clearContents()
        pasteboard.setString(range.text(in: paragraphs), forType: .string)
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) && selection?.range != nil
    }
}
