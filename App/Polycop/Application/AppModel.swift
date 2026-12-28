// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import os

/// Everything the window shows, and the work behind it.
///
/// One job at a time. Each recording becomes an entry kept on disk. The
/// engine and the decoder run off the main actor, and every result is
/// delivered back here. Each job has a number, so a job cancelled after a
/// newer one starts cannot overwrite state the newer job already set.
///
/// Holds the stored state and the helpers shared by the AppModel+*.swift
/// extensions, one file per concern: models, glossaries, the transcription
/// queue, repeat repair, editing, export, the library, the pane, failures.
@Observable
final class AppModel {
    enum Stage: Equatable {
        case waiting
        case downloading(Double)
        case loading
        case decoding
        case transcribing(Double)
        case repairing(Double)
        case paused(Double)
        case stopping

        var isBusy: Bool { self != .waiting }

        /// Work actually under way, as opposed to waiting or paused.
        var isRunning: Bool {
            switch self {
            case .waiting, .paused: false
            case .downloading, .loading, .decoding, .transcribing, .repairing, .stopping: true
            }
        }
    }

    // The setter of these is internal rather than private: extensions in the
    // other AppModel+*.swift files assign them directly.
    var stage = Stage.waiting {
        didSet {
            if isBusy != stage.isBusy { isBusy = stage.isBusy }
            holdActivity(while: stage.isRunning)
        }
    }
    /// Whether any work is under way or paused. Kept apart from `stage` so a
    /// progress tick does not notify views that ask only whether work is active.
    private(set) var isBusy = false
    /// Every recording given to the app, newest first.
    var entries: [Entry] = [] { didSet { library.sync(entries, folders) } }
    @ObservationIgnored let library = LibraryFacts()
    /// Transcripts removed from the library in the last `keepsDeleted`, most
    /// recent first, so that a removal can be taken back.
    var recentlyDeleted: [Entry] = []
    var folders: [TranscriptFolder] = [] { didSet { library.syncFolders(entries, folders) } }
    /// The entry being transcribed, or paused part way through.
    var running: Entry.ID?
    /// The entry whose repeats are being transcribed again. Kept apart from
    /// `running` because a repair works on an already complete transcript.
    /// Stopping it, or quitting, loses only the repair; the entry keeps its
    /// state instead of becoming a stopped transcription.
    var repairing: Entry.ID?
    /// The entry any work is on, whichever kind.
    var busyEntry: Entry.ID? { running ?? repairing }
    var pane = Pane.new {
        didSet {
            guard pane != oldValue else { return }
            rememberOpenTranscript()
            rememberPlace(in: oldValue)
            // Leaving a transcript writes what was typed in it, and where it was left.
            savePending()
            player.stop()
            failure = nil
            isManagingModels = false
        }
    }
    /// The paragraph at the top of the transcript on screen, reported as the
    /// reader scrolls and kept with the entry only when it is left, so that
    /// scrolling writes nothing.
    @ObservationIgnored var readingParagraph: Int?
    private(set) var installed: Set<String> = []
    /// Whether Qwen3 Forced Aligner is installed, so that Qwen times sentences.
    private(set) var alignerInstalled = false
    var canAlignQwen: Bool {
        alignerInstalled && Memory.areLikelyToFit(ModelCatalog.qwen, ModelCatalog.qwenAligner)
    }
    private(set) var imported: [ModelStore.Imported] = []
    let player: Player
    /// Where a video's picture shows besides its page.
    let video: VideoPresentation
    /// Pauses playback for sleep and a change of output device, for as long as the model lives.
    @ObservationIgnored private let interruptions: PlaybackInterruptions
    /// The course glossaries, and each course's corrections beside them.
    let glossaryFolder: URL
    /// The downloaded models. Tests that transcribe read the user's, never
    /// writing to them.
    let modelFolder: URL
    /// Each course's corrections, read from disk once: every run of the course
    /// and the glossary editor ask for them.
    @ObservationIgnored var readCourseCorrections: [String: [CourseCorrection]] = [:]

