// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing

@testable import Polycop

@MainActor
@Test func theWindowStartsWithEverythingShown() {
    let layout = WindowLayout(defaults: MemoryDefaults())
    #expect(layout.showsLibrary)
    #expect(layout.showsInspector)
    #expect(layout.libraryWidth == Double(ContentView.idealLibraryWidth))
    #expect(layout.inspectorWidth == Double(EntryView.idealInspectorWidth))
    #expect(layout.openFolders.isEmpty)
    #expect(layout.showsPinned)
    #expect(layout.showsUnfiled)
    #expect(layout.showsFolders)
    #expect(layout.showsRecentlyDeleted)
    #expect(layout.sort == .newestFirst)
}

/// The keys are written out: changing one would lose what readers chose. The
/// two widths were stored under these keys before this type existed.
@MainActor
@Test func theWindowReadsWhatWasStored() {
    let defaults = MemoryDefaults()
    let folder = UUID()
    defaults.set(false, forKey: "showsLibrary")
    defaults.set(false, forKey: "showsInspector")
    // As an earlier version left them: each of its own, the library's at 300
    // by default and the inspector's at 380.
    defaults.set(300.0, forKey: "libraryWidth")
    defaults.set(380.0, forKey: "inspectorWidth")
    defaults.set([folder.uuidString, "not one"], forKey: "openFolders")
    defaults.set(false, forKey: "showsPinned")
    defaults.set(false, forKey: "showsUnfiled")
    defaults.set(false, forKey: "showsFolders")
    defaults.set(false, forKey: "showsRecentlyDeleted")
    defaults.set("name", forKey: "librarySort")
    let layout = WindowLayout(defaults: defaults)
    #expect(!layout.showsLibrary)
    #expect(!layout.showsInspector)
    #expect(layout.libraryWidth == 300)
    #expect(layout.inspectorWidth == 380)
    #expect(layout.openFolders == [folder])
    #expect(!layout.showsPinned)
    #expect(!layout.showsUnfiled)
    #expect(!layout.showsFolders)
    #expect(!layout.showsRecentlyDeleted)
    #expect(layout.sort == .name)

    defaults.set(600.0, forKey: "libraryWidth")
    defaults.set(100.0, forKey: "inspectorWidth")
    defaults.set("unknown", forKey: "librarySort")
    let fallback = WindowLayout(defaults: defaults)
    #expect(fallback.libraryWidth == Double(ContentView.libraryWidths.upperBound))
    #expect(fallback.inspectorWidth == Double(EntryView.inspectorWidths.lowerBound))
    #expect(fallback.sort == .newestFirst)
}

@MainActor
@Test func theWindowIsRememberedForTheNextLaunch() {
    let defaults = MemoryDefaults()
    let layout = WindowLayout(defaults: defaults)
    let folder = UUID()
    layout.showsLibrary = false
    layout.showsInspector = false
    layout.libraryWidth = 420
    #expect(layout.inspectorWidth == Double(EntryView.idealInspectorWidth))
    layout.inspectorWidth = 450
    #expect(layout.libraryWidth == 420)
    layout.openFolders = [folder]
    layout.showsPinned = false
    layout.showsUnfiled = false
    layout.showsFolders = false
    layout.showsRecentlyDeleted = false
    layout.sort = .oldestFirst
    let next = WindowLayout(defaults: defaults)
    #expect(!next.showsLibrary)
    #expect(!next.showsInspector)
    #expect(next.libraryWidth == 420)
    #expect(next.inspectorWidth == 450)
    #expect(next.openFolders == [folder])
    #expect(!next.showsPinned)
    #expect(!next.showsUnfiled)
    #expect(!next.showsFolders)
    #expect(!next.showsRecentlyDeleted)
    #expect(next.sort == .oldestFirst)
}

@MainActor
@Test func narrowWindowsFoldInspectorThenLibraryWithoutChangingStoredChoices() {
    let defaults = MemoryDefaults()
    let layout = WindowLayout(defaults: defaults)
    #expect(layout.showsLibrary)
    #expect(layout.showsInspector)

    layout.windowWidth = 1440
    #expect(layout.isLibraryShown)
    #expect(layout.isInspectorShown)

    layout.windowWidth = 1000
    #expect(layout.isLibraryShown)
    #expect(!layout.isInspectorShown)
    layout.toggleInspector()
    #expect(layout.isInspectorShown)
    #expect(!layout.isLibraryShown)
    #expect(layout.showsLibrary)
    #expect(WindowLayout(defaults: defaults).showsLibrary)
    layout.toggleLibrary()
    #expect(layout.isLibraryShown)
    #expect(!layout.isInspectorShown)

    layout.windowWidth = 735
    #expect(!layout.isLibraryShown)
    #expect(!layout.isInspectorShown)

    layout.windowWidth = 506
    #expect(!layout.isLibraryShown)
    #expect(!layout.isInspectorShown)

    #expect(layout.showsLibrary)
    #expect(layout.showsInspector)
    #expect(WindowLayout(defaults: defaults).showsLibrary)
    #expect(WindowLayout(defaults: defaults).showsInspector)

    layout.windowWidth = 1440
    #expect(layout.isLibraryShown)
    #expect(layout.isInspectorShown)
}

