// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import SwiftUI

/// How the reader left the window, remembered across launches. Here rather
/// than in scene storage, which macOS restores only along with the window, and
/// by default it closes windows for good when the app quits.
@Observable
final class WindowLayout {
    static let showsLibraryKey = "showsLibrary"
    static let showsInspectorKey = "showsInspector"
    static let libraryWidthKey = "libraryWidth"
    static let inspectorWidthKey = "inspectorWidth"
    static let openFoldersKey = "openFolders"
    static let showsPinnedKey = "showsPinned"
    static let showsUnfiledKey = "showsUnfiled"
    static let showsFoldersKey = "showsFolders"
    static let showsRecentlyDeletedKey = "showsRecentlyDeleted"
    static let librarySortKey = "librarySort"

    /// The reader's choices, which only their own actions change: the
    /// sidebars' buttons and the View menu.
    var showsLibrary: Bool {
        didSet {
            defaults.set(showsLibrary, forKey: Self.showsLibraryKey)
            fold()
        }
    }
    var showsInspector: Bool {
        didSet {
            defaults.set(showsInspector, forKey: Self.showsInspectorKey)
            fold()
        }
    }
    /// Each sidebar's width as the reader dragged it, its own: a window too
    /// narrow for it folds the sidebar rather than narrowing it, so the window
    /// never changes it.
    var libraryWidth: Double {
        didSet {
            defaults.set(libraryWidth, forKey: Self.libraryWidthKey)
            fold()
        }
    }
    var inspectorWidth: Double {
        didSet {
            defaults.set(inspectorWidth, forKey: Self.inspectorWidthKey)
            fold()
        }
    }
    /// The library's folders showing what they hold.
    var openFolders: Set<UUID> {
        didSet { defaults.set(openFolders.map(\.uuidString), forKey: Self.openFoldersKey) }
    }
    /// Whether the sidebar's Pinned section is expanded.
    var showsPinned: Bool {
        didSet { defaults.set(showsPinned, forKey: Self.showsPinnedKey) }
    }
    /// Whether the sidebar's Unfiled section is expanded.
    var showsUnfiled: Bool {
        didSet { defaults.set(showsUnfiled, forKey: Self.showsUnfiledKey) }
    }
    /// Whether the sidebar's Folders section is expanded.
    var showsFolders: Bool {
        didSet { defaults.set(showsFolders, forKey: Self.showsFoldersKey) }
    }
    /// Whether the sidebar's Recently Deleted section is expanded.
    var showsRecentlyDeleted: Bool {
        didSet { defaults.set(showsRecentlyDeleted, forKey: Self.showsRecentlyDeletedKey) }
    }
    /// How transcripts in folders and outside them are ordered.
    var sort: LibrarySort {
        didSet { defaults.set(sort.rawValue, forKey: Self.librarySortKey) }
    }
    /// Transient sidebar filter, reset on launch so nothing stays hidden by surprise.
    var filter: LibraryFilter = .all
    var searchQuery = ""

    /// The main window, as `SheetWatcher` finds it from inside it: where a
    /// sheet about its transcript opens.
    @ObservationIgnored weak var window: NSWindow?

    /// The window's content width: each sidebar folds when the window has no
    /// room for it beside the page at its own width, the inspector first, and
    /// comes back when it has. The fold is decided here rather than left to the
    /// split view: SwiftUI's lets the page overflow the window instead of
    /// folding, even with the page's minimum given through
    /// `navigationSplitViewColumnWidth(min:)` and the library free to collapse
    /// on a resize; and it reports a column it folds as it reports the
    /// reader's press, so the reader's choice could not be told from a fold.
    var windowWidth: Double = .infinity {
        didSet {
            if !hasMeasuredWindow, windowWidth.isFinite { hasMeasuredWindow = true }
            if let opened = openedNarrow, showsByItself(opened) || !hasRoom(for: opened) {
                openedNarrow = nil
            }
            fold()
        }
    }

    /// Whether the window's width is known yet: until it is, the window
    /// draws no split view (`ContentView`).
    private(set) var hasMeasuredWindow = false

    private enum Sidebar {
        case library, inspector
    }

    /// The sidebar the reader opened in a window with no room for it at its
    /// own width beside what else shows: it shows alone, as wide as the window
    /// allows, until a resize gives it its own room or leaves it none.
    private var openedNarrow: Sidebar? {
        didSet { fold() }
    }

    /// What the window shows: the reader's choices, folded to the room it
    /// has. Kept rather than computed, so that a page reading it is redrawn
    /// when a sidebar folds, not at every point of a resize. The split view
    /// is given these and nothing comes back: SwiftUI reports AppKit's state
    /// through the same binding as a reader's action, late after a fold.
    private(set) var isLibraryShown = true
    private(set) var isInspectorShown = true
    /// Whether the window has room for each sidebar beside the page, at its
    /// narrowest: what its button can open.
    private(set) var canShowLibrary = true
    private(set) var canShowInspector = true

