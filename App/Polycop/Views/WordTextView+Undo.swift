// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

extension WordTextView {
    /// Edit > Undo and Redo, which the text view answers before its window,
    /// where they would look for an undo manager.
    @objc func undo(_ sender: Any?) { cursor?.undo?.undo() }
    @objc func redo(_ sender: Any?) { cursor?.undo?.redo() }

    /// Shows where an undo changed the text, with the cursor if the reader was
    /// in it, once that is here, in sight, and this view shows the text. Tried
    /// at each event that can make it so.
    func takeCursorToChange() {
        guard let destination = cursor?.destination, destination.position.paragraph == paragraph,
            string == destination.text, window != nil, !isHiddenOrHasHiddenAncestor
        else { return }
        cursor?.destination = nil
        let place = NSRange(location: destination.position.offset, length: 0)
        if destination.takesFocus { takeFocus(selecting: place) }
        scrollRangeToVisible(place)
    }

    /// Takes an accent waiting for its letter out of the text, where moving the
    /// focus or replacing the text would leave it or its width.
    func discardComposition() {
        guard hasMarkedText() else { return }
        inputContext?.discardMarkedText()
        setMarkedText(
            "", selectedRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeCursorToChange()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        takeCursorToChange()
    }
}
