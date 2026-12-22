// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

@main
struct PolycopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var updater: Updater
    @Environment(\.openWindow) private var openWindow

    init() {
        Self.claimLibraryOwnership()
        // Clean up after a crash. Only the copy that owns the library does it:
        // another running copy, or the test host, may still be writing there.
        if !Self.isHostingTests, !Self.isSecondCopy, Self.otherCopies.isEmpty {
            ModelStore.sweep()
            Player.sweep()
            UpdateInstaller.sweep()
        }
        // In the library this run opens, so that a test run or a second copy
        // finds its own empty one and never copies the user's.
        if let version = Bundle.main.shortVersion {
            LibrarySnapshots.take(before: version, in: Self.library.deletingLastPathComponent())
        }
        _model = State(
            initialValue: AppModel(
                history: Self.library, glossaries: Self.glossaries,
                playbackCopies: Self.playbackCopies, defaults: Self.settings))
        _updater = State(initialValue: Updater(defaults: Self.settings))
    }

    static var isHostingTests: Bool { TestHost.isRunning }

    /// Whether another copy of the app has the user's library. Each copy
    /// writes what it read at launch, so a second one would write over the
    /// first one's changes: it opens nothing and hands over instead.
    private(set) static var isSecondCopy = false
    private static var ownershipClaimed = false
    private static var ownFolder: URL?

    private static func claimLibraryOwnership() {
        guard !ownershipClaimed else { return }
        ownershipClaimed = true
        isSecondCopy = !isHostingTests && (!HistoryStore.claim() || isOlderCopyRunning)
        if isHostingTests || isSecondCopy {
            ownFolder = URL.temporaryDirectory.appending(path: "Polycop \(UUID().uuidString)")
        }
    }

    static var otherCopies: [NSRunningApplication] {
        guard let identifier = Bundle.main.bundleIdentifier else { return [] }
        let current = NSRunningApplication.current.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { $0.processIdentifier != current }
    }

    /// Whether a copy of an earlier build is open. Builds before the library
    /// lock, such as 0.3.2, open the library without taking it, so the lock
    /// alone does not see them.
    private static var isOlderCopyRunning: Bool {
        let own = build(of: Bundle.main)
        return otherCopies.contains { other in
            (other.bundleURL.flatMap(Bundle.init(url:)).map(build(of:)) ?? own) < own
        }
    }

    private static func build(of bundle: Bundle) -> Int {
        (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) ?? 0
    }

    /// The library the window opens. A test run and a second copy get an empty
    /// one of their own, since opening the user's marks what was waiting or
    /// running as stopped, and glossaries and playback copies of their own
    /// beside it. Models are only read, so they stay the user's.
    static var library: URL { ownFolder?.appending(path: "History") ?? HistoryStore.directory }
    static var glossaries: URL {
        ownFolder?.appending(path: "Glossaries") ?? GlossaryStore.directory
    }
    static var playbackCopies: URL { ownFolder?.appending(path: "Replay") ?? Player.copies }

    /// The preferences the window and the model read and write: the user's, or
    /// for a test run settings in memory, since a view's `@AppStorage` writes
    /// to the user's unless its scene names another store.
    static let settings = MemoryDefaults.forThisRun

    var body: some Scene {
        // One transcript window, not a group: a second one would load its own copy of the
        // weights, which the memory budget for small machines does not allow.
        Window("Polycop", id: "main") {
            ContentView(model: model)
                .environment(updater)
                .onAppear {
                    delegate.model = model
                    delegate.updater = updater
                }
                .task { updater.checkOnLaunch() }
        }
        .defaultAppStorage(Self.settings)
        // The library, the text at its reading width with its margins, and the
        // inspector, side by side on first launch; macOS keeps the size after.
        .defaultSize(
            width: ContentView.idealLibraryWidth + ContentView.libraryInset
                + EntryView.readingWidth(textSize: ReadingSettings.defaultTextSize)
                + 2 * Spacing.page
                + EntryView.idealInspectorWidth,
            height: 880
        )
        // No title beside the page's tools: a recording's name is long, and
        // the tools must fit above the text of a split screen window. The
        // name stays the window's, in the Window menu, and the selected row
        // of the library.
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updater.checkForUpdates { openWindow(id: "main") }
                }
            }
            FileCommands(model: model)
            PlaybackCommands(reading: model.reading)
            // Show and hide the library, with Control-Command-S, and the
            // inspector, with Control-Command-I.
            SidebarToggleCommands()
            CommandGroup(after: .sidebar) {
                ForWindowWithoutSheet {
                    LibraryFilterAndSortMenu(model: model)
                }
            }
            CompareCommand()
            TextCommands(reading: model.reading)
            CommandGroup(after: .help) {
                Button("Keyboard Shortcuts…") { openWindow(id: "shortcuts") }
                    .keyboardShortcut("/", modifiers: [.command, .option])
            }
        }

        Window("Keyboard Shortcuts", id: "shortcuts") {
            ShortcutHelpView()
        }
        .defaultAppStorage(Self.settings)
        .windowResizability(.contentSize)

        // Preferences that are not part of a recording's settings: they apply
        // at once rather than with the recordings added next.
        Settings {
            SettingsView(model: model, updater: updater)
        }
        .defaultAppStorage(Self.settings)
    }
}

/// The File menu of an app without documents: reads library facts so transcript
/// edits do not re-evaluate the scene's commands.
private struct FileCommands: Commands {
    let model: AppModel

    private var canExportOpenTranscript: Bool {
        guard case .entry(let id) = model.pane, model.busyEntry != id else { return false }
        return model.libraryItem(id)?.hasText == true
    }

    /// A new copy each time, where the user chooses: corrections are saved in
    /// the library, so an export is never updated in place.
    private func exportOpenTranscript() {
        TypingBuffer.flush()
        guard case .entry(let id) = model.pane, model.busyEntry != id,
            let entry = model.entry(id), !entry.paragraphs.isEmpty
        else { return }
        EntryExportSection.exportAs(entry, with: model)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            ForWindowWithoutSheet {
                Button("New Transcription") { model.openNewTranscription() }
                    .keyboardShortcut("n")
                Button("Add Recordings…") { model.chooseRecordings() }
                    .keyboardShortcut("o")
                Button("Import Transcript and Recording…") { model.chooseTranscriptImport() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(model.isBusy)
                Button("Start Transcription") {
                    if case .entry(let id) = model.pane, model.isScheduled(id) {
                        model.continueQueue()
                    } else {
                        model.start()
                    }
                }
                .keyboardShortcut("r")
                .disabled(!model.canStart)
                Button(model.stage.isPaused ? "Resume Transcription" : "Pause Transcription") {
                    if model.stage.isPaused { model.resume() } else { model.pause() }
                }
                .disabled(!model.stage.isPaused && !model.stage.isTranscribing)
                Button("Stop Transcription") { model.cancel() }
                    .disabled(model.busyEntry == nil || model.stage == .stopping)
                Divider()
                Button("New Folder…") { model.addFolder() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(model.foldersAreDamaged)
                Button("Manage Glossaries…") { model.manageGlossaries() }
                    .keyboardShortcut("g", modifiers: [.command, .option])
                Divider()
                LibraryTranscriptCommands(model: model)
                Divider()
                // Typing not yet handed to the model is flushed first.
                Button("Export…") { exportOpenTranscript() }
                    .keyboardShortcut("s")
                    .disabled(!canExportOpenTranscript)
            }
        }
    }
}
