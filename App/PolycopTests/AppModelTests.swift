// SPDX-License-Identifier: GPL-3.0-or-later
// Every test of one subject, kept together.
// swiftlint:disable file_length

import AVFoundation
import Foundation
import Testing

@testable import Polycop

// Exercises the real engine and the model the app downloads, so the tests
// that transcribe run only where that model is installed. Each test keeps its
// history in a folder of its own.

private let clip = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "Fixtures/formats/clip.wav")
private let modelInstalled = ModelStore.isInstalled(ModelCatalog.recommended)
/// Qwen cuts the recording into windows and times sentences with its aligner.
private let qwenInstalled = ModelStore.isInstalled(ModelCatalog.qwen)
/// Silence removal and the repair of repeats are whisper.cpp features.
private let whisperInstalled = ModelStore.isInstalled(ModelCatalog.turbo)

/// A folder holding copies of the clip under the given names.
private func recordings(_ names: String...) throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in names {
        try FileManager.default.copyItem(at: clip, to: folder.appending(path: name))
    }
    return folder
}

/// The number of samples the app decodes from a recording.
private func samples(ofClip recording: URL) async throws -> Int {
    try await AudioDecoder.samples(of: recording).count
}

@MainActor
private func settle(_ model: AppModel) async throws {
    for _ in 0..<1200 where model.hasWork || model.stage.isBusy {
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(!model.hasWork)
}

/// A model for `body`, whose engine is let go of whatever happens inside: a test
/// ending with the engine alive aborts the process in Metal's teardown.
@MainActor
private func withModel(
    history: URL, engines: Engines? = nil, _ body: (AppModel) async throws -> Void
) async throws {
    let model = AppModel(history: history, engines: engines)
    do {
        try await body(model)
    } catch {
        await model.shutDown()
        throw error
    }
    await model.shutDown()
}

/// Three minutes of the clip with half a second between repeats, long enough to
/// pause between two windows of the engine.
private func longRecording(in folder: URL) async throws -> URL {
    let clipSamples = try await AudioDecoder.samples(of: clip)
    let gap = [Float](repeating: 0, count: AudioDecoder.sampleRate / 2)
    var samples: [Float] = []
    while samples.count < AudioDecoder.sampleRate * 180 {
        samples += clipSamples + gap
    }
    let url = folder.appending(path: "long.wav")
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(AudioDecoder.sampleRate),
        AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
    ]
    let file = try AVAudioFile(
        forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = try #require(
        AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)))
    let channel = try #require(buffer.floatChannelData?[0])
    try samples.withUnsafeBufferPointer { pointer in
        channel.update(from: try #require(pointer.baseAddress), count: samples.count)
    }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    try file.write(from: buffer)
    return url
}

extension LoadingAModel {
    @MainActor
    @Test(.enabled(if: modelInstalled))
    func recordingsRunInTurnAndStayInTheList() async throws {
        let folder = try recordings("lundi.wav", "mardi.wav")
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = folder.appending(path: "History")
        var entries: [Entry] = []

        try await withModel(history: history) { model in
            model.transcribe([
                folder.appending(path: "lundi.wav"), folder.appending(path: "mardi.wav"),
            ])
            model.start()
            #expect(model.entries.map(\.name) == ["mardi.wav", "lundi.wav"])
            #expect(model.running == model.entries[1].id)
            try await settle(model)

            #expect(model.entries.map(\.state) == [.finished, .finished])
            #expect(model.entries.allSatisfy { !$0.paragraphs.isEmpty })
            entries = model.entries
        }

        #expect(AppModel(history: history).entries == entries)
    }

    /// Cancel stops the recording under way; the next one still runs.
    @MainActor
    @Test(.enabled(if: modelInstalled))
    func cancellingStopsOnlyTheRecordingUnderWay() async throws {
        let folder = try recordings("lundi.wav", "mardi.wav")
        defer { try? FileManager.default.removeItem(at: folder) }

        try await withModel(history: folder.appending(path: "History")) { model in
            model.transcribe([
                folder.appending(path: "lundi.wav"), folder.appending(path: "mardi.wav"),
            ])
            model.start()
            model.cancel()
            try await settle(model)

            #expect(model.entries.map(\.name) == ["mardi.wav", "lundi.wav"])
            #expect(model.entries.map(\.state) == [.finished, .stopped])
        }
    }

