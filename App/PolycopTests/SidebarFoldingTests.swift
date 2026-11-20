// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

/// The app's window on a library of its own, with its settings in memory:
/// what the reader sees, drawn by the app's own views rather than a copy of
/// their bindings.
@MainActor
private final class AppWindow {
    let model: AppModel
    let window: NSWindow
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init(width: CGFloat) {
        let defaults = MemoryDefaults()
        model = AppModel(
            history: root.appending(path: "History"),
            glossaries: root.appending(path: "Glossaries"),
            models: root.appending(path: "Models"), playbackCopies: root.appending(path: "Copies"),
            defaults: defaults)
        window = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: width, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // As `PolycopApp` asks of its window.
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden
        window.contentView = NSHostingView(
            rootView: ContentView(model: model).defaultAppStorage(defaults))
        window.orderFront(nil)
    }

    func close() async {
        window.close()
        await model.shutDown()
        try? FileManager.default.removeItem(at: root)
    }

    /// Polls, with a bound, until `condition` holds.
    func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}

@MainActor
@Test func theLibraryButtonAndTheViewMenuAreTheApps() async {
    let app = AppWindow(width: 1440)
    await app.waitUntil { !(app.window.toolbar?.items.isEmpty ?? true) }

    let items = app.window.toolbar?.items ?? []
    let systemToggle = "com.apple.SwiftUI.navigationSplitView.toggleSidebar"
    #expect(!items.contains { $0.itemIdentifier.rawValue == systemToggle })
    #expect(items.contains { $0.label == "Hide Sidebar" && $0.toolTip == "Hide Sidebar" })
    #expect(items.contains { $0.label == "Hide Inspector" && $0.toolTip == "Hide Inspector" })

    // The View menu's commands keep the system's names and shortcuts, but no
    // longer reach the columns through AppKit's own action.
    let view = NSApp.mainMenu?.items.first { $0.title == "View" }?.submenu
    let sidebar = view?.items.first { $0.title.hasSuffix("Sidebar") }
    let inspector = view?.items.first { $0.title.hasSuffix("Inspector") }
    #expect(sidebar?.keyEquivalent == "s")
    #expect(sidebar?.keyEquivalentModifierMask == [.control, .command])
    #expect(sidebar?.action != #selector(NSSplitViewController.toggleSidebar(_:)))
    #expect(inspector?.keyEquivalent == "i")
    #expect(inspector?.keyEquivalentModifierMask == [.control, .command])
    await app.close()
}
