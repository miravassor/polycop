// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

/// Export asks where in a sheet on the window, once: Cancel writes nothing, a
/// write that fails is said on the transcript, and Save writes the file the
/// panel names. The sheet is ended as its buttons end it.
@MainActor
@Test func exportAsksWhereInASheetOnItsWindow() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = folder.appending(path: "History")
    var entry = Entry(
        recording: folder.appending(path: "cours.wav"), modelFile: ModelCatalog.recommended.id,
        glossary: nil, skipsSilence: false, subtitles: false)
    entry.publish([Segment(start: 0, end: 2, text: "Bonjour.")], partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(
        history: history, glossaries: folder.appending(path: "Glossaries"),
        playbackCopies: folder.appending(path: "Copies"))
    let window = unseenWindow()
    defer { window.close() }
    model.layout.window = window
    let text = folder.appending(path: "cours.txt")

    @MainActor func ask() throws -> NSSavePanel {
        EntryExportSection.exportAs(entry, with: model)
        let panel = try #require(window.attachedSheet as? NSSavePanel)
        panel.alphaValue = 0
        return panel
    }
    @MainActor func answer(_ panel: NSSavePanel, _ response: NSApplication.ModalResponse)
        async throws
    {
        window.endSheet(panel, returnCode: response)
        for _ in 0..<100 where window.attachedSheet != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        // Nor does a second panel open after it.
        try #require(window.attachedSheet == nil)
    }

    let first = try ask()
    EntryExportSection.exportAs(entry, with: model)
    #expect(window.attachedSheet === first)
    try await answer(first, .cancel)
    #expect(!FileManager.default.fileExists(atPath: text.path(percentEncoded: false)))
    #expect(model.entry(entry.id)?.saved == [])

    // A folder in the file's place is one the write cannot replace.
    try FileManager.default.createDirectory(at: text, withIntermediateDirectories: false)
    try await answer(ask(), .OK)
    #expect(model.entryFailure?.id == entry.id)
    #expect(model.entry(entry.id)?.saved == [])

    try FileManager.default.removeItem(at: text)
    try await answer(ask(), .OK)
    #expect(try String(contentsOf: text, encoding: .utf8).contains("Bonjour."))
    #expect(model.entryFailure == nil)
    await model.finishWrites()
}

/// A window to ask from that the screen never shows, letting clicks through.
@MainActor
private func unseenWindow() -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderFront(nil)
    return window
}