    /// A transcription that skips silences says what it left out.
    @MainActor
    @Test(.enabled(if: whisperInstalled))
    func skippingSilencesReportsWhatWasLeftOut() async throws {
        let folder = try recordings("cours.wav")
        defer { try? FileManager.default.removeItem(at: folder) }
        let decoded = Double(try await samples(ofClip: clip)) / Double(AudioDecoder.sampleRate)

        try await withModel(history: folder.appending(path: "History")) { model in
            model.selected = ModelCatalog.turbo.id
            model.skipsSilence = true
            model.transcribe([folder.appending(path: "cours.wav")])
            model.start()
            try await settle(model)

            let entry = try #require(model.entries.first)
            let duration = try #require(entry.duration)
            let leftOut = try #require(entry.leftOut)
            #expect(entry.speech?.isEmpty == false)
            #expect(abs(duration - decoded) < 0.01)
            #expect(leftOut >= 0 && leftOut < duration)
        }
    }

    /// A pause then a resume leaves a mark where transcription started again.
    @MainActor
    @Test(.enabled(if: modelInstalled))
    func aResumeIsMarkedWhereItHappened() async throws {
        let folder = try recordings()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recording = try await longRecording(in: folder)

        try await withModel(history: folder.appending(path: "History")) { model in
            model.transcribe([recording])
            model.start()
            for _ in 0..<3000 {
                if case .transcribing(let progress) = model.stage, progress > 0 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            model.pause()
            for _ in 0..<3000 {
                if case .paused = model.stage { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard case .paused = model.stage else {
                Issue.record("the transcription never paused")
                return
            }
            model.resume()
            try await settle(model)

            let entry = try #require(model.entries.first)
            #expect(entry.state == .finished)
            #expect(entry.resumedAt?.count == 1)
            #expect((entry.resumedAt?.first ?? 0) > 0)
        }
    }
}

/// What an engine cannot do is neither recorded nor offered: Qwen skips no
/// silence, whatever the page held, and its repeats cannot be repaired.
@MainActor
@Test func aModelIsOnlyGivenWhatItsEngineDoes() throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    let model = AppModel(history: history)
    model.selected = ModelCatalog.qwen.id
    model.skipsSilence = true
    model.glossaryName = "Absent"

    model.transcribe([clip])

    let entry = try #require(model.entries.first)
    #expect(!model.silenceApplies && !model.glossaryApplies)
    #expect(!entry.skipsSilence)
    #expect(entry.glossary == nil && entry.prompt == nil)
    var looped = entry
    looped.publish(
        (0..<12).map { Segment(start: Double($0) * 30, end: Double($0 + 1) * 30, text: "Merci.") },
        partial: false)
    #expect(!looped.repeats.isEmpty)
    #expect(!model.canRepairRepeats(of: looped))
}

/// A folder holding no recording, a file gone or one the app may not read, or a
/// package, chosen with recordings, is left out, and the window names each one on
/// a line of its own, with why, in the words decoding gives the same state at
/// Start. Web links are named once, in the words the app had for them.
@MainActor
@Test func whatIsLeftOutOfTheRecordingsChosenIsNamed() throws {
    let folder = try recordings("lecture.wav", "locked.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let notes = folder.appending(path: "Notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: false)
    let gone = folder.appending(path: "gone.wav")
    let locked = folder.appending(path: "locked.wav")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    // A document saved as a folder, with a recording inside.
    let package = folder.appending(path: "Lecture.rtfd")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
    try FileManager.default.copyItem(at: clip, to: package.appending(path: "take.wav"))
    let web = try #require(URL(string: "https://example.com/watch"))
    let model = AppModel(history: folder.appending(path: "history"))

    model.transcribe([notes, folder.appending(path: "lecture.wav"), gone, locked, package, web])

    #expect(model.entries.map(\.recording.lastPathComponent) == ["lecture.wav"])
    let lines = try #require(model.failure).split(separator: "\n").map(String.init)
    #expect(lines.count == 5)
    #expect(lines.first?.hasPrefix("Notes ") == true)
    #expect(
        lines.dropFirst() == [
            AudioError.missing(gone).localizedDescription,
            AudioError.unreadable(locked, detail: "").localizedDescription,
            AudioError.unreadable(package, detail: "").localizedDescription,
            String(localized: "Choose audio or video files stored on this Mac."),
        ])

    model.transcribe([notes])

    #expect(model.entries.count == 1)
    #expect(model.failure?.hasPrefix("Notes ") == true)
}

/// A Finder alias or a symbolic link adds the recording it points to, which
/// decoding can read, rather than the link itself: once in one choice, again in
/// the next.
@MainActor
@Test func aLinkToARecordingAddsTheRecording() throws {
    let folder = try recordings("lecture.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let lecture = folder.appending(path: "lecture.wav")
    let alias = folder.appending(path: "lecture alias")
    try URL.writeBookmarkData(
        lecture.bookmarkData(
            options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil,
            relativeTo: nil),
        to: alias)
    let link = folder.appending(path: "link.wav")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: lecture)
    let model = AppModel(history: folder.appending(path: "history"))

    model.transcribe([alias, link, lecture])

    #expect(model.failure == nil)
    #expect(model.entries.map(\.recording.lastPathComponent) == ["lecture.wav"])

    model.transcribe([link])

    #expect(model.entries.map(\.recording.lastPathComponent) == ["lecture.wav", "lecture.wav"])
}

/// A folder adds the audio and video it holds at every level, in the Finder's
/// order, so that Week 2 comes before Week 2 extra and Week 10. A link inside
/// adds the recording it points to, and a recording the folder holds is added
/// once, however many times the choice reaches it. Its other files pass in
/// silence, as do hidden files and the inside of a package; one it holds that
/// the app may not read is named.
@MainActor
@Test func aFolderAddsTheRecordingsItHoldsAtEveryLevel() throws {
    let course = try recordings("locked.wav")
    defer { try? FileManager.default.removeItem(at: course) }
    let manager = FileManager.default
    let paths = [
        "Week 10/lecture.wav", "Week 2 extra/lecture.wav", "Week 2/lecture.wav", ".hidden.wav",
        "Tool.app/inside.wav",
    ]
    for path in paths {
        let file = course.appending(path: path)
        try manager.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: clip, to: file)
    }
    try Data("slides".utf8).write(to: course.appending(path: "Week 2/slides.pdf"))
    let locked = course.appending(path: "locked.wav")
    try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    let elsewhere = try recordings("talk.wav")
    defer { try? manager.removeItem(at: elsewhere) }
    let talk = elsewhere.appending(path: "talk.wav")
    try manager.createDirectory(
        at: course.appending(path: "Week 3"), withIntermediateDirectories: false)
    try manager.createSymbolicLink(
        at: course.appending(path: "Week 3/talk.wav"), withDestinationURL: talk)
    try manager.createSymbolicLink(
        at: course.appending(path: "Week 2/again.wav"),
        withDestinationURL: course.appending(path: "Week 2/lecture.wav"))
    let model = AppModel(history: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? manager.removeItem(at: model.history) }

