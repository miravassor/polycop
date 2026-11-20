// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

private struct ResetTestSplitView: View {
    let layout: WindowLayout

    private var maxLibraryWidth: CGFloat {
        layout.isResettingSize ? ContentView.idealLibraryWidth : layout.maxLibraryColumnWidth
    }

    var body: some View {
        NavigationSplitView(
            columnVisibility: .constant(layout.isLibraryShown ? .all : .detailOnly)
        ) {
            Color.clear
                .navigationSplitViewColumnWidth(
                    min: ContentView.libraryWidths.lowerBound,
                    ideal: min(CGFloat(layout.libraryWidth), maxLibraryWidth),
                    max: maxLibraryWidth
                )
        } detail: {
            Color.clear
                .inspector(isPresented: .constant(layout.isInspectorShown)) {
                    Color.clear.modifier(InspectorColumn(layout: layout))
                }
        }
        .frame(minWidth: ContentView.pageMinimumWidth, minHeight: 600)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) {
            layout.windowWidth = Double($0)
        }
    }
}

@MainActor
private func makeResetTestWindow(layout: WindowLayout) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 40, y: 40, width: 900, height: 600),
        styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.toolbarStyle = .unified
    window.titleVisibility = .hidden
    window.contentView = NSHostingView(rootView: ResetTestSplitView(layout: layout))
    return window
}

@MainActor
private func waitUntilSettled(_ condition: () -> Bool) async {
    for _ in 0..<60 where !condition() {
        try? await Task.sleep(for: .milliseconds(30))
    }
}

@MainActor
private func areSplitPanesCollapsed(in window: NSWindow) -> Bool {
    guard let root = window.contentView else { return false }
    let controllers = WindowResetCoordinator.splitControllers(in: root)
    guard let sidebarItem = controllers.sidebar?.splitViewItems.first,
        let inspectorItem = controllers.inspector?.splitViewItems.last,
        sidebarItem.isCollapsed, inspectorItem.isCollapsed
    else { return false }
    let sidebarView = sidebarItem.viewController.view
    let inspectorView = inspectorItem.viewController.view
    return (sidebarView.window == nil || sidebarView.isHiddenOrHasHiddenAncestor)
        && (inspectorView.window == nil || inspectorView.isHiddenOrHasHiddenAncestor)
}

/// Whether the window is centred at its default size, or the screen's if that
/// is smaller.
@MainActor
private func isCenteredAtDefaultSize(_ window: NSWindow) -> Bool {
    let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
    let target = window.frameRect(
        forContentRect: NSRect(origin: .zero, size: WindowLayout.defaultSize)
    ).size
    let width = min(target.width, visible.width)
    let height = min(target.height, visible.height)
    let x = visible.minX + floor((visible.width - width) / 2)
    let y = visible.minY + floor((visible.height - height) / 2)
    let frame = window.frame
    return abs(frame.width - width) <= 1 && abs(frame.height - height) <= 1
        && abs(frame.minX - x) <= 1 && abs(frame.minY - y) <= 1
}

/// Whether the window has room for both sidebars beside the page. A reset
/// window is as wide as the screen allows, and a screen narrower than that
/// folds the inspector.
@MainActor
private func hasRoomForBothSidebars(_ window: NSWindow) -> Bool {
    Double(window.contentView?.bounds.width ?? 0) >= WindowLayout.bothSidebarsWidth
}

/// Whether the split view shows what a reset leaves at the window's width: the
/// library at its default width, and the inspector at its own when there is
/// room for both, folded when there is not.
@MainActor
private func showsDefaultColumns(in window: NSWindow) -> Bool {
    guard let root = window.contentView else { return false }
    let (sidebar, inspector) = WindowResetCoordinator.splitControllers(in: root)
    guard let library = sidebar?.splitViewItems.first, !library.isCollapsed,
        abs(library.viewController.view.frame.width - ContentView.idealLibraryWidth) <= 1
    else { return false }
    let inspectorItem = inspector?.splitViewItems.last
    guard hasRoomForBothSidebars(window) else { return inspectorItem?.isCollapsed ?? true }
    guard let inspectorItem, !inspectorItem.isCollapsed else { return false }
    return abs(inspectorItem.viewController.view.frame.width - EntryView.idealInspectorWidth) <= 1
}

/// Whether the reset is over: the window centred and its columns as a reset
/// leaves them. Neither holds before the reset runs, since it opens the
/// sidebars only once the window has its size.
@MainActor
private func isReset(_ window: NSWindow, _ layout: WindowLayout) -> Bool {
    !layout.isResettingSize && isCenteredAtDefaultSize(window) && showsDefaultColumns(in: window)
}

/// What a reset leaves on any screen: the window centred at its default size,
/// both sidebars chosen at their default widths, and shown as far as the
/// window has room.
@MainActor
private func expectDefaultLayout(_ layout: WindowLayout, in window: NSWindow) {
    let frame = window.frame
    #expect(isCenteredAtDefaultSize(window), "\(frame)")
    #expect(layout.showsLibrary)
    #expect(layout.showsInspector)
    #expect(layout.libraryWidth == Double(ContentView.idealLibraryWidth))
    #expect(layout.inspectorWidth == Double(EntryView.idealInspectorWidth))
    #expect(showsDefaultColumns(in: window), "\(frame.width) points wide")
}

@MainActor
@Test func windowResetCoordinatorCentersCollapsedWindowAndRestoresSplitWidths() async {
    let layout = WindowLayout(defaults: MemoryDefaults())
    let window = makeResetTestWindow(layout: layout)
    window.orderFront(nil)
    defer { window.close() }

    await waitUntilSettled {
        guard let root = window.contentView else { return false }
        let controllers = WindowResetCoordinator.splitControllers(in: root)
        return controllers.sidebar != nil && controllers.inspector != nil
    }

    layout.showsLibrary = false
    layout.showsInspector = false
    layout.libraryWidth = 450
    await waitUntilSettled { areSplitPanesCollapsed(in: window) }

    let coordinator = WindowResetCoordinator()
    coordinator.attach(window)
    coordinator.reset(layout: layout) {}
    await waitUntilSettled { isReset(window, layout) }

    expectDefaultLayout(layout, in: window)
}

@MainActor
@Test func windowResetCoordinatorReopensHiddenMainWindow() async {
    let layout = WindowLayout(defaults: MemoryDefaults())
    layout.showsLibrary = false
    layout.showsInspector = false
    layout.libraryWidth = 450

    let window = makeResetTestWindow(layout: layout)
    defer { window.close() }
    window.setContentSize(NSSize(width: 900, height: 600))
    window.setFrameOrigin(NSPoint(x: 40, y: 40))
    #expect(!window.isVisible)

    var openCalls = 0
    let coordinator = WindowResetCoordinator()
    coordinator.reset(layout: layout) {
        openCalls += 1
        coordinator.attach(window)
        window.orderFront(nil)
    }
    await waitUntilSettled { window.isVisible && isReset(window, layout) }

    #expect(openCalls == 1)
    #expect(window.isVisible)
    expectDefaultLayout(layout, in: window)
}
