// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Polycop

// Every value of what 0.5.0 writes, so that a property renamed, made required or
// read differently shows. The record gathers what several runs write, so that it
// holds at once every optional property 0.5.0 sets.

private func record() throws -> Entry {
    try JSONDecoder().decode(
        Entry.self, from: Data(contentsOf: recordFixtures.appending(path: "entry-0.5.0.json")))
}

@MainActor
@Test func theSettingsOfARecordWrittenBy050AreRead() throws {
    let entry = try record()

    #expect(entry.id == UUID(uuidString: "5E6F7A8B-9C0D-4E5F-8A1B-2C3D4E5F6A7B"))
    #expect(entry.requires == nil)
    #expect(entry.recording == URL(string: "file:///Users/student/Cours/Cours%2012.m4a"))
    #expect(entry.title == "Cours 12 (2).m4a")
    #expect(entry.bookmark == Data("synthetic bookmark, never resolved".utf8))
    #expect(entry.added == Date(timeIntervalSinceReferenceDate: 782_000_000))
    #expect(entry.modelFile == "ggml-large-v3-turbo.bin")
    #expect(entry.glossary == "Philosophie")
    #expect(entry.prompt == "Descartes, cogito, Méditations métaphysiques.")
    #expect(entry.language == DecodingSettings.automaticLanguage)
    #expect(entry.skipsSilence)
    #expect(entry.subtitles)
    #expect(entry.textLayout == .markdown)
    #expect(entry.exportsWord == true)
    #expect(entry.includesTimes == false)
    #expect(entry.exportsSubtitles == true)
    #expect(entry.exportFormat == .subtitles)
    #expect(!entry.exportsTimes)
    #expect(entry.removesHesitations == true)
    #expect(entry.keepsSettings == true)
    #expect(
        entry.courseCorrections
            == [CourseCorrection(text: "des cartes", replacement: "Descartes")])
    #expect(entry.state == .finished)
    #expect(entry.importSource == "Cours 12.srt")
    #expect(entry.saved == [URL(string: "file:///Users/student/Cours/Cours%2012%20(2).srt")])
    #expect(entry.savedDigests == ["0123456789abcdef"])
    #expect(entry.isSaved)
    #expect(entry.folderID == UUID(uuidString: "1A2B3C4D-5E6F-4A1B-8C2D-3E4F5A6B7C8D"))
    #expect(entry.isPinned == true)
    #expect(
        entry.flairs == [
            TranscriptFlair(kind: .urgent, title: "Urgent", color: .red),
            TranscriptFlair(kind: .exam, title: "Exam", color: .purple),
            TranscriptFlair(title: "Partiel", color: .blue),
            TranscriptFlair(title: "", color: .green),
        ])
    #expect(entry.removed == Date(timeIntervalSinceReferenceDate: 782_100_000))
    #expect(entry.readingParagraph == 1)
    #expect(entry.playbackPosition == 4.5)
}

@Test func theTextOfARecordWrittenBy050IsRead() throws {
    let entry = try record()

    #expect(
        entry.decoded == [
            Segment(
                start: 0, end: 2.5, text: "Bonjour à tous.", speaker: "S01",
                words: [
                    .init(text: "Bonjour", start: 0, end: 0.8, confidence: 0.92),
                    .init(text: "à", start: 0.8, end: 1, confidence: 0.88),
                    .init(text: "tous.", start: 1, end: 2.5, confidence: 0.95),
                ]),
            Segment(
                start: 4, end: 6, text: "Nous parlons de Descartes.", speaker: "S01",
                words: [.init(text: "Nous", start: 4, end: 4.3)]),
        ])
    #expect(
        entry.paragraphs == [
            .init(start: 0, text: "Bonjour à toutes et à tous."),
            .init(start: 4000, text: "Speaker 1: Nous parlons de Descartes."),
        ])
    #expect(
        entry.originalParagraphs == [
            .init(start: 0, text: "Speaker 1: Bonjour à tous."),
            .init(start: 4000, text: "Speaker 1: Nous parlons de Descartes."),
        ])
    #expect(entry.reviewMarks == [4000])
    #expect(!entry.showsCredits)
    #expect(!entry.isPartial)
    #expect(entry.isEdited)
    #expect(entry.glossaryWarning == "The glossary is long.")
    #expect(entry.dismissedWarnings == ["gaps", "resumed"])
    #expect(entry.duration == 6.5)
    #expect(entry.transcribedIn == 12.25)
    #expect(entry.speech == [0...2.5, 4...6])
    #expect(entry.resumedAt == [4])
    #expect(entry.sentenceTimes == true)
}

