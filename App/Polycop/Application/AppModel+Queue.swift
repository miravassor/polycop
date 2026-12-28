// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os
import UniformTypeIdentifiers

/// What the Start step of the New transcription page offers, from what waits
/// and what runs.
nonisolated enum StartAction: Equatable {
    /// Nothing waits.
    case nothing
    /// Recordings wait and nothing runs.
    case start(count: Int)
    /// Recordings were added while others run or a model downloads; they
    /// join the queue only when asked, with the settings on the page then.
    case addToQueue(count: Int)
    /// A recording runs, and none was added since.
    case showProgress(name: String, waiting: Int)
    /// Recordings wait, and starting waits for the library to be saved.
    case waitingForSave(count: Int)
}

/// What the page of a recording that has not started offers.
nonisolated enum WaitingStep: Equatable {
    /// The model it needs is downloading.
    case download
    /// In line behind the one running; `after` names it when this one is next.
    case turn(after: String?)
    /// Nothing runs, so Start begins the `count` recordings waiting.
    case start(count: Int)
    /// Others run, and it joins them when asked.
    case addToQueue
    /// Starting waits for the library to be saved.
    case save
}

extension AppModel.Stage {
    /// How far the step under way is, for the steps that can tell.
    var fraction: Double? {
        switch self {
        case .downloading(let fraction), .transcribing(let fraction),
            .repairing(let fraction), .paused(let fraction):
            fraction
        case .waiting, .loading, .decoding, .stopping: nil
        }
    }

    var isTranscribing: Bool { if case .transcribing = self { true } else { false } }
    var isPaused: Bool { if case .paused = self { true } else { false } }
    var isDownloading: Bool { if case .downloading = self { true } else { false } }

    /// The words for the work under way, the same in the library and on the
    /// transcript's page, so a state never has two names.
    var title: String {
        switch self {
        case .downloading: String(localized: "Downloading the model")
        case .transcribing: String(localized: "Transcribing")
        case .repairing: String(localized: "Transcribing the repeats")
        case .paused: String(localized: "Paused")
        case .stopping: String(localized: "Stopping")
        case .waiting, .loading, .decoding: String(localized: "Preparing")
        }
    }

    /// The title with how far it is, for a line of its own.
    var line: String {
        guard let fraction else { return title }
        return "\(title) · \(fraction.formatted(.percent.precision(.fractionLength(0))))"
    }
}

extension AppModel {
    /// Whether a recording waits for the model being downloaded, which it
    /// needs before it can start. The stage is read last: each library row
    /// asks, and a row that reads it is drawn again at every step of progress.
    func isWaitingForDownload(_ entry: Entry) -> Bool {
        isWaitingForDownload(state: entry.state, modelFile: entry.modelFile)
    }

    func isWaitingForDownload(_ item: LibraryItem) -> Bool {
        isWaitingForDownload(state: item.state, modelFile: item.modelFile)
    }

    private func isWaitingForDownload(state: Entry.State, modelFile: String) -> Bool {
        state == .waiting && downloadingModel?.id == modelFile && stage.isDownloading
    }

    func waitingStep(for entry: Entry) -> WaitingStep? {
        guard entry.state == .waiting else { return nil }
        if isWaitingForDownload(entry) { return .download }
        if isScheduled(entry.id), stage.isBusy || busyEntry != nil {
            let isNext = nextInLine?.id == entry.id
            return .turn(after: isNext ? running.flatMap(self.entry)?.name : nil)
        }
        switch startAction {
        case .start(let count): return .start(count: count)
        case .addToQueue: return .addToQueue
        case .waitingForSave: return .save
        case .nothing, .showProgress: return nil
        }
    }

    /// Recordings added and not yet asked for.
    var unscheduled: [Entry] { waiting.filter { !isScheduled($0.id) } }

    /// The language recordings not started yet will be transcribed in, if it is
    /// known before they run.
    var toldLanguage: String? {
        languageApplies && language != DecodingSettings.automaticLanguage ? language : nil
    }

    var startAction: StartAction {
        if canStart { return .start(count: waiting.count) }
        if !isShuttingDown, stage.isBusy || busyEntry != nil, !unscheduled.isEmpty {
            return .addToQueue(count: unscheduled.count)
        }
        if let running, let entry = entry(running) {
            return .showProgress(name: entry.name, waiting: waiting.count)
        }
        if !waiting.isEmpty, hasUnsavedHistory { return .waitingForSave(count: waiting.count) }
        return .nothing
    }

    /// Whether a transcript that stopped part way can continue from there now.
    /// Continuing lays out the whole text again, which the user's corrections
    /// would not survive. It runs at once or not at all: waiting its turn, its
    /// text could be corrected in the meantime. The stage is read late, as a
    /// page reads this at every step of other work, and the corrections last, as
    /// they run over the whole text.
    func canResume(_ entry: Entry) -> Bool {
        entry.state == .stopped && !entry.decoded.isEmpty && entry.hasRecording
            && isInstalled(entry.modelFile) && !isShuttingDown && !hasUnsavedHistory
            && busyEntry == nil && nextInLine == nil && !stage.isBusy
            && canRebuildParagraphs(of: entry)
    }

    /// Continues a stopped transcript with the settings it was given, whatever
    /// the page holds now. Its samples are gone, so the recording is converted
    /// again.
    func resumeStopped(_ id: Entry.ID) {
        TypingBuffer.flush()
        refreshInstalled()
        guard let entry = entry(id), canResume(entry) else { return }
        failure = nil
        updateEntry(id) { $0.state = .waiting }
        scheduled.insert(id)
        startNext()
    }