    model.transcribe([course, course.appending(path: "Week 10/lecture.wav")])

    let added = model.entries.sorted { $0.added < $1.added }.map {
        $0.recording.resolvingSymlinksInPath()
    }
    let expected = [
        course.appending(path: "Week 2/lecture.wav"),
        course.appending(path: "Week 2 extra/lecture.wav"), talk,
        course.appending(path: "Week 10/lecture.wav"),
    ]
    #expect(added == expected.map { $0.resolvingSymlinksInPath() })
    #expect(model.failure == AudioError.unreadable(locked, detail: "").localizedDescription)
}

/// A revert is a step that can be taken back, so the repair, which rebuilds
/// the paragraphs, waits until it cannot.
@MainActor
@Test func aRepairKeepsARevertThatCanBeTakenBack() throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    var entry = Entry(
        recording: clip, modelFile: ModelCatalog.turbo.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish(
        (0..<12).map { Segment(start: Double($0) * 30, end: Double($0 + 1) * 30, text: "Merci.") },
        partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(history: history)
    #expect(model.canRepairRepeats(of: entry))

    model.edit(entry.id, paragraphAt: 0, text: "Corrigé.")
    model.revert(entry.id)
    model.repairRepeats(entry.id)

    #expect(!model.canRepairRepeats(of: try #require(model.entry(entry.id))))
    #expect(model.repairing == nil)
    model.undo(entry.id)
    #expect(model.entry(entry.id)?.paragraphs.first?.text == "Corrigé.")
}

/// Opens an isolated model on a transcript whose recording AVFoundation cannot
/// play directly, so playback prepares a decoded copy first and holds the asked
/// playhead deterministically.
@MainActor
private func withPreparedTranscript(
    configure: (inout Entry) -> Void = { _ in },
    _ body: (AppModel, Entry) async throws -> Void
) async throws {
    let ogg = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/formats/clip.ogg")
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var entry = Entry(
        recording: ogg, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish([Segment(start: 0, end: 3, text: "Un. Deux. Trois.")], partial: false)
    entry.state = .finished
    configure(&entry)
    let history = folder.appending(path: "History")
    try HistoryStore.write(entry, in: history)
    let model = AppModel(
        history: history, glossaries: folder.appending(path: "Glossaries"),
        playbackCopies: folder.appending(path: "Copies"), defaults: MemoryDefaults())
    model.pane = .entry(entry.id)
    do {
        try await body(model, entry)
    } catch {
        await model.shutDown()
        try? FileManager.default.removeItem(at: folder)
        throw error
    }
    // Writes asked meanwhile end first, or one would make the folder again.
    await model.shutDown()
    try? FileManager.default.removeItem(at: folder)
}

/// While a recording is prepared, the point asked for, which the playhead
/// shows, is where a step to the next paragraph counts from, and on leaving
/// where the reader left off.
@MainActor
@Test func thePointAskedWhilePreparingIsWhereStepsCountAndTheReaderLeft() async throws {
    try await withPreparedTranscript(configure: { entry in
        entry.paragraphs = [
            Transcript.Paragraph(start: 0, text: "Un."),
            Transcript.Paragraph(start: 1_000, text: "Deux."),
            Transcript.Paragraph(start: 2_000, text: "Trois."),
        ]
    }) { model, entry in
        // The point chosen is in the second paragraph, the cursor in the first.
        model.replay(entry.id, from: 1.2, leadIn: 0)
        let wasPreparing = model.player.isPreparing
        let stepped = model.stepParagraph(of: entry.id, by: 1, from: 0)
        model.pane = .new
        let kept = model.entry(entry.id)?.playbackPosition
        #expect(wasPreparing)
        #expect(stepped == 2)
        // The third paragraph, with the lead-in a step gives.
        #expect(kept == 1.5)
    }
}

/// Stop in the Playback menu keeps the playhead where it was pressed, rather
/// than sending it back to where the transcript was last left, and leaving
/// keeps that place.
@MainActor
@Test func stopKeepsThePlayheadWhereItWasPressed() async throws {
    try await withPreparedTranscript(configure: { $0.playbackPosition = 0.3 }) { model, entry in
        let steps = ParagraphSteps(
            model: model,
            facts: ParagraphSteps.Facts(entry: entry, hasRecording: true, hasTimedWords: false),
            state: PageNavigationState(), cursor: ParagraphCursor())

        model.readingParagraph = 0
        model.replay(entry.id, from: 1.2, leadIn: 0)
        let asked = model.player.playhead
        #expect(steps.canStop)
        steps.stop()
        let stopped = model.entry(entry.id)?.playbackPosition
        let stoppedParagraph = model.entry(entry.id)?.readingParagraph
        let closed = model.player.playhead == nil
        #expect(!steps.canStop)
        model.pane = .new
        let kept = model.entry(entry.id)?.playbackPosition
        let keptParagraph = model.entry(entry.id)?.readingParagraph
        #expect(asked == 1.2)
        #expect(closed)
        #expect(stopped == 1.2)
        #expect(stoppedParagraph == 0)
        #expect(kept == 1.2)
        #expect(keptParagraph == 0)
    }
}

/// The system's stop command keeps the playhead where it was pressed, as Stop
/// in the Playback menu does, ignores a late stop once closed, and leaving for
/// another transcript never writes the first one's playhead into the second.
@MainActor
@Test func remoteStopKeepsThePlayheadWhereItWasPressed() async throws {
    try await withPreparedTranscript(configure: { $0.playbackPosition = 0.3 }) { model, entry in
        var other = Entry(
            recording: entry.recording, modelFile: ModelCatalog.recommended.id, glossary: nil,
            skipsSilence: false, subtitles: false)
        other.publish([Segment(start: 0, end: 3, text: "Autre.")], partial: false)
        other.state = .finished
        other.playbackPosition = 0.5
        model.entries.append(other)

        model.replay(entry.id, from: 1.2, leadIn: 0)
        RemoteAction.stop.apply(to: model.player)
        #expect(model.player.playhead == nil)
        #expect(model.entry(entry.id)?.playbackPosition == 1.2)

        model.readingParagraph = 0
        RemoteAction.stop.apply(to: model.player)
        #expect(model.entry(entry.id)?.readingParagraph == nil)

        model.replay(entry.id, from: 1.8, leadIn: 0)
        model.pane = .entry(other.id)
        #expect(model.entry(entry.id)?.playbackPosition == 1.8)
        #expect(model.entry(other.id)?.playbackPosition == 0.5)
    }
}

/// The app the tests run in opens a library of its own: opening the user's
/// would mark what their own copy is transcribing as stopped.
@MainActor
@Test func theTestHostLeavesTheUsersLibraryAlone() {
    #expect(!PolycopApp.isSecondCopy)
    #expect(PolycopApp.library != HistoryStore.directory)
    #expect(PolycopApp.glossaries != GlossaryStore.directory)
    #expect(!PolycopApp.library.path.hasPrefix(URL.applicationSupportDirectory.path))
}

/// The app the tests run in keeps its settings in memory: its window's views
/// write theirs, such as the library's width, as soon as they are laid out.
@MainActor
@Test func theTestHostLeavesTheUsersPreferencesAlone() {
    #expect(PolycopApp.settings is MemoryDefaults)
}

/// A job cut short by quitting cannot resume, so it comes back stopped; a
/// recording that never started comes back waiting for the next Start.
@MainActor
@Test func workCutShortByQuittingComesBackStopped() async throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    var interrupted = Entry(
        recording: clip, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false, added: .now)
    interrupted.state = .running
    try HistoryStore.write(interrupted, in: history)
    let queued = Entry(
        recording: clip, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false, added: .now.addingTimeInterval(1))
    try HistoryStore.write(queued, in: history)

    let model = AppModel(history: history)
    await model.finishWrites()

    #expect(model.entries.map(\.state) == [.waiting, .stopped])
    #expect(HistoryStore.all(in: history).entries.map(\.state) == [.waiting, .stopped])
    #expect(model.nextInLine == nil)
}

@MainActor
@Test func failedHistoryWritesSurviveNavigationAndCanBeRetried() async throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: history.path)
        try? FileManager.default.removeItem(at: history)
    }
    var entry = Entry(
        recording: clip, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish([Segment(start: 0, end: 3, text: "Original.")], partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(history: history)
    model.pane = .entry(entry.id)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: history.path)
    model.edit(entry.id, paragraphAt: 0, text: "Correction.")
    model.pane = .new
    await model.finishWrites()
    #expect(model.hasUnsavedHistory)
    #expect(model.storageFailure != nil)
    await model.shutDown()
    #expect(await !model.retrySavingHistory())
    #expect(
        HistoryStore.all(in: history).entries.first?.paragraphs.first?.text == "Original.")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: history.path)
    #expect(await model.retrySavingHistory())
    #expect(model.storageFailure == nil)
    #expect(
        HistoryStore.all(in: history).entries.first?.paragraphs.first?.text == "Correction.")
    model.cancelTermination()
    #expect(!model.isShuttingDown)
}

