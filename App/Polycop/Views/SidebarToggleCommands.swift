// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

extension FocusedValues {
    /// The window's sidebars, for the View menu.
    @Entry var windowLayout: WindowLayout?
    /// Whether the page in front has an inspector.
    @Entry var hasInspector: Bool?
}

/// Show and hide the library and the inspector in the View menu, with the
/// system's names and shortcuts, as the sidebars' buttons do. The app's own
/// rather than `SidebarCommands` and `InspectorCommands`, for the reason the
/// library's button gives: only the reader's own action changes their choice.
struct SidebarToggleCommands: Commands {
    @FocusedValue(\.windowLayout) private var layout
    @FocusedValue(\.hasInspector) private var hasInspector

    var body: some Commands {
        // Before the group, not in its place: it also holds Enter Full Screen.
        CommandGroup(before: .sidebar) {
            Button(layout?.isLibraryShown == true ? "Hide Sidebar" : "Show Sidebar") {
                layout?.toggleLibrary()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(layout?.hasRoomForSidebar != true)
            Button(
                layout?.isInspectorShown == true && hasInspector == true
                    ? "Hide Inspector" : "Show Inspector"
            ) {
                layout?.toggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.control, .command])
            .disabled(layout?.hasRoomForSidebar != true || hasInspector != true)
        }
    }
}
