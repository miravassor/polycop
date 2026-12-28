// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// Edit > Undo and Redo on the open transcript, for the views of its page that
/// can have the focus: a paragraph and a selection across paragraphs. The
/// model holds the history, since a paragraph's text view goes away with its
/// row.
struct TranscriptUndo {
    let model: AppModel
    let id: Entry.ID

    func undo() { model.undo(id) }
    func redo() { model.redo(id) }

    /// Whether `item`, Undo or Redo, has something to step over, which its
    /// title then names, as the system's does
    /// (https://developer.apple.com/design/human-interface-guidelines/undo-and-redo).
    func validate(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let isRedo = item.action == #selector(WordTextView.redo(_:))
        let kind = model.nextCorrection(of: id, isRedo ? \.toRedo : \.toUndo)
        (item as? NSMenuItem)?.title =
            switch (isRedo, kind) {
            case (false, nil): String(localized: "Undo")
            case (false, .typing): String(localized: "Undo Typing")
            case (false, .replacement): String(localized: "Undo Replace")
            case (false, .revert): String(localized: "Undo Revert to Original")
            case (true, nil): String(localized: "Redo")
            case (true, .typing): String(localized: "Redo Typing")
            case (true, .replacement): String(localized: "Redo Replace")
            case (true, .revert): String(localized: "Redo Revert to Original")
            }
        return kind != nil
    }
}