    /// The file name of the chosen model. A name rather than a value, because
    /// the choice can be a catalogue entry or a file the user imported.
    var selected = ModelCatalog.recommended.id {
        didSet { defaults.set(selected, forKey: Self.selectedKey) }
    }

    /// Off by default: silence removal can discard speech along with the silence.
    var skipsSilence = false {
        didSet { defaults.set(skipsSilence, forKey: Self.skipsSilenceKey) }
    }
    /// The language spoken in the recordings that have not started, or
    /// `DecodingSettings.automaticLanguage`.
    var language = "fr" {
        didSet { defaults.set(language, forKey: Self.languageKey) }
    }
    /// Holds off idle sleep while a job runs. It cannot hold off the lid:
    /// closing a MacBook sleeps it whatever an application asks. A preference,
    /// so it is remembered across launches.
    var keepAwake = true {
        didSet {
            defaults.set(keepAwake, forKey: Self.keepAwakeKey)
            holdActivity(while: false)
            holdActivity(while: stage.isRunning)
        }
    }
    /// The New Transcription settings and Keep awake are remembered across
    /// launches, as a student keeps the same model and course for weeks.
    static let keepAwakeKey = "keepAwake"
    static let selectedKey = "selectedModel"
    static let skipsSilenceKey = "skipsSilence"
    static let languageKey = "language"
    static let glossaryKey = "glossaryName"
    /// The export chosen last, which a new transcript starts with.
    static let exportFormatKey = "exportFormat"
    static let exportTimecodesKey = "exportTimecodes"
    static let removesHesitationsKey = "removesHesitations"
    /// Where the preferences are kept; tests give settings of their own.
    @ObservationIgnored let defaults: UserDefaults
    let reading: ReadingSettings
    let layout: WindowLayout
    /// What went wrong, shown by the page on screen until it changes. A sheet
    /// keeps its failures to itself, or the page behind would show them too.
    var failure: String?
    /// A failure of the models while their sheet is open. It goes when the sheet does.
    var modelsFailure: String?
    /// Here rather than in the page's state, so that a model's failure knows
    /// where it will be seen. Opening leaves the page's failure behind.
    var isManagingModels = false {
        didSet {
            guard isManagingModels != oldValue else { return }
            modelsFailure = nil
            if isManagingModels { failure = nil }
        }
    }
    /// A failure that belongs to one transcript rather than to the library, so
    /// that it cannot appear under another one after the list moves on.
    var entryFailure: EntryFailure?

    /// A menu command cannot reach the state of a view, so it leaves a token
    /// here, as the library's column does, given no closure to reach it. The
    /// view that owns the sheet acts on a new one and clears it.
    var recordingsRequest: UUID?
    var newTranscriptionRequest: UUID?
    var folderRequest: FolderRequest?
    var glossariesRequest: UUID?
    var transcriptImportRequest: UUID?
    var storageFailure: String?
    /// What could not be read of the library itself when it opened: its folder,
    /// or the list of folders. A record that cannot be read has a row of its own.
    private(set) var libraryWarning: String?
    /// Records this version cannot read, listed but never written.
    private(set) var unavailable: [UnavailableRecord] = []
    /// Whether folder storage could not be read, blocking folder edits.
    private(set) var foldersAreDamaged = false
    /// The folder storage file that failed to decode, revealed by Show in Finder.
    private(set) var damagedFolderFile: String?
    private(set) var isShuttingDown = false
    /// The moments a file a record points to may have come or gone.
    @ObservationIgnored let fileChanges = FileChanges()
    var hasUnsavedHistory: Bool { !unsavedHistory.isEmpty || !unsavedGlossaries.isEmpty }

    /// Course glossaries, and the one sent with the next recordings added.
    var glossaries: [Glossary] = []
    /// The glossary files that cannot be read, named in the Glossaries window.
    var unreadableGlossaries: [String] = []
    var glossaryName: String? {
        didSet { defaults.set(glossaryName, forKey: Self.glossaryKey) }
    }