@MainActor
@Test func failedRemovalKeepsTheEntryVisible() throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: history.path)
        try? FileManager.default.removeItem(at: history)
    }
    var entry = Entry(
        recording: clip, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(history: history)
    model.pane = .entry(entry.id)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: history.path)
    model.removeEntry(entry.id)
    #expect(model.entry(entry.id) != nil)
    #expect(model.pane == .entry(entry.id))
    #expect(model.failure != nil)
}

@MainActor
@Test func removingAnEntryForgetsItsPendingSave() throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    var entry = Entry(
        recording: clip, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish([Segment(start: 0, end: 3, text: "Original.")], partial: false)
    entry.state = .finished
    try HistoryStore.write(entry, in: history)
    let model = AppModel(history: history)
    model.edit(entry.id, paragraphAt: 0, text: "Correction.")
    #expect(model.pendingSaves.contains(entry.id))
    model.removeEntry(entry.id)
    #expect(model.pendingSaves.isEmpty)
    #expect(AppModel(history: history).entries.isEmpty)
}

extension LoadingAModel {
    /// A loop is transcribed again over its own stretch of audio, with silence
    /// removal, and nothing else in the transcript moves, its state included.
    @MainActor
    @Test(.enabled(if: whisperInstalled), arguments: [Entry.State.finished, .stopped])
    func transcribesTheRepeatsAgainAndLeavesTheRestAlone(state: Entry.State) async throws {
        let folder = try recordings("cours.wav")
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = folder.appending(path: "History")
        var entry = Entry(
            recording: folder.appending(path: "cours.wav"),
            modelFile: ModelCatalog.turbo.id, glossary: nil, skipsSilence: false,
            subtitles: false)
        let repeated = (0..<12).map {
            Segment(start: Double($0) * 0.25, end: Double($0) * 0.25 + 0.25, text: " Merci.")
        }
        let tail = Segment(start: 3.0, end: 3.5, text: " La fin du cours.")
        entry.publish(repeated + [tail], partial: state != .finished)
        entry.state = state
        try HistoryStore.write(entry, in: history)

        try await withModel(history: history) { model in
            #expect(model.entry(entry.id)?.repeats == [0...11])
            #expect(model.entry(entry.id)?.findings.repetitionWarning != nil)
            model.repairRepeats(entry.id)
            try await settle(model)

            let repaired = try #require(model.entry(entry.id))
            #expect(repaired.state == state)
            #expect(repaired.repeats.isEmpty)
            #expect(repaired.decoded.last == tail)
            #expect(!repaired.isSaved)
        }
    }

