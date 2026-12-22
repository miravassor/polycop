// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

/// The window's commands wait for it to offer itself, which it stops doing
/// under a sheet, an alert or a confirmation dialog, as the test below checks.
/// With no window offering itself, each of these items, enabled whatever the
/// page shows, is dimmed, its shortcut with it. Behind another app, as the test
/// host usually is, its scene is not active and offers nothing. In front, as on
/// CI, what the menu bar shows turns on which window the other tests leave key.
@MainActor
@Test(.disabled("the test host is the active app", { await MainActor.run { NSApp.isActive } }))
func theWindowsCommandsWaitForAWindowWithoutSheet() throws {
    let menus = try #require(NSApp.mainMenu)
    // A submenu's own item stays enabled, as AppKit's do: its choices are dimmed.
    func item(_ path: [String]) throws -> NSMenuItem {
        var menu = menus
        var found: NSMenuItem?
        for title in path {
            menu.update()
            let next = try #require(menu.items.first { $0.title == title }, "\(path)")
            found = next
            menu = next.submenu ?? menu
        }
        return try #require(found)
    }
    let enabled = try [
        ["File", "New Transcription"], ["File", "Add Recordings…"], ["File", "New Folder…"],
        ["Playback", "Play From Cursor"], ["View", "Sort By", "Name"],
    ]
    .filter { try item($0).isEnabled }.map { $0.joined(separator: " > ") }
    #expect(enabled == [])
}

/// The window learns of its sheets from AppKit: one attached before it looks,
/// one beginning and ending, and one opened over a sheet, which leaves the
/// window's own attached. Its layout learns which window it is, for Export.
@MainActor
@Test func theWindowLearnsWhenASheetBeginsAndEnds() async throws {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.orderFront(nil)
    defer { window.close() }
    func sheet() -> NSWindow {
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
            backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        return sheet
    }
    let reports = SheetReports()
    let layout = WindowLayout(defaults: MemoryDefaults())
    func wait(for count: Int) async throws {
        for _ in 0..<40 where reports.seen.count < count {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    let first = sheet()
    window.beginSheet(first, completionHandler: nil)
    window.contentView = NSHostingView(
        rootView: SheetReporter(layout: layout, reports: reports))
    try await wait(for: 1)
    #expect(reports.seen == [true])
    #expect(layout.window === window)
    window.endSheet(first)
    try await wait(for: 2)
    #expect(reports.seen == [true, false])

    let outer = sheet()
    let inner = sheet()
    window.beginSheet(outer, completionHandler: nil)
    try await wait(for: 3)
    outer.beginSheet(inner, completionHandler: nil)
    outer.endSheet(inner)
    // Nothing to wait for but time: a wrong report would come within a turn.
    try await Task.sleep(for: .milliseconds(200))
    #expect(reports.seen == [true, false, true])
    window.endSheet(outer)
    try await wait(for: 4)
    #expect(reports.seen == [true, false, true, false])
}

@MainActor @Observable private final class SheetReports {
    var hasSheet = false {
        didSet { seen.append(hasSheet) }
    }
    var seen: [Bool] = []
}

private struct SheetReporter: View {
    let layout: WindowLayout
    @Bindable var reports: SheetReports

    var body: some View {
        Color.clear.background(SheetWatcher(layout: layout, hasSheet: $reports.hasSheet))
    }
}
