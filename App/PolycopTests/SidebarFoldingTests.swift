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

    /// Polls, with a bound, until `condition` has held for ten polls in a
    /// row: a column closing as it slides passes through what is asked before
    /// it ends somewhere else.
    func waitUntilSettled(_ condition: () -> Bool) async {
        var held = 0
        for _ in 0..<150 where held < 10 {
            held = condition() ? held + 1 : 0
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    /// Whether AppKit's columns show what the layout decides.
    var isInStep: Bool {
        let layout = model.layout
        return shows(library: layout.isLibraryShown, inspector: layout.isInspectorShown)
    }

    /// Whether AppKit's own columns show the library and the inspector as
    /// asked: what the reader sees, whatever the layout says.
    func shows(library: Bool, inspector: Bool) -> Bool {
        guard let root = window.contentView else { return false }
        let (sidebar, page) = splitControllers(in: root)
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

/// The split view controllers SwiftUI draws the library and the inspector
/// with, found by their items' behaviour: what the reader sees, whatever the
/// layout says.
@MainActor
func splitControllers(
    in root: NSView
) -> (sidebar: NSSplitViewController?, inspector: NSSplitViewController?) {
    var sidebar: NSSplitViewController?
    var inspector: NSSplitViewController?
    func walk(_ view: NSView) {
        if let controller = (view as? NSSplitView)?.delegate as? NSSplitViewController {
            if controller.splitViewItems.first?.behavior == .sidebar { sidebar = controller }
            if controller.splitViewItems.last?.behavior == .inspector { inspector = controller }
        }
        view.subviews.forEach(walk)
    }
    walk(root)
    return (sidebar, inspector)
}

/// A resize of the window: the widths it passes through, and how long each
/// is held.
enum Resize: String, CaseIterable, Sendable {
    /// Across the width both sidebars need and back, 16 ms each way.
    case quick
    /// Across and back twice within one turn, as a frame animation can.
    case doubleCrossingInOneTurn
    /// To half a screen and back, as tiling does.
    case tile

    enum Hold {
        case none, milliseconds(Int)
    }

    var steps: [(width: CGFloat, hold: Hold)] {
        switch self {
        case .quick:
            return [(1150, .milliseconds(16)), (1440, .milliseconds(16))]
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
        if case .milliseconds(let pause) = hold {
            try? await Task.sleep(for: .milliseconds(pause))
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

/// A second press of the inspector's button soon after the first counts: once
/// it slid, AppKit ignored the next change to the inspector for about a
/// quarter of a second. The library's own came back by itself.
@MainActor
@Test(arguments: [true, false])
func aSecondPressSoonAfterTheFirstCounts(startsShown: Bool) async {
    let app = AppWindow(width: 1440)
    let layout = app.model.layout
    await app.waitUntil { app.shows(library: true, inspector: true) }
    if !startsShown {
        layout.toggleInspector()
        await app.waitUntilSettled { app.isInStep }
    }
    layout.toggleInspector()
    try? await Task.sleep(for: .milliseconds(80))
    layout.toggleInspector()
    await app.waitUntilSettled { app.shows(library: true, inspector: startsShown) }

    #expect(app.shows(library: true, inspector: startsShown))
    #expect(app.isInStep)
    await app.close()
}

/// A fold soon after the reader shows the inspector still folds it: AppKit
/// left it showing, and the page narrower than its own minimum.
@MainActor
@Test func aFoldSoonAfterShowingTheInspectorFoldsIt() async {
    let app = AppWindow(width: 1440)
    let layout = app.model.layout
    await app.waitUntil { app.shows(library: true, inspector: true) }
    layout.toggleInspector()
    await app.waitUntilSettled { app.shows(library: true, inspector: false) }

    layout.toggleInspector()
    try? await Task.sleep(for: .milliseconds(60))
    app.setWidth(1150)
    await app.waitUntilSettled { app.shows(library: true, inspector: false) }

    #expect(app.shows(library: true, inspector: false))
    #expect(app.isInStep)
    #expect(layout.showsInspector)
    await app.close()
}

/// The inspector's divider cannot shut it: SwiftUI would not open it again,
/// and its button would say Hide Inspector over nothing.
@MainActor
@Test func theInspectorsDividerCannotShutIt() async throws {
    let app = AppWindow(width: 1440)
    await app.waitUntilSettled { app.shows(library: true, inspector: true) }
    let root = try #require(app.window.contentView)
    let page = try #require(splitControllers(in: root).inspector)
    let divider = page.splitViewItems.count - 2
    page.splitView.setPosition(page.splitView.bounds.width, ofDividerAt: divider)
    await app.waitUntilSettled { app.shows(library: true, inspector: true) }

    #expect(app.shows(library: true, inspector: true))
    #expect(app.isInStep)
    await app.close()
}

/// A drag of a sidebar's divider stores that sidebar's width alone: each
/// keeps its own. Moved as a drag moves it, the reader's pointer aside.
@MainActor
@Test func aDividerDragStoresOnlyItsSidebarsWidth() async throws {
    let app = AppWindow(width: 1440)
    let layout = app.model.layout
    await app.waitUntilSettled { app.shows(library: true, inspector: true) }
    let root = try #require(app.window.contentView)
    let (sidebar, page) = splitControllers(in: root)
    let library = try #require(sidebar)
    let inspector = try #require(page)

    library.splitView.setPosition(420, ofDividerAt: 0)
    await app.waitUntil { abs(layout.libraryWidth - 420) <= 1 }
    #expect(abs(layout.libraryWidth - 420) <= 1)
    #expect(layout.inspectorWidth == Double(EntryView.idealInspectorWidth))

    let divider = inspector.splitViewItems.count - 2
    inspector.splitView.setPosition(inspector.splitView.bounds.width - 400, ofDividerAt: divider)
    await app.waitUntil { abs(layout.inspectorWidth - 400) <= 1 }
    #expect(abs(layout.inspectorWidth - 400) <= 1)
    #expect(abs(layout.libraryWidth - 420) <= 1)
    await app.close()
}

/// At half a 1470 point screen the reader opens the library, narrower, beside
/// the page at its narrowest. A resize while the window holds it narrower
/// stores nothing, nor does the end of the hold, which SwiftUI leaves the
/// column narrow after: its own width is the one the next launch opens.
@MainActor
@Test func theLibraryOpensAtHalfAScreen() async throws {
    let app = AppWindow(width: 735)
    let layout = app.model.layout
    let ownWidth = Double(ContentView.idealLibraryWidth)
    await app.waitUntilSettled { app.shows(library: false, inspector: false) }
    layout.toggleLibrary()
    await app.waitUntilSettled { app.shows(library: true, inspector: false) }
    #expect(app.shows(library: true, inspector: false))
    let root = try #require(app.window.contentView)
    let library = try #require(splitControllers(in: root).sidebar?.splitViewItems.first)
    let narrow = library.viewController.view.frame.width
    #expect(narrow >= ContentView.libraryWidths.lowerBound)
    #expect(narrow + ContentView.libraryInset + ContentView.pageMinimumWidth <= 735)

    app.setWidth(734)
    await app.waitUntilSettled { app.shows(library: true, inspector: false) }
    app.setWidth(1000)
    await app.waitUntilSettled { app.shows(library: true, inspector: false) }
    #expect(library.viewController.view.frame.width < CGFloat(ownWidth))
    #expect(layout.libraryWidth == ownWidth)
    await app.close()
}

/// A window that opens too narrow for its sidebars leaves the page its room
/// from its first frame, the inspector folded. SwiftUI draws a split view's
/// sidebar on its first frame even when told to hide it, and hides it at its
/// next update: the library may show for that frame, beside the page.
@MainActor
@Test func aNarrowWindowOpensWithItsSidebarsFolded() async throws {
    let app = AppWindow(width: 735)
    app.window.displayIfNeeded()
    let root = try #require(app.window.contentView)
    let (sidebar, page) = splitControllers(in: root)
    func width(_ item: NSSplitViewItem?) -> CGFloat {
        item.map { $0.isCollapsed ? 0 : $0.viewController.view.frame.width } ?? 0
    }
    let library = width(sidebar?.splitViewItems.first)
    let inspector = width(page?.splitViewItems.last)
    #expect(inspector == 0)
    #expect(library + ContentView.libraryInset + inspector + ContentView.pageMinimumWidth <= 735)
    await app.waitUntilSettled { app.shows(library: false, inspector: false) }
    #expect(app.shows(library: false, inspector: false))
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
@Test func theLibraryButtonAndTheViewMenuAreTheApps() async throws {
    // The View menu's commands keep the system's names and shortcuts, but no
    // longer reach the columns through AppKit's own action. Read before the
    // window opens, so that a missing item leaves no window behind.
    let view = try #require(NSApp.mainMenu?.items.first { $0.title == "View" }?.submenu)
    let sidebar = try #require(view.items.first { $0.title.hasSuffix("Sidebar") })
    let inspector = try #require(view.items.first { $0.title.hasSuffix("Inspector") })
    #expect(sidebar.keyEquivalent == "s")
    #expect(sidebar.keyEquivalentModifierMask == [.control, .command])
    #expect(sidebar.action != #selector(NSSplitViewController.toggleSidebar(_:)))
    #expect(inspector.keyEquivalent == "i")
    #expect(inspector.keyEquivalentModifierMask == [.control, .command])

    let app = AppWindow(width: 1440)
    await app.waitUntil { !(app.window.toolbar?.items.isEmpty ?? true) }
    let items = app.window.toolbar?.items ?? []
    let systemToggle = "com.apple.SwiftUI.navigationSplitView.toggleSidebar"
    #expect(!items.contains { $0.itemIdentifier.rawValue == systemToggle })
    #expect(items.contains { $0.label == "Hide Sidebar" && $0.toolTip == "Hide Sidebar" })
    #expect(items.contains { $0.label == "Hide Inspector" && $0.toolTip == "Hide Inspector" })
    await app.close()
}
