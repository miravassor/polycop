// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// A plain text editor whose binding follows undo and redo, which it hears from
/// its undo manager. Not `TextEditor`: what is undone or redone there posts no
/// change of the text, so SwiftUI keeps the text from before.
struct PlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    /// What VoiceOver calls it.
    let label: String
    /// False in a form, whose row is the background.
    var drawsBackground = true

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, whose layout manager gives the height of the text.
        let view = NSTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        context.coordinator.view = view
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.font = .preferredFont(forTextStyle: .body)
        view.drawsBackground = drawsBackground
        if context.environment.autocorrectionDisabled {
            view.isAutomaticSpellingCorrectionEnabled = false
        }
        view.setAccessibilityLabel(label)
        view.autoresizingMask = .width
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        // Only a text given since: an accent waiting for its letter is in the
        // view and not yet in the binding.
        if text != context.coordinator.shown { context.coordinator.show(text) }
    }

    /// A form proposes no height: the editor is then as tall as its text, and
    /// the form scrolls.
    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context
    ) -> CGSize? {
        guard proposal.height == nil, let width = proposal.width, width > 0, width.isFinite,
            let view = scroll.documentView as? NSTextView,
            let container = view.textContainer, let manager = view.layoutManager
        else { return nil }
        // At the view's own width, which the container follows: a scroll bar may
        // take some of the proposed one, and a width set here would be undone as
        // the layout resizes the view, leaving no text measured.
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: manager.usedRect(for: container).height)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        weak var view: NSTextView?
        private let undo = UndoManager()
        /// The binding's text, as last sent or shown.
        private(set) var shown = ""

        init(text: Binding<String>) {
            self.text = text
            super.init()
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
            {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(report), name: name, object: undo)
            }
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            // Not amid an undo or a redo: a text refused then is replaced and
            // its undo forgotten, under the steps still to run.
            if !undo.isUndoing, !undo.isRedoing { report() }
        }

        /// Sets the binding, and shows at once what it then holds: after a
        /// refused save, the next key must go into the text given back.
        @objc private func report() {
            guard let view else { return }
            text.wrappedValue = view.string
            show(text.wrappedValue)
        }

        /// Shows a text that was not typed here. What there is to undo was typed
        /// in the text shown until now, and does not fit this one.
        func show(_ new: String) {
            shown = new
            guard let view, view.string != new else { return }
            view.breakUndoCoalescing()
            view.string = new
            undo.removeAllActions()
        }
    }
}

#Preview {
    @Previewable @State var text = "Descartes\nPascal"
    PlainTextEditor(text: $text, label: "Terms")
        .editorBorder()
        .padding()
}
