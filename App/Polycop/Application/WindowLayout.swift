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
    /// How transcripts in folders and outside them are ordered.
    var sort: LibrarySort {
        didSet { defaults.set(sort.rawValue, forKey: Self.librarySortKey) }
    }

    /// The window's content width: each sidebar folds when the window has no
    /// room for it beside the page at its own width, the inspector first, and
    /// comes back when it has.
    var windowWidth: Double = .infinity {
        didSet {
            if fitsBoth || windowWidth < inspectorNeeds {
                prefersInspectorWhenNarrow = false
            }
            fold()
        }
    }
    /// The reader showed the inspector in a window with room for one sidebar.
    private var prefersInspectorWhenNarrow = false {
        didSet { fold() }
    }

    /// What the window shows: the reader's choices, folded to the room it
    /// has. Kept rather than computed, so that a page reading it is redrawn
    /// when a sidebar folds, not at every point of a resize. The split view
    /// is given these and nothing comes back: SwiftUI reports AppKit's state
    /// through the same binding as a reader's action, late after a fold.
    private(set) var isLibraryShown = true
    private(set) var isInspectorShown = true
    /// Whether the window has room for each sidebar beside the page.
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

    /// Stores the library's width as the reader drags its divider. A column
    /// the window holds below its own width is not a drag, and not stored.
    func recordLibraryWidth(_ measured: CGFloat) {
        guard
            isDrag(
                measured, shown: isLibraryShown, range: ContentView.libraryWidths,
                ceiling: maxLibraryColumnWidth, stored: libraryWidth)
        else { return }
        libraryWidth = Double(measured)
    }

    /// Stores the inspector's width as the reader drags its divider, as
    /// `recordLibraryWidth(_:)` does.
    func recordInspectorWidth(_ measured: CGFloat) {
        guard
            isDrag(
                measured, shown: isInspectorShown, range: EntryView.inspectorWidths,
                ceiling: maxInspectorColumnWidth, stored: inspectorWidth)
        else { return }
        inspectorWidth = Double(measured)
    }

    private func isDrag(
        _ measured: CGFloat, shown: Bool, range: ClosedRange<CGFloat>, ceiling: CGFloat,
        stored: Double
    ) -> Bool {
        shown && range.contains(measured) && Double(ceiling) >= stored - 0.5
            && abs(Double(measured) - stored) >= 0.5
    }

    /// The reader's own action on the library, from its button or View > Show
    /// Sidebar. A window with room for one sidebar shows it in the inspector's
    /// place.
    func toggleLibrary() {
        if isLibraryShown {
            showsLibrary = false
        } else if canShowLibrary {
            prefersInspectorWhenNarrow = false
            showsLibrary = true
        }
    }

    /// The reader's own action on the inspector, from its button or View > Show
    /// Inspector. A window with room for one sidebar shows it in the library's
    /// place.
    func toggleInspector() {
        if isInspectorShown {
            prefersInspectorWhenNarrow = false
            showsInspector = false
        } else if canShowInspector {
            prefersInspectorWhenNarrow = !fitsBoth && showsLibrary
            showsInspector = true
        }
    }

    private func fold() {
        let fitsLibrary = windowWidth >= libraryNeeds
        let fitsInspector = windowWidth >= inspectorNeeds
        let library =
            showsLibrary && fitsLibrary
            && (fitsBoth || !showsInspector || !prefersInspectorWhenNarrow)
        let inspector =
            showsInspector && fitsInspector
            && (fitsBoth || !showsLibrary || prefersInspectorWhenNarrow)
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
            if canShowLibrary != fitsLibrary { canShowLibrary = fitsLibrary }
            if canShowInspector != fitsInspector { canShowInspector = fitsInspector }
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
    func areInIncreasingOrder(_ first: Entry, _ second: Entry) -> Bool {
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

    func sorted(_ entries: [Entry]) -> [Entry] {
        entries.sorted(by: areInIncreasingOrder)
    }
}
