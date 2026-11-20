// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
import os

@testable import Polycop

/// The app's window on a library of its own, with its settings in memory:
/// what the reader sees, drawn by the app's own views rather than a copy of
/// their bindings.
@MainActor
final class AppWindow {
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

    /// Whether AppKit's own columns show the library and the inspector as
    /// asked: what the reader sees, whatever the layout says.
    func shows(library: Bool, inspector: Bool) -> Bool {
        guard let root = window.contentView else { return false }
        let (sidebar, page) = WindowResetCoordinator.splitControllers(in: root)
        guard let libraryItem = sidebar?.splitViewItems.first else { return false }
        let inspectorCollapsed = page?.splitViewItems.last?.isCollapsed ?? true
        return libraryItem.isCollapsed == !library && inspectorCollapsed == !inspector
    }

    func setWidth(_ width: CGFloat) {
        var frame = window.frame
        frame.size.width = width
        window.setFrame(frame, display: true, animate: false)
    }
}

/// A resize of the window: the widths it passes through, and how long each
/// is held.
enum Resize: String, CaseIterable, Sendable {
    /// A reader's drag down to half a small screen and back, a turn of the
    /// run loop for each width.
    case slow
    /// Across the width both sidebars need and back, 16 ms each way.
    case quick
    /// Back and forth around that width, 16 ms each.
    case wiggle
    /// Across and back twice within one turn, as a frame animation can.
    case doubleCrossingInOneTurn
    /// To half a screen and back, as tiling does.
    case tile

    enum Hold {
        case none, turn, milliseconds(Int)
    }

    var steps: [(width: CGFloat, hold: Hold)] {
        switch self {
        case .slow:
            let down = stride(from: 1440.0, through: 700, by: -20)
            let up = stride(from: 700.0, through: 1440, by: 20)
            return (Array(down) + Array(up)).map { ($0, .turn) }
        case .quick:
            return [(1150, .milliseconds(16)), (1440, .milliseconds(16))]
        case .wiggle:
            let pairs = Array(repeating: [1200.0, 1250], count: 6).joined()
            return pairs.map { ($0, .milliseconds(16)) } + [(1440, .none)]
        case .doubleCrossingInOneTurn:
            return [1300.0, 1150, 1300, 1150, 1300].map { ($0, .none) }
        case .tile:
            return [(735, .milliseconds(100)), (1440, .none)]
        }
    }
}

@MainActor
private func nextTurn() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}

/// Whether the reader's stored choices change from now on: any write counts,
/// a fold that changes them for a moment included.
@MainActor
private func watchChoices(of layout: WindowLayout) -> OSAllocatedUnfairLock<Bool> {
    let changed = OSAllocatedUnfairLock(initialState: false)
    withObservationTracking {
        _ = (layout.showsLibrary, layout.showsInspector)
    } onChange: {
        changed.withLock { $0 = true }
    }
    return changed
}

/// The sidebars fold when the window has no room for them and come back when
/// it has, however fast it is resized, and the reader's choice stays theirs:
/// SwiftUI's late report of a fold once stored a sidebar as hidden, or set the
/// two flipping each other endlessly.
@MainActor
@Test(arguments: Resize.allCases)
func foldedSidebarsComeBackAndTheChoiceStays(_ resize: Resize) async {
    let app = AppWindow(width: 1440)
    let layout = app.model.layout
    await app.waitUntil { app.shows(library: true, inspector: true) }
    let changed = watchChoices(of: layout)

    for (width, hold) in resize.steps {
        app.setWidth(width)
        switch hold {
        case .none: break
        case .turn: await nextTurn()
        case .milliseconds(let pause): try? await Task.sleep(for: .milliseconds(pause))
        }
    }
    await app.waitUntil { app.shows(library: true, inspector: true) }
    for _ in 0..<20 { await nextTurn() }

    #expect(app.shows(library: true, inspector: true))
    #expect(!changed.withLock { $0 })
    #expect(layout.showsLibrary)
    #expect(layout.showsInspector)
    await app.close()
}

/// What does not fit beside the page folds, the inspector first, without
/// changing the reader's choice.
@MainActor
@Test func theSidebarsFoldWhereTheyDoNotFit() async {
    let app = AppWindow(width: 1440)
    let layout = app.model.layout
    await app.waitUntil { app.shows(library: true, inspector: true) }
    let changed = watchChoices(of: layout)

    app.setWidth(1000)
    await app.waitUntil { app.shows(library: true, inspector: false) }
    #expect(app.shows(library: true, inspector: false))
    app.setWidth(700)
    await app.waitUntil { app.shows(library: false, inspector: false) }
    #expect(app.shows(library: false, inspector: false))
    app.setWidth(1440)
    await app.waitUntil { app.shows(library: true, inspector: true) }
    #expect(app.shows(library: true, inspector: true))
    #expect(!changed.withLock { $0 })
    await app.close()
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