    /// The window's width each sidebar needs beside the page, at its own width.
    private var libraryNeeds: Double {
        libraryWidth + Double(ContentView.libraryInset + ContentView.pageMinimumWidth)
    }
    private var inspectorNeeds: Double {
        inspectorWidth + Double(ContentView.pageMinimumWidth)
    }
    private var fitsBoth: Bool {
        windowWidth >= libraryNeeds + inspectorWidth
    }

    /// Whether the window has room for `sidebar` beside the page at its narrowest.
    private func hasRoom(for sidebar: Sidebar) -> Bool {
        let page = Double(ContentView.pageMinimumWidth)
        switch sidebar {
        case .library:
            return windowWidth
                >= Double(ContentView.libraryWidths.lowerBound + ContentView.libraryInset) + page
        case .inspector:
            return windowWidth >= Double(EntryView.inspectorWidths.lowerBound) + page
        }
    }

    /// Whether the window shows `sidebar` without the reader opening it there:
    /// at its own width, the inspector beside the library when both are chosen.
    private func showsByItself(_ sidebar: Sidebar) -> Bool {
        switch sidebar {
        case .library: windowWidth >= libraryNeeds
        case .inspector: showsLibrary ? fitsBoth : windowWidth >= inspectorNeeds
        }
    }

    /// The widest the library may be dragged: up to the room the page and the
    /// inspector, if shown, leave it.
    var maxLibraryColumnWidth: CGFloat {
        let others = ContentView.libraryInset + ContentView.pageMinimumWidth
        let inspector = isInspectorShown ? CGFloat(inspectorWidth) : 0
        return maxColumnWidth(ContentView.libraryWidths, leaving: others + inspector)
    }

    /// The widest the inspector may be dragged, as `maxLibraryColumnWidth`.
    var maxInspectorColumnWidth: CGFloat {
        let library = isLibraryShown ? CGFloat(libraryWidth) + ContentView.libraryInset : 0
        return maxColumnWidth(
            EntryView.inspectorWidths, leaving: ContentView.pageMinimumWidth + library)
    }

    private func maxColumnWidth(_ widths: ClosedRange<CGFloat>, leaving others: CGFloat)
        -> CGFloat
    {
        guard windowWidth.isFinite else { return widths.upperBound }
        return min(widths.upperBound, max(widths.lowerBound, CGFloat(windowWidth) - others))
    }

    /// Stores the library's width as the reader drags its divider: a change of
    /// the width the column shows while the window does not hold it below its
    /// own. Nothing else changes such a column, since a window too narrow for
    /// it folds it, but the end of a hold: the column then goes back to the
    /// width it had before the window squeezed it, which is not a drag either.
    func recordLibraryWidth(_ measured: CGFloat) {
        guard
            isDrag(
                measured, last: &shownLibrary, shown: isLibraryShown,
                range: ContentView.libraryWidths, ceiling: maxLibraryColumnWidth,
                stored: libraryWidth)
        else { return }
        libraryWidth = Double(measured)
    }

    /// Stores the inspector's width as the reader drags its divider, as
    /// `recordLibraryWidth(_:)` does.
    func recordInspectorWidth(_ measured: CGFloat) {
        guard
            isDrag(
                measured, last: &shownInspector, shown: isInspectorShown,
                range: EntryView.inspectorWidths, ceiling: maxInspectorColumnWidth,
                stored: inspectorWidth)
        else { return }
        inspectorWidth = Double(measured)
    }

    /// What a column last showed: its width, and whether the window held it
    /// below its own width then.
    private struct Shown {
        var width: CGFloat?
        var wasHeld = false
    }
    @ObservationIgnored private var shownLibrary = Shown()
    @ObservationIgnored private var shownInspector = Shown()

    private func isDrag(
        _ measured: CGFloat, last: inout Shown, shown: Bool, range: ClosedRange<CGFloat>,
        ceiling: CGFloat, stored: Double
    ) -> Bool {
        guard shown else { return false }
        let isHeld = Double(ceiling) < stored - 0.5
        defer { last = Shown(width: measured, wasHeld: isHeld) }
        guard let width = last.width, !isHeld, !last.wasHeld else { return false }
        return abs(measured - width) >= 0.5 && range.contains(measured)
    }

    /// The reader's own action on the library, from its button or View > Show
    /// Sidebar. Where the window has no room for it at its own width, it opens
    /// alone and narrower, down to its narrowest.
    func toggleLibrary() {
        if isLibraryShown {
            openedNarrow = nil
            showsLibrary = false
        } else if canShowLibrary {
            openedNarrow = nil
            showsLibrary = true
            if !isLibraryShown { openedNarrow = .library }
        }
    }

