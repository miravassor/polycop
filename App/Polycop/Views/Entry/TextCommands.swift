// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The text of the open transcript, as the commands on it reach it: its Find
/// and the field Find types in.
struct PageText {
    let find: TranscriptFind
    let isSearchFocused: FocusState<Bool>.Binding

    /// Shows the find bar, adding its replace row when asked, and puts the
    /// cursor in its field, even when the bar was already shown.
    func showFind(replacing: Bool) {
        find.isShown = true
        if replacing { find.isReplacing = true }
        isSearchFocused.wrappedValue = true
    }
}

extension FocusedValues {
    /// The open transcript's text, nil while the page shows none.
    @Entry var pageText: PageText?
}

/// Find and the text size, with their shortcuts, in the menu bar. Set on the
/// items of the toolbar's Text menu, these shortcuts did nothing on macOS 27,
/// although `keyboardShortcut(_:modifiers:)` says a shortcut works while its
/// control is in the frontmost window. Find goes in the Edit menu, where the
/// HIG's menu bar page places it, and the text size in the View menu, beside
/// Compare with Original, since it changes how the transcript shows and not
/// the text itself. Both act on the transcript shown, and wait for one. Find
/// Next and Find Previous keep their shortcuts on the find bar's buttons,
/// which are in the window whenever a step applies.
struct TextCommands: Commands {
    let reading: ReadingSettings
    @FocusedValue(\.pageText) private var text

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            ForWindowWithoutSheet {
                Menu("Find") {
                    Button("Find…") { text?.showFind(replacing: false) }
                        .keyboardShortcut("f")
                    Button("Find and Replace…") { text?.showFind(replacing: true) }
                        .keyboardShortcut("f", modifiers: [.command, .option])
                }
                .disabled(text == nil)
            }
        }
        CommandGroup(after: .sidebar) {
            ForWindowWithoutSheet {
                Divider()
                Button("Larger Text") { reading.changeTextSize(by: 1) }
                    .keyboardShortcut("+")
                    .disabled(text == nil || !reading.canChangeTextSize(by: 1))
                Button("Smaller Text") { reading.changeTextSize(by: -1) }
                    .keyboardShortcut("-")
                    .disabled(text == nil || !reading.canChangeTextSize(by: -1))
            }
        }
    }
}
