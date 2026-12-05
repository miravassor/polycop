// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

extension FocusedValues {
    /// The main window's sidebars, set only while no sheet is attached to that
    /// window. On macOS an alert and a confirmation dialog are sheets too.
    @Entry var windowWithoutSheet: WindowLayout?
}

/// Publishes the window as the target of menu commands unless a sheet covers
/// it. A sheet is part of the window's scene, so the page's focused scene
/// values outlive it; this one does not.
struct PublishesWindowWithoutSheet: ViewModifier {
    let layout: WindowLayout
    // Kept here rather than by the window's view, whose body would otherwise
    // run again at each sheet.
    @State private var hasSheet = false

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.windowWithoutSheet, hasSheet ? nil : layout)
            .background(SheetWatcher(hasSheet: $hasSheet))
    }
}

/// Menu commands that act on the main window, its library, its page or the
/// work it shows: dimmed, shortcuts included, while a sheet covers that
/// window. Apple's sheets page: on macOS a sheet "prevents people from
/// interacting with the parent view until they dismiss the sheet". A panel
/// run app-modal, as Export's save panel, already dims these, as AppKit dims
/// the app's commands for a modal session.
struct ForWindowWithoutSheet<Content: View>: View {
    @FocusedValue(\.windowWithoutSheet) private var layout
    @ViewBuilder let content: Content

    var body: some View {
        content.disabled(layout == nil)
    }
}

/// Follows the sheets of the window it sits in, as AppKit announces them on
/// that window: before one shows and after it ends. A sheet opened over a
/// sheet is announced on that sheet, and the window's stays attached. Not
/// private, for its test.
struct SheetWatcher: NSViewRepresentable {
    @Binding var hasSheet: Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.changed = { hasSheet = $0 }
    }

    static func dismantleNSView(_ view: Watcher, coordinator: ()) {
        view.stopWatching()
    }

    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard let window else { return }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(
                    forName: NSWindow.willBeginSheetNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.changed(true) }
                },
                center.addObserver(
                    forName: NSWindow.didEndSheetNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.changed(false) }
                },
            ]
        }

        func stopWatching() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }
    }
}
