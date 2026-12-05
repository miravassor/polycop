// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

/// Find and the text size have their shortcuts on items of the menu bar,
/// which a key reaches, rather than on the toolbar's Text menu, where they did
/// nothing. With no transcript open, as in the test host, each waits for one.
@MainActor
@Test func findAndTheTextSizeHaveTheirShortcutsInTheMenuBar() throws {
    let menus = try #require(NSApp.mainMenu)
    let edit = try #require(menus.items.first { $0.title == "Edit" }?.submenu)
    let find = try #require(edit.items.first { $0.title == "Find" }?.submenu)
    let view = try #require(menus.items.first { $0.title == "View" }?.submenu)
    find.update()
    view.update()

    let findItem = try #require(find.items.first { $0.title == "Find…" })
    #expect(findItem.keyEquivalent == "f")
    #expect(findItem.keyEquivalentModifierMask == [.command])
    let replaceItem = try #require(find.items.first { $0.title == "Find and Replace…" })
    #expect(replaceItem.keyEquivalent == "f")
    #expect(replaceItem.keyEquivalentModifierMask == [.command, .option])
    #expect(!findItem.isEnabled && !replaceItem.isEnabled)
    let larger = try #require(view.items.first { $0.title == "Larger Text" })
    #expect(larger.keyEquivalent == "+")
    #expect(larger.keyEquivalentModifierMask == [.command])
    let smaller = try #require(view.items.first { $0.title == "Smaller Text" })
    #expect(smaller.keyEquivalent == "-")
    #expect(smaller.keyEquivalentModifierMask == [.command])
    #expect(!larger.isEnabled && !smaller.isEnabled)
    // The text size is a group of its own, apart from the toggles above it.
    let largerIndex = view.index(of: larger)
    #expect(largerIndex > 0 && view.items[largerIndex - 1].isSeparatorItem)
}
