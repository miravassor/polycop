// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A sidebar's button, after a flexible space in the toolbar of the view it
/// is declared on, named by what a press does, as its View menu command is.
/// Branched here rather than inside the toolbar, where an availability check
/// needs macOS 14.5.
struct SidebarButton: ViewModifier {
    let title: LocalizedStringKey
    let systemImage: String
    /// Whether the toolbar's glass shows behind it on macOS 26.
    let showsGlass: Bool
    let isEnabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.toolbar {
                ToolbarSpacer(.flexible)
                ToolbarItem { button }
                    .sharedBackgroundVisibility(showsGlass ? .automatic : .hidden)
            }
        } else {
            content.toolbar {
                Spacer()
                button
            }
        }
    }

    private var button: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .disabled(!isEnabled)
        .help(title)
    }
}

/// The library's button, where the system's own stands: at the trailing edge
/// of the library's part of the toolbar, and at the leading edge of the window
/// once the library is hidden. The app's own rather than the system's, which
/// reaches the column through AppKit: SwiftUI reports that back as it reports
/// the window's folds, so the reader's choice could not be told from them.
struct LibraryToggle: ViewModifier {
    let layout: WindowLayout

    func body(content: Content) -> some View {
        content
            .toolbar(removing: .sidebarToggle)
            .modifier(
                SidebarButton(
                    title: layout.isLibraryShown ? "Hide Sidebar" : "Show Sidebar",
                    systemImage: "sidebar.leading", showsGlass: true,
                    isEnabled: layout.canShowLibrary,
                    action: layout.toggleLibrary))
    }
}

/// The inspector's button, at the trailing edge of the toolbar above it, the
/// mirror of the library's button at the leading edge. On macOS 26 it has the
/// toolbar's glass only while the inspector is hidden: over the inspector's own
/// glass it has none. Each page declares it, rather than the inspector's
/// content, where its glass followed the inspector late, and tells the View
/// menu that the page has an inspector.
struct InspectorToggle: ViewModifier {
    let layout: WindowLayout

    func body(content: Content) -> some View {
        content
            .modifier(
                SidebarButton(
                    title: layout.isInspectorShown ? "Hide Inspector" : "Show Inspector",
                    systemImage: "sidebar.trailing", showsGlass: !layout.isInspectorShown,
                    isEnabled: layout.canShowInspector,
                    action: layout.toggleInspector)
            )
            .focusedSceneValue(\.hasInspector, true)
    }
}
