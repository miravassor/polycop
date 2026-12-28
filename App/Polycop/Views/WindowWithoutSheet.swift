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
            .background(SheetWatcher(layout: layout, hasSheet: $hasSheet))
    }
}

/// Menu commands that act on the main window, its library, its page or the
/// work it shows: dimmed, shortcuts included, while a sheet covers that
/// window. Apple's sheets page: on macOS a sheet "prevents people from
/// interacting with the parent view until they dismiss the sheet".
struct ForWindowWithoutSheet<Content: View>: View {
    @FocusedValue(\.windowWithoutSheet) private var layout
    @ViewBuilder let content: Content

    var body: some View {
        content.disabled(layout == nil)
    }
}

/// Whether a sheet is attached to the window it sits in, read from that
/// window whenever AppKit announces one beginning or ending there. A sheet
/// opened over a sheet is that sheet's, and the window's stays attached. It
/// also gives the layout that window. Not private, for its test.
struct SheetWatcher: NSViewRepresentable {
    let layout: WindowLayout
    @Binding var hasSheet: Bool

    func makeNSView(context: Context) -> Watcher { Watcher(layout: layout) }

    func updateNSView(_ view: Watcher, context: Context) {
        view.changed = { if hasSheet != $0 { hasSheet = $0 } }
    }

    static func dismantleNSView(_ view: Watcher, coordinator: ()) {
        view.stopWatching()
    }

    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []
        private let layout: WindowLayout

        init(layout: WindowLayout) {
            self.layout = layout
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard let window else { return }
            layout.window = window
            let center = NotificationCenter.default
            observers = [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification]
                .map { name in
                    center.addObserver(forName: name, object: window, queue: .main) {
                        [weak self] _ in
                        MainActor.assumeIsolated { self?.readSheet() }
                    }
                }
            readSheet()
        }

        func stopWatching() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        /// On the next turn: AppKit attaches a sheet after announcing it, and
        /// SwiftUI may still be updating its views when this one joins a window.
        private func readSheet() {
            Task { @MainActor [weak self] in
                guard let self, let window else { return }
                changed(window.attachedSheet != nil)
            }
        }
    }
}
