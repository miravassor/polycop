// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

/// The window's commands wait for its sheet to close: while a sheet, an alert
/// or a confirmation dialog is attached to the window, as this one is, each of
/// these items, enabled whatever the page shows, is dimmed, its shortcut with
/// it. Behind another app, as the test host often is, the scene is not active
/// and they are dimmed anyway, so the sheet's end is checked on its own below.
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
    #expect(during == [])
}

/// The window learns of its sheets from AppKit, which announces one on the
/// window it covers before it shows and after it ends.
@MainActor
@Test func theWindowLearnsWhenASheetBeginsAndEnds() async throws {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let watcher = SheetWatcher.Watcher()
    var reports: [Bool] = []
    watcher.changed = { reports.append($0) }
    window.contentView = watcher
    window.orderFront(nil)
    defer {
        watcher.stopWatching()
        window.close()
    }
    let sheet = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
        backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false

    window.beginSheet(sheet, completionHandler: nil)
    for _ in 0..<40 where reports.count < 1 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(reports == [true])
    window.endSheet(sheet)
    for _ in 0..<40 where reports.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(reports == [true, false])
}