    /// Recordings being transcribed or waiting their turn.
    var hasWork: Bool { running != nil || !waiting.isEmpty }

    /// Recordings added and not yet transcribed, in the order they were added.
    var waiting: [Entry] { entries.filter { $0.state == .waiting }.sorted { $0.added < $1.added } }

    var nextInLine: Entry? { waiting.first { scheduled.contains($0.id) } }

    /// Serves entries one after another without reloading the weights, and is
    /// released once none is waiting, and before the process exits: a live
    /// context at termination aborts in the framework's static teardown.
    var engine: (any TranscriptionEngine)?
    var engineFile: String?
    /// Whether the loaded engine last ran with silence removal. whisper.cpp
    /// resets its time mapping only when the detector runs, so a call without
    /// it on the same engine would remap its times with the previous table.
    var engineSkipsSilence: Bool?
    var engineAligns: Bool?
    var work: Task<Void, Never>?
    var job = 0
    var scheduled: Set<Entry.ID> = []
    var downloadingModel: Model?
    let history: URL
    /// Writes records off the main actor, in order.
    let historyWriter: HistoryWriter
    /// Which models are installed, and how an engine opens.
    let engines: Engines
    var unsavedHistory: Set<Entry.ID> = []
    var unsavedGlossaries: [String: Glossary] = [:]
    /// The corrections of each transcript to step through, for as long as the
    /// app runs. Unobserved: views read `canUndo`, which observes `undoable`.
    @ObservationIgnored var corrections: [Entry.ID: CorrectionHistory] = [:]
    var undoable: Set<Entry.ID> = []
    /// Shows where an undo or a redo changed a transcript, one place a
    /// paragraph. Set by its page while there is one.
    @ObservationIgnored var showStep: [Entry.ID: ([TranscriptSelection.Position]) -> Void] = [:]
    /// Entries typed into and not written yet, and the write waiting for a
    /// pause in the typing.
    @ObservationIgnored var pendingSaves: Set<Entry.ID> = []
    @ObservationIgnored var pendingSave: Task<Void, Never>?
    /// When the write goes at the latest, and the wait that sets it, which tests shorten.
    @ObservationIgnored var saveBy = ContinuousClock.now
    @ObservationIgnored var longestSaveWait = TypingBuffer.longestWait

    /// What a transcription needs to continue after a pause. It lives as long
    /// as the app does: quitting loses a paused job, by decision, and its entry
    /// keeps what the pause had decoded.
    struct Transcription {
        let id: Entry.ID
        var samples: [Float] = []
    }
    var paused: Transcription?
    @ObservationIgnored var savedProgress = SavedProgress()
    var pausing = false
    var pausedAt = 0.0
    private var activity: NSObjectProtocol?

    /// The user's folders unless told otherwise: tests and a second copy of
    /// the app pass folders of their own.
    init(
        history: URL = HistoryStore.directory, glossaries: URL = GlossaryStore.directory,
        models: URL = ModelStore.directory, playbackCopies: URL = Player.copies,
        engines: Engines? = nil, defaults: UserDefaults = MemoryDefaults.forThisRun
    ) {
        self.defaults = defaults
        reading = ReadingSettings(defaults: defaults)
        layout = WindowLayout(defaults: defaults)
        keepAwake = defaults.object(forKey: Self.keepAwakeKey) as? Bool ?? true
        skipsSilence = defaults.object(forKey: Self.skipsSilenceKey) as? Bool ?? false
        if let remembered = defaults.object(forKey: Self.languageKey) as? String,
            DecodingSettings.offers(remembered)
        {
            language = remembered
        }
        self.history = history
        historyWriter = HistoryWriter(folder: history)
        glossaryFolder = glossaries
        modelFolder = models
        let player = Player(defaults: defaults, copies: playbackCopies)
        self.player = player
        video = VideoPresentation(player: player)
        interruptions = PlaybackInterruptions(player: player)
        self.engines = engines ?? .live(models: models)
        refreshInstalled()
        // What was chosen last, while it is still there; otherwise the
        // starting model and no glossary.
        if let remembered = defaults.object(forKey: Self.selectedKey) as? String,
            installed.contains(remembered)
        {
            selected = remembered
        } else {
            selected = ModelCatalog.startingModel(installed: installed).id
        }
        refreshGlossaries()
        if let remembered = defaults.object(forKey: Self.glossaryKey) as? String,
            self.glossaries.contains(where: { $0.name == remembered })
        {
            glossaryName = remembered
        }
        readLibrary()
        reopenTranscript()
        wirePlayerCommands()
    }