    /// The reader's own action on the inspector, as `toggleLibrary()`: where
    /// both do not fit, it shows in the library's place.
    func toggleInspector() {
        if isInspectorShown {
            openedNarrow = nil
            showsInspector = false
        } else if canShowInspector {
            openedNarrow = nil
            showsInspector = true
            if !isInspectorShown { openedNarrow = .inspector }
        }
    }

    private func fold() {
        let library: Bool
        let inspector: Bool
        if showsLibrary && showsInspector && fitsBoth {
            (library, inspector) = (true, true)
        } else if let openedNarrow {
            library = openedNarrow == .library && showsLibrary && hasRoom(for: .library)
            inspector = openedNarrow == .inspector && showsInspector && hasRoom(for: .inspector)
        } else {
            // The inspector folds first; a library chosen but folded does not
            // give its room back to it.
            library = showsLibrary && windowWidth >= libraryNeeds
            inspector = !showsLibrary && showsInspector && windowWidth >= inspectorNeeds
        }
        let roomForLibrary = hasRoom(for: .library)
        let roomForInspector = hasRoom(for: .inspector)
        // Without the system's sliding, for folds and the reader's presses
        // alike: while the inspector slides, SwiftUI ignores the next change
        // to it, so a second press or a fold in that time left AppKit showing
        // what the layout no longer does. Still, both sidebars appear and go
        // at once, and stay in step.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if isLibraryShown != library { isLibraryShown = library }
            if isInspectorShown != inspector { isInspectorShown = inspector }
            if canShowLibrary != roomForLibrary { canShowLibrary = roomForLibrary }
            if canShowInspector != roomForInspector { canShowInspector = roomForInspector }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        showsLibrary = defaults.object(forKey: Self.showsLibraryKey) as? Bool ?? true
        showsInspector = defaults.object(forKey: Self.showsInspectorKey) as? Bool ?? true
        libraryWidth = Self.width(
            defaults.object(forKey: Self.libraryWidthKey) as? Double,
            in: ContentView.libraryWidths, otherwise: ContentView.idealLibraryWidth)
        inspectorWidth = Self.width(
            defaults.object(forKey: Self.inspectorWidthKey) as? Double,
            in: EntryView.inspectorWidths, otherwise: EntryView.idealInspectorWidth)
        openFolders = Set(
            (defaults.stringArray(forKey: Self.openFoldersKey) ?? [])
                .compactMap(UUID.init(uuidString:)))
        showsPinned = defaults.object(forKey: Self.showsPinnedKey) as? Bool ?? true
        showsUnfiled = defaults.object(forKey: Self.showsUnfiledKey) as? Bool ?? true
        showsFolders = defaults.object(forKey: Self.showsFoldersKey) as? Bool ?? true
        showsRecentlyDeleted =
            defaults.object(forKey: Self.showsRecentlyDeletedKey) as? Bool ?? true
        sort =
            defaults.string(forKey: Self.librarySortKey)
            .flatMap(LibrarySort.init(rawValue:)) ?? .newestFirst
        fold()
    }

    /// A stored width, as an earlier version may have left it, within what
    /// the column now allows.
    private static func width(
        _ stored: Double?, in widths: ClosedRange<CGFloat>, otherwise ideal: CGFloat
    ) -> Double {
        guard let stored else { return Double(ideal) }
        return min(max(stored, Double(widths.lowerBound)), Double(widths.upperBound))
    }
}

/// How transcripts are ordered inside each folder and outside them.
nonisolated enum LibrarySort: String, Sendable {
    case newestFirst
    case oldestFirst
    case name

    /// Whether `first` appears before `second` in the sidebar.
    func areInIncreasingOrder(_ first: LibraryItem, _ second: LibraryItem) -> Bool {
        switch self {
        case .newestFirst:
            if first.added != second.added { return first.added > second.added }
        case .oldestFirst:
            if first.added != second.added { return first.added < second.added }
        case .name:
            let order = first.name.localizedStandardCompare(second.name)
            if order != .orderedSame { return order == .orderedAscending }
            if first.added != second.added { return first.added > second.added }
        }
        return first.id.uuidString < second.id.uuidString
    }

    func sorted(_ items: [LibraryItem]) -> [LibraryItem] {
        items.sorted(by: areInIncreasingOrder)
    }
}

/// Filters what the sidebar lists without changing saved transcript assignments.
nonisolated enum LibraryFilter: Hashable, Sendable {
    case all
    case pinned
    case unreviewed
    case flair(TranscriptFlair.Kind)
    case tag(String)
    case color(FolderColor)

    var title: String {
        switch self {
        case .all: String(localized: "All Transcripts")
        case .pinned: String(localized: "Pinned")
        case .unreviewed: String(localized: "Unreviewed")
        case .flair(let kind): kind.title
        case .tag(let title): title
        case .color(let color): color.title
        }
    }
}