    /// Puts the recordings added since behind those running, with the settings
    /// on the page now, as Start would. The queue takes them in turn when the
    /// running one, or the model download, finishes.
    func addToQueue() {
        guard case .addToQueue = startAction else { return }
        failure = nil
        let added = unscheduled
        let (glossary, lost) = chosenGlossary()
        for entry in added {
            updateEntry(entry.id) {
                $0.adopt(
                    modelFile: selected, glossary: glossary, language: language,
                    skipsSilence: skipsSilence && silenceApplies)
            }
        }
        scheduled.formUnion(added.map(\.id))
        if let lost { failure = lostGlossary(lost) }
    }

    /// What the Open panel offers as a recording, and what a folder's walk keeps.
    nonisolated static let recordingTypes: [UTType] = [.audio, .movie]

    /// The recordings the chosen files stand for, and a line for each of the
    /// others saying why it was left out: a file gone or unreadable in the
    /// words decoding uses at Start. A Finder alias or a symbolic link stands
    /// for the file it points to, and a folder for the recordings it holds. A
    /// package, such as a document saved as a folder, is one file. Each
    /// recording is added once, where it first shows: one choice has one set
    /// of settings, so a second copy would only transcribe it twice.
    static func recordings(among files: [URL]) -> (recordings: [URL], leftOut: [String]) {
        var recordings: [URL] = []
        var leftOut: [String] = []
        var hasWebLinks = false
        for file in files {
            guard file.isFileURL else {
                hasWebLinks = true
                continue
            }
            do {
                let recording = try URL(resolvingAliasFileAt: file)
                let values = try recording.resourceValues(forKeys: [
                    .isDirectoryKey, .isPackageKey, .isRegularFileKey, .isReadableKey,
                ])
                if values.isDirectory == true, values.isPackage != true {
                    let reported = leftOut.count
                    let held = Self.recordings(in: recording, leftOut: &leftOut)
                    // A folder that could not be read has said so already.
                    if held.isEmpty, leftOut.count == reported {
                        let name = file.lastPathComponent
                        leftOut.append(String(localized: "\(name) holds no audio or video."))
                    }
                    recordings += held
                } else if values.isRegularFile == true, values.isReadable == true {
                    recordings.append(recording)
                } else {
                    leftOut.append(
                        Self.reason(.unreadable(file, detail: "Expected a readable file")))
                }
            } catch let error as CocoaError
                where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
            {
                // An alias whose file is gone throws the second.
                leftOut.append(Self.reason(.missing(file)))
            } catch {
                leftOut.append(Self.reason(.unreadable(file, detail: error.localizedDescription)))
            }
        }
        if hasWebLinks {
            leftOut.append(String(localized: "Choose audio or video files stored on this Mac."))
        }
        var seen: Set<String> = []
        let once = recordings.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
        return (once, leftOut)
    }

    /// The line saying why a file is left out. Its detail, which the line
    /// leaves out, goes to the log.
    private static func reason(_ error: AudioError) -> String {
        let detail = String(describing: error)
        Log.media.notice("a chosen file was left out: \(detail, privacy: .private)")
        return error.localizedDescription
    }

    /// The audio and video files a folder holds, at every level, in the
    /// Finder's order, with a line for each of them, or each folder inside,
    /// that cannot be read. Its other files are not what was chosen, so they
    /// are passed over in silence. Hidden files and the inside of packages are
    /// skipped. A link stands for the file it points to, as when chosen on its
    /// own, but a link to a folder is not followed, so that a folder linking to
    /// one that holds it still ends.
    private static func recordings(in folder: URL, leftOut: inout [String]) -> [URL] {
        let keys: Set<URLResourceKey> = [
            .isAliasFileKey, .isRegularFileKey, .isReadableKey, .contentTypeKey,
        ]
        var unreadable: [String] = []
        guard
            let files = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { url, error in
                    unreadable.append(
                        Self.reason(.unreadable(url, detail: error.localizedDescription)))
                    return true
                })
        else {
            leftOut.append(Self.reason(.unreadable(folder, detail: "No enumerator")))
            return []
        }
        // Each recording with where it sits in the folder, which sets its place.
        var held: [(place: URL, recording: URL)] = []
        for case let place as URL in files {
            // A file gone since the folder was listed, or a link whose file is
            // gone, is no recording to add.
            guard var values = try? place.resourceValues(forKeys: keys) else { continue }
            var recording = place
            if values.isAliasFile == true {
                // Not chosen itself, so it mounts no volume, which could hold
                // the window.
                guard let target = try? URL(resolvingAliasFileAt: place, options: .withoutMounting),
                    let targetValues = try? target.resourceValues(forKeys: keys)
                else { continue }
                (recording, values) = (target, targetValues)
            }
            guard values.isRegularFile == true, let type = values.contentType,
                recordingTypes.contains(where: type.conforms(to:))
            else { continue }
            if values.isReadable == true {
                held.append((place, recording))
            } else {
                unreadable.append(
                    Self.reason(.unreadable(place, detail: "Expected a readable file")))
            }
        }
        leftOut += unreadable
        // Name by name, as the Finder sorts, so that a folder comes before
        // the ones whose names it starts.
        let sorted = held.sorted { first, second in
            for (one, other) in zip(first.place.pathComponents, second.place.pathComponents)
            where one != other {
                return one.localizedStandardCompare(other) == .orderedAscending
            }
            return first.place.pathComponents.count < second.place.pathComponents.count
        }
        return sorted.map(\.recording)
    }
}
