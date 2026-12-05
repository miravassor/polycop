// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

extension FocusedValues {
    /// The main window's sidebars, set only while that window is key: a sheet,
    /// an alert or another window in front of it takes this away.
    @Entry var windowInFront: WindowLayout?
}

/// Publishes the window as the target of menu commands while it appears
/// active, which on macOS is while it is key. A sheet is part of the scene, so
/// the page's focused scene values outlive it; this one does not.
struct PublishesWindowInFront: ViewModifier {
    let layout: WindowLayout
    // Read here rather than by the window's view, whose body would otherwise
    // run again whenever another window takes the keys.
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.focusedSceneValue(\.windowInFront, appearsActive ? layout : nil)
    }
}

/// Menu commands that act on the main window, its library, its page or the
/// work it shows: dimmed, shortcuts included, unless that window is in front.
/// Apple's sheets page: a sheet "prevents people from interacting with the
/// parent view until they dismiss the sheet". AppKit's own items wait for the
/// key window's responders; SwiftUI's commands do not.
struct ForWindowInFront<Content: View>: View {
    @FocusedValue(\.windowInFront) private var window
    @ViewBuilder let content: Content

    var body: some View {
        content.disabled(window == nil)
    }
}