    /// Corrections are made on the text, and a repair rebuilds it.
    @MainActor
    @Test(.enabled(if: whisperInstalled))
    func refusesToTranscribeTheRepeatsAgainOnceTheTextIsCorrected() async throws {
        let folder = try recordings("cours.wav")
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = folder.appending(path: "History")
        var entry = Entry(
            recording: folder.appending(path: "cours.wav"),
            modelFile: ModelCatalog.turbo.id, glossary: nil, skipsSilence: false,
            subtitles: false)
        entry.publish(
            (0..<12).map {
                Segment(start: Double($0) * 0.25, end: Double($0) * 0.25 + 0.25, text: " Merci.")
            }, partial: false)
        entry.state = .finished
        try HistoryStore.write(entry, in: history)

        try await withModel(history: history) { model in
            model.edit(entry.id, paragraphAt: 0, text: "Corrigé.")
            model.repairRepeats(entry.id)

            #expect(model.running == nil)
            #expect(model.entry(entry.id)?.paragraphs.first?.text == "Corrigé.")
        }
    }
}

extension LoadingAModel {
    @MainActor
    @Test(.enabled(if: qwenInstalled), arguments: [false, true])
    func stoppingKeepsCompletedWindows(quitting: Bool) async throws {
        let folder = try recordings("short.wav")
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = try await longRecording(in: folder)
        let history = folder.appending(path: "History")
        try await withModel(history: history) { model in
            model.selected = ModelCatalog.qwen.id
            model.transcribe([audio])
            model.start()
            let id = try #require(model.entries.first?.id)
            var progressed = false
            for _ in 0..<1200 {
                if case .transcribing(let fraction) = model.stage, fraction > 0 {
                    progressed = true
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            try #require(progressed)
            if quitting {
                await model.shutDown()
            } else {
                model.cancel()
                try await settle(model)
            }
            let entry = try #require(model.entry(id))
            #expect(entry.state == .stopped)
            #expect(!entry.decoded.isEmpty)
            #expect(entry.isPartial)
            #expect(entry.sentenceTimes == true || !model.alignerInstalled)
            await model.finishWrites()
            #expect(HistoryStore.all(in: history).entries.first == entry)
        }
    }
}

/// The queue waits for a failed history write, so starting is not offered
/// until the write succeeds.
@MainActor
@Test func startingWaitsForAFailedHistoryWrite() async throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: history.path)
        try? FileManager.default.removeItem(at: history)
    }
    let model = AppModel(history: history)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: history.path)
    model.transcribe([clip])
    await model.finishWrites()
    #expect(!model.waiting.isEmpty)
    #expect(model.hasUnsavedHistory)
    #expect(!model.canStart)

    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: history.path)
    model.clearQueue()
}