/// Each sidebar folds by what it needs at its own width, and may widen only
/// into the room the page and the other sidebar leave it: a drag of one
/// changes that one alone.
@MainActor
@Test func eachSidebarKeepsItsOwnWidth() {
    let defaults = MemoryDefaults()
    let layout = WindowLayout(defaults: defaults)
    let page = Double(ContentView.pageMinimumWidth)
    let inset = Double(ContentView.libraryInset)

    layout.windowWidth = 1300
    #expect(layout.isLibraryShown && layout.isInspectorShown)
    #expect(Double(layout.maxLibraryColumnWidth) == 1300 - page - inset - 360)
    #expect(Double(layout.maxInspectorColumnWidth) == 1300 - page - inset - 352)

    // What SwiftUI reports as the columns first show, then a drag of each.
    layout.recordLibraryWidth(ContentView.idealLibraryWidth)
    layout.recordInspectorWidth(EntryView.idealInspectorWidth)
    layout.recordLibraryWidth(400)
    #expect(layout.libraryWidth == 400)
    #expect(layout.inspectorWidth == 360)
    #expect(Double(layout.maxInspectorColumnWidth) == 1300 - page - inset - 400)
    layout.recordInspectorWidth(380)
    #expect(layout.inspectorWidth == 380)
    #expect(layout.libraryWidth == 400)

    // Wider than the room left for both, the inspector folds first: the
    // library is not narrowed for it.
    layout.windowWidth = 400 + inset + 380 + page - 1
    #expect(layout.isLibraryShown && !layout.isInspectorShown)
    layout.windowWidth = 400 + inset + page - 1
    #expect(!layout.isLibraryShown)
    #expect(layout.libraryWidth == 400)
    #expect(layout.inspectorWidth == 380)
    let next = WindowLayout(defaults: defaults)
    #expect(next.libraryWidth == 400)
    #expect(next.inspectorWidth == 380)
}

/// At half a 1470 point screen the window opens no sidebar by itself, but
/// the reader can open the library there, narrower; the inspector stays
/// closed. The width the window holds it to is not the library's own.
@MainActor
@Test func theLibraryOpensAtHalfALaptopScreen() {
    let layout = WindowLayout(defaults: MemoryDefaults())
    let ownWidth = Double(ContentView.idealLibraryWidth)
    let others = ContentView.libraryInset + ContentView.pageMinimumWidth
    layout.windowWidth = 735
    #expect(!layout.isLibraryShown && !layout.isInspectorShown)
    #expect(layout.canShowLibrary && !layout.canShowInspector)

    layout.toggleLibrary()
    #expect(layout.isLibraryShown && !layout.isInspectorShown)
    #expect(layout.maxLibraryColumnWidth == 735 - others)
    #expect(layout.maxLibraryColumnWidth >= ContentView.libraryWidths.lowerBound)
    layout.recordLibraryWidth(layout.maxLibraryColumnWidth)
    #expect(layout.libraryWidth == ownWidth)
    layout.toggleInspector()
    #expect(!layout.isInspectorShown)

    layout.windowWidth = 1440
    #expect(layout.isLibraryShown && layout.isInspectorShown)
    layout.windowWidth = 735
    #expect(!layout.isLibraryShown && !layout.isInspectorShown)
    layout.windowWidth = 733
    #expect(!layout.canShowLibrary)
    #expect(layout.libraryWidth == ownWidth)
}

/// A column the window held narrower goes back, as the hold ends, to the width
/// it had before the window squeezed it: that is not the reader's drag, and
/// the library keeps its own width. A drag after it is stored.
@MainActor
@Test func theEndOfAHoldStoresNoWidth() {
    let layout = WindowLayout(defaults: MemoryDefaults())
    let ownWidth = Double(ContentView.idealLibraryWidth)
    layout.windowWidth = 735
    layout.toggleLibrary()
    // What SwiftUI reports: squeezed at 734, back to 221 at 1000.
    layout.windowWidth = 734
    layout.recordLibraryWidth(220)
    layout.windowWidth = 1000
    layout.recordLibraryWidth(221)
    #expect(layout.libraryWidth == ownWidth)
    layout.recordLibraryWidth(300)
    #expect(layout.libraryWidth == 300)
}