@Test func foldersWrittenBy050KeepTheirPlacesAndColours() throws {
    let history = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: history) }
    for name in ["folders", "folder-details"] {
        try FileManager.default.copyItem(
            at: recordFixtures.appending(path: "\(name)-0.5.0.json"),
            to: history.appending(path: "\(name).json"))
    }

    let top = try #require(UUID(uuidString: "1A2B3C4D-5E6F-4A1B-8C2D-3E4F5A6B7C8D"))
    let coloured = try #require(UUID(uuidString: "2B3C4D5E-6F7A-4B2C-9D3E-4F5A6B7C8D9E"))
    let nested = try #require(UUID(uuidString: "3C4D5E6F-7A8B-4C3D-AE4F-5A6B7C8D9E0F"))
    let alone = try #require(UUID(uuidString: "4D5E6F7A-8B9C-4D4E-BF5A-6B7C8D9E0F1A"))
    #expect(
        try HistoryStore.folders(in: history) == [
            TranscriptFolder(id: top, name: "Philosophie", color: .green),
            TranscriptFolder(id: coloured, name: "Méditations", parentID: top, color: .blue),
            TranscriptFolder(id: nested, name: "Cogito", parentID: top),
            TranscriptFolder(id: alone, name: "Archives"),
        ])
}

/// Records and folder details hold these names, so a new name is added and none
/// is changed. A name this version does not know reads as no kind or colour.
@Test func theStoredNamesOfFlairsAndColoursStayTheSame() {
    #expect(
        TranscriptFlair.Kind.allCases.map(\.rawValue) == ["done", "todo", "urgent", "exam"])
    #expect(
        FolderColor.allCases.map(\.rawValue) == [
            "red", "orange", "yellow", "green", "blue", "purple", "gray",
        ])
}

/// Records hold these names too, and one this version does not know refuses the
/// whole record.
@Test func theStoredNamesOfTextLayoutsAndStatesStayTheSame() throws {
    #expect(
        Transcript.TextLayout.allCases.map(\.rawValue) == [
            "timestamped", "plain", "markdown", "word",
        ])
    for (name, state) in [("waiting", Entry.State.waiting), ("running", .running)] {
        let stored = Data(#"{"\#(name)": {}}"#.utf8)
        #expect(try JSONDecoder().decode(Entry.State.self, from: stored) == state)
    }
}

/// The copy of the library 0.5.0 takes, laid out by hand: a later version knows
/// it as that version's, and takes a transcript deleted for good out of it.
@Test func aCopyOfTheLibraryMadeBy050IsStillKnown() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = try #require(UUID(uuidString: "5E6F7A8B-9C0D-4E5F-8A1B-2C3D4E5F6A7B"))
    let history = root.appending(path: "History")
    let snapshots = root.appending(path: "Snapshots")
    let copy = snapshots.appending(path: "2026-11-30T101500 before 0.5.0/History")
    for folder in [history, copy] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: recordFixtures.appending(path: "entry-0.5.0.json"),
            to: folder.appending(path: id.uuidString + ".json"))
    }

    LibrarySnapshots.take(before: "0.5.0", in: root)
    try HistoryStore.delete(id, in: history)

    let copies = try FileManager.default.contentsOfDirectory(
        atPath: snapshots.path(percentEncoded: false))
    #expect(copies.count == 1)
    let kept = try FileManager.default.contentsOfDirectory(
        atPath: copy.path(percentEncoded: false))
    #expect(kept.isEmpty)
}