// MARK: The queue and the library, with a scripted engine

// What these check is the queue and the files, not what a model writes, so
// they run everywhere, CI included, on the engine QueueTests scripts.

/// Corrections reach the library as they are typed. An export is a copy:
/// a later correction leaves it as it was, and the next export is a new file.
@MainActor
@Test func correctionsAreKeptAndAnExportIsACopy() async throws {
    let folder = try recordings("cours.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = folder.appending(path: "History")
    let text = folder.appending(path: "cours.txt")
    let second = folder.appending(path: "cours 2.txt")

    try await withModel(history: history, engines: Opener(ScriptedEngine()).engines) { model in
        model.transcribe([folder.appending(path: "cours.wav")])
        model.start()
        try await settle(model)
        let id = try #require(model.entries.first?.id)

        model.edit(id, paragraphAt: 0, text: "Premier essai.")
        model.savePending()
        await model.finishWrites()
        #expect(
            HistoryStore.all(in: history).entries.first?.paragraphs.first?.text
                == "Premier essai.")
        model.export(id, to: text)
        #expect(try String(contentsOf: text, encoding: .utf8).contains("Premier essai."))

        model.edit(id, paragraphAt: 0, text: "Second essai.")
        #expect(try String(contentsOf: text, encoding: .utf8).contains("Premier essai."))
        // Earlier versions read this to offer updating the file.
        #expect(model.entry(id)?.isSaved == false)

        model.export(id, to: second)
        #expect(try String(contentsOf: second, encoding: .utf8).contains("Second essai."))
        #expect(try String(contentsOf: text, encoding: .utf8).contains("Premier essai."))
        #expect(model.lastExport(of: try #require(model.entry(id))) == second)
    }
}

