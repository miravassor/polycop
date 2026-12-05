// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

/// The window's commands wait for it to be in front. A sheet or an alert
/// takes the keys from the window, as another app in front takes them from
/// the test host: each of these items, enabled whatever the page shows, is
/// then dimmed, its shortcut with it.
@MainActor
@Test(
    .enabled("with no window in front, as in a test host behind another app") {
        await MainActor.run { NSApp.keyWindow == nil }
    })
func theWindowsCommandsWaitForItToBeInFront() throws {
    let menus = try #require(NSApp.mainMenu)
    // A submenu's own item stays enabled, as AppKit's do: its choices are dimmed.
    func item(_ path: [String]) throws -> NSMenuItem {
        var menu = menus
        var found: NSMenuItem?
        for title in path {
            menu.update()
            let next = try #require(menu.items.first { $0.title == title }, "\(path)")
            found = next
            menu = next.submenu ?? menu
        }
        return try #require(found)
    }
    for path in [
        ["File", "New Transcription"], ["File", "Add Recordings…"], ["File", "New Folder…"],
        ["Playback", "Play From Cursor"], ["View", "Sort By", "Name"],
    ] {
        #expect(try !item(path).isEnabled, "\(path.joined(separator: " > "))")
    }
}