    /// What is on disk, at launch.
    private func readLibrary() {
        let library = HistoryStore.all(in: history)
        do {
            folders = Self.sorted(try HistoryStore.folders(in: history))
        } catch let error as HistoryStore.FolderReadError {
            Log.persistence.error(
                "folder store error in \(error.fileName): \(error.underlying, privacy: .private)")
            folders = Self.sorted(error.preservedFolders)
            foldersAreDamaged = true
            damagedFolderFile = error.fileName
            libraryWarning = error.localizedMessage
        } catch {
            // `HistoryStore.folders(in:)` wraps every read error in `FolderReadError`.
            assertionFailure("unexpected folder read error: \(error)")
        }
        entries = library.entries.filter { $0.removed == nil }
        recentlyDeleted = library.entries.filter { $0.removed != nil }
            .sorted { ($0.removed ?? .distantPast) > ($1.removed ?? .distantPast) }
        deleteExpired()
        unavailable = library.unavailable
        if library.isUnlisted {
            libraryWarning = String(
                localized: "The folder that holds your library could not be opened.")
        }
        // Recordings that never started stay waiting for the next Start.
        stopJobsCutShort()
    }

    func refreshInstalled() {
        installed = engines.installed()
        alignerInstalled = ModelStore.isInstalled(ModelCatalog.qwenAligner, in: modelFolder)
        imported = ModelStore.imported(in: modelFolder)
        if selectedCatalogue == nil { selected = ModelCatalog.recommended.id }
    }

    func entry(_ id: Entry.ID) -> Entry? {
        entries.first { $0.id == id }
    }

    /// Whether this job is still the one under way.
    func isCurrent(_ number: Int) -> Bool { number == job && !isShuttingDown }

    func beginJob() -> Int {
        job += 1
        return job
    }

    /// Called before the process exits. Freeing the context is what keeps the
    /// framework's static teardown from aborting.
    func shutDown() async {
        isShuttingDown = true
        // Typing first: the engine can take a while to stop, and the user may
        // force quit meanwhile.
        savePending()
        scheduled.removeAll()
        downloadingModel = nil
        stage = .stopping
        player.stop()
        player.discardCopy()
        pausing = false
        paused = nil
        job += 1
        // Kept in the list as stopped, to transcribe again after the next launch;
        // the recordings waiting stay in the queue. Repairs are excluded, since
        // their transcript is already complete.
        for entry in entries where entry.state == .running {
            updateEntry(entry.id) { $0.state = .stopped }
        }
        running = nil
        repairing = nil
        let stopping = work
        stopping?.cancel()
        _ = await stopping?.value
        work = nil
        // The last call on the engine's queue must have let go before the
        // context is freed, while the process is still alive to free it.
        await engine?.drain()
        releaseEngine()
        stage = .waiting
        // Writes asked so far, including those of the stopped job, reach the
        // disk before quitting.
        savePending()
        await finishWrites()
    }

    /// The user kept the window open after a failed final history write.
    func cancelTermination() {
        isShuttingDown = false
    }

    /// Held while work runs. Without it App Nap can slow a transcription whose
    /// window is hidden; with keep awake on, idle sleep is held off as well.
    private func holdActivity(while running: Bool) {
        if running, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: keepAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep,
                reason: "Transcribing a lecture")
        } else if !running, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }
}