/// A recording whose own folder cannot be written still gets its files.
@MainActor
@Test func aTranscriptCanBeSavedIntoAnotherFolder() async throws {
    let folder = try recordings("cours.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let elsewhere = folder.appending(path: "Ailleurs")
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)

    try await withModel(
        history: folder.appending(path: "History"), engines: Opener(ScriptedEngine()).engines
    ) { model in
        model.transcribe([folder.appending(path: "cours.wav")])
        model.start()
        try await settle(model)
        let id = try #require(model.entries.first?.id)

        model.export(id, to: elsewhere.appending(path: "cours.txt"))

        #expect(model.entry(id)?.saved.map(\.lastPathComponent) == ["cours.txt"])
        #expect(
            FileManager.default.fileExists(
                atPath: elsewhere.appending(path: "cours.txt").path(percentEncoded: false)))
    }
}

@MainActor
@Test func quittingWhileCancellationFinishesDoesNotRestartTheQueue() async throws {
    let folder = try recordings("one.wav", "two.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(
        history: folder.appending(path: "History"), engines: Opener(ScriptedEngine()).engines)
    model.transcribe([folder.appending(path: "one.wav"), folder.appending(path: "two.wav")])
    model.start()
    model.cancel()
    await model.shutDown()
    await Task.yield()
    #expect(model.running == nil)
    #expect(model.nextInLine == nil)
    #expect(model.stage == .waiting)
    // The recording under way is stopped; the one that never started stays queued.
    #expect(model.entries.map(\.state) == [.waiting, .stopped])
    model.transcribe([clip])
    model.start()
    #expect(model.entries.count == 2)
}

@MainActor
@Test func recoveringStorageByMovingAnEntryRestartsTheQueue() async throws {
    let folder = try recordings("one.wav")
    let history = folder.appending(path: "History")
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: history.path)
        try? FileManager.default.removeItem(at: folder)
    }
    try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
    let model = AppModel(history: history, engines: Opener(ScriptedEngine()).engines)
    let destination = try model.createFolder(named: "Course")
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o500], ofItemAtPath: history.path)
    model.transcribe([folder.appending(path: "one.wav")])
    let id = try #require(model.entries.first?.id)
    await model.finishWrites()
    model.start()
    #expect(model.running == nil)
    #expect(model.hasUnsavedHistory)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: history.path)
    model.moveEntry(id, to: destination)
    await model.finishWrites()
    #expect(!model.hasUnsavedHistory)
    // The scripted job can start and finish while the write is awaited, so
    // what is checked is that it ran, not that it is still running.
    try await settle(model)
    #expect(model.entry(id)?.state == .finished)
    await model.shutDown()
}

@MainActor
@Test func anEntryWhoseFirstWriteFailedCanBeRemoved() async throws {
    let folder = try recordings("one.wav")
    let history = folder.appending(path: "History")
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: history.path)
        try? FileManager.default.removeItem(at: folder)
    }
    try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
    let model = AppModel(history: history, engines: Opener(ScriptedEngine()).engines)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o500], ofItemAtPath: history.path)
    model.transcribe([folder.appending(path: "one.wav")])
    let id = try #require(model.entries.first?.id)
    await model.finishWrites()
    model.start()
    #expect(model.hasUnsavedHistory)
    model.removeEntry(id)
    #expect(model.entries.isEmpty)
    #expect(!model.hasUnsavedHistory)
    await model.shutDown()
}

@MainActor
@Test func runningTranscriptCannotBeDuplicated() async throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    let model = AppModel(history: history, engines: Opener(ScriptedEngine()).engines)
    model.transcribe([clip])
    model.start()
    let id = try #require(model.entries.first?.id)
    #expect(model.duplicate(id) == nil)
    await model.shutDown()
}

@MainActor
@Test func recordingsAddedDuringABatchWaitForAnotherStart() async throws {
    let folder = try recordings("first.wav", "later.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    try await withModel(
        history: folder.appending(path: "History"), engines: Opener(ScriptedEngine()).engines
    ) { model in
        model.transcribe([folder.appending(path: "first.wav")])
        model.start()
        model.transcribe([folder.appending(path: "later.wav")])
        for _ in 0..<1200 where model.stage.isBusy {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.stage == .waiting)
        #expect(model.running == nil)
        #expect(model.entries.first?.state == .waiting)
        #expect(model.entries.last?.state == .finished)
        #expect(model.canStart)
    }
}

