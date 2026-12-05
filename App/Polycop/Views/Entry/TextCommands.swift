// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The text of the open transcript, as the commands on it reach it: its Find
/// and the field Find types in.
struct PageText {
    let find: TranscriptFind
    let isSearchFocused: FocusState<Bool>.Binding

    /// Shows the find bar, with its replace row when asked, and puts the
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

/// The shortcuts of the toolbar's Text menu, in the menu bar: a shortcut on an
/// item of a menu in the toolbar is never reached. Find goes in the Edit menu,
/// where the HIG's menu bar page places it, and the text size in the View menu,
/// beside Compare with Original, since it changes how the transcript shows and
/// not the text itself. Both act on the transcript shown, and wait for one.
struct TextCommands: Commands {
    let reading: ReadingSettings
    @FocusedValue(\.pageText) private var text

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Menu("Find") {
                Button("Find…") { text?.showFind(replacing: false) }
                    .keyboardShortcut("f")
                Button("Find and Replace…") { text?.showFind(replacing: true) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
            }
            .disabled(text == nil)
        }
        CommandGroup(after: .sidebar) {
            Button("Larger Text") { reading.changeTextSize(by: 1) }
                .keyboardShortcut("+")
                .disabled(text == nil || !reading.canChangeTextSize(by: 1))
            Button("Smaller Text") { reading.changeTextSize(by: -1) }
                .keyboardShortcut("-")
                .disabled(text == nil || !reading.canChangeTextSize(by: -1))
        }
    }
}
