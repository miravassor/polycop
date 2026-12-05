// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

/// The window's commands wait for its sheet to close: while a sheet, an alert
/// or a confirmation dialog is attached to the window, as this one is, each of
/// these items, enabled whatever the page shows, is dimmed, its shortcut with
/// it. Behind another app, as the test host often is, the scene is not active,
/// so they are dimmed anyway: this then checks that each waits for the
/// window's value, and the test below how the window learns of its sheet.
@MainActor
@Test func theWindowsCommandsWaitForItsSheetToClose() async throws {
    let menus = try #require(NSApp.mainMenu)
    let window = try #require(NSApp.windows.first { $0.identifier?.rawValue == "main" })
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
    func enabled() throws -> [String] {
        try [
            ["File", "New Transcription"], ["File", "Add Recordings…"], ["File", "New Folder…"],
            ["Playback", "Play From Cursor"], ["View", "Sort By", "Name"],
        ]
        .filter { try item($0).isEnabled }.map { $0.joined(separator: " > ") }
    }

    let sheet = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
        backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    window.beginSheet(sheet, completionHandler: nil)
    defer { window.endSheet(sheet) }
    // The menu bar follows the window's value once SwiftUI has updated.
    for _ in 0..<40 where try !enabled().isEmpty {
        try await Task.sleep(for: .milliseconds(50))
    }
    let during = try enabled()
    // Names the window the menu bar follows: the key one, which may be another test's.
    let key = NSApp.keyWindow
    let follows =
        if key === sheet {
            "the sheet"
        } else if key === window {
            "the window"
        } else {
            key.map { "\(type(of: $0)) \"\($0.title)\"" } ?? "no window"
        }
    #expect(during == [], "the menu bar follows \(follows), active: \(NSApp.isActive)")
}

/// The window learns of its sheets from AppKit: one attached before it looks,
/// one beginning and ending, and one opened over a sheet, which leaves the
/// window's own attached.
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
    func wait(for count: Int) async throws {
        for _ in 0..<40 where reports.seen.count < count {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    let first = sheet()
    window.beginSheet(first, completionHandler: nil)
    window.contentView = NSHostingView(rootView: SheetReporter(reports: reports))
    try await wait(for: 1)
    #expect(reports.seen == [true])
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
    @Bindable var reports: SheetReports

    var body: some View {
        Color.clear.background(SheetWatcher(hasSheet: $reports.hasSheet))
    }
}