/// Until asked, then: Add to Queue puts them behind the one running, with the
/// settings on the page, and they run on the same engine.
@MainActor
@Test func recordingsAddedDuringABatchJoinItWhenAsked() async throws {
    let folder = try recordings("first.wav", "later.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let opener = Opener(ScriptedEngine(holdsAt: 1))
    try await withModel(history: folder.appending(path: "History"), engines: opener.engines) {
        model in
        #expect(model.startAction == .nothing)
        model.transcribe([folder.appending(path: "first.wav")])
        #expect(model.startAction == .start(count: 1))
        model.start()
        for _ in 0..<2000 where !opener.engine.isHolding {
            try await Task.sleep(for: .milliseconds(5))
        }
        model.transcribe([folder.appending(path: "later.wav")])
        let later = try #require(model.entries.first { $0.name == "later.wav" })
        #expect(model.startAction == .addToQueue(count: 1))
        #expect(!model.isScheduled(later.id))

        model.addToQueue()
        #expect(model.isScheduled(later.id))
        #expect(model.startAction == .showProgress(name: "first.wav", waiting: 1))
        opener.engine.release()
        try await settle(model)
        #expect(model.entries.allSatisfy { $0.state == .finished })
        #expect(opener.opened == 1)
    }
}

/// The window opens on the transcript left open, as long as the library still
/// has it, with its row in view. Anything else opens on New Transcription.
@MainActor
@Test func theWindowOpensOnTheTranscriptLeftOpen() async throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    let defaults = MemoryDefaults()
    let folder = UUID()
    var kept = Entry(
        recording: clip, modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    kept.publish([Segment(start: 0, end: 3, text: "Made up.")], partial: false)
    kept.state = .finished
    kept.folderID = folder
    try HistoryStore.write(kept, in: history)

    func reopened() async -> AppModel.Pane {
        let model = AppModel(history: history, defaults: defaults)
        let pane = model.pane
        await model.shutDown()
        return pane
    }

    #expect(await reopened() == .new)

    let model = AppModel(history: history, defaults: defaults)
    model.pane = .entry(kept.id)
    await model.finishWrites()
    #expect(await reopened() == .entry(kept.id))
    #expect(WindowLayout(defaults: defaults).openFolders == [folder])

    // Only a transcript is opened again.
    model.pane = .unidentifiedFiles
    #expect(await reopened() == .new)
    model.pane = .new
    #expect(await reopened() == .new)

    // A library that cannot show it now does not forget it for the next launch.
    model.pane = .entry(kept.id)
    await model.finishWrites()
    let elsewhere = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: elsewhere) }
    let empty = AppModel(history: elsewhere, defaults: defaults)
    #expect(empty.pane == .new)
    await empty.shutDown()
    #expect(await reopened() == .entry(kept.id))

    // In Recently Deleted, it is not in the library.
    model.removeEntries([kept.id])
    await model.finishWrites()
    #expect(model.recentlyDeleted.map(\.id) == [kept.id])
    #expect(await reopened() == .new)

    for stored in [UUID().uuidString, "not one"] {
        defaults.set(stored, forKey: "openTranscript")
        #expect(await reopened() == .new)
    }
    await model.shutDown()
}

/// A folder removed for good leaves nothing behind in the preferences.
@MainActor
@Test func removingAFolderForgetsItWasOpen() async throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: history) }
    let model = AppModel(history: history, defaults: MemoryDefaults())
    let folder = try model.createFolder(named: "Made up")
    model.layout.openFolders.insert(folder)
    try model.removeFolder(folder)
    #expect(model.layout.openFolders.isEmpty)
    await model.shutDown()
}

/// A video's picture opens the player only while its transcript is the one
/// shown: leaving the page stops the player before the page's own work learns
/// of it, and a picture read for the page left must not open there, where
/// Space would play it.
@MainActor
@Test func aPictureReadForATranscriptLeftStaysOutOfThePlayer() throws {
    let folder = try recordings("first.wav", "second.wav")
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(history: folder.appending(path: "history"))
    defer { model.player.stop() }
    model.transcribe([folder.appending(path: "first.wav"), folder.appending(path: "second.wav")])
    let first = try #require(model.entries.first { $0.recording.lastPathComponent == "first.wav" })
    let second = try #require(
        model.entries.first { $0.recording.lastPathComponent == "second.wav" })
    model.pane = .entry(second.id)

    model.prepare(model.recording(of: first), of: first.id, at: 0)

    #expect(model.player.recording == nil)

    model.prepare(model.recording(of: second), of: second.id, at: 0)

    #expect(model.player.recording == model.recording(of: second))
}
