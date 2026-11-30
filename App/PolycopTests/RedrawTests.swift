// SPDX-License-Identifier: GPL-3.0-or-later
// Every test of one subject, kept together.
// swiftlint:disable file_length

// What it counts exists in Debug builds alone (`Redraws`).
#if DEBUG

    import AppKit
    import Testing

    @testable import Polycop

    // What each change on the page of a lecture redraws of the window's
    // structure: the views that declare the split view, the toolbar and the
    // inspector, counted in bodies run (`Redraws`) by the window's own model, so
    // that the pages other tests host meanwhile add nothing.

    /// A change a reader makes on the page, or that playback makes.
    private enum Change: CaseIterable {
        /// A key typed in a paragraph, which stays in its text view for a while.
        case key
        /// The pointer moving onto another paragraph, in the text or on the timeline.
        case pointer
        /// Playback reaching another word of the same paragraph.
        case wordHeard
        /// A click into another paragraph than the one being edited.
        case click
        /// The transcript's first correction, which Undo and the library's edited
        /// mark show.
        case firstCorrection
        /// Typing handed to the model, after the first correction of the transcript.
        case handover
        /// Find's Replace All, with its write.
        case replaceAll
        /// The record written once typing stops.
        case write
        /// A key typed in Find, which shows what it finds.
        case findKey
        /// Typing handed to the model while Find shows its results.
        case handoverWhileFinding
        /// A paragraph flagged for review, which the tools count.
        case flag
        /// The transcript renamed, as its row and the window's title say.
        case rename
        /// A warning about the text dismissed, which the inspector lists.
        case dismissWarning
        /// Work starting on another recording, which only a fix of the repeats
        /// waits for, and this lecture has none.
        case jobStarts
        /// That work going on.
        case jobProgress
        /// That work ending.
        case jobEnds
        /// The disk of the recording unmounted, as the system tells the app.
        case recordingGone
        /// The disk mounted again, the recording on it.
        case recordingBack
        /// The app made active again, every file where it was.
        case filesUnchanged
        /// The transcript exported.
        case exportWritten
        /// Its export moved away, and the app made active again.
        case exportGone
        /// After a correction, exported again where the last one was.
        case exportWrittenAgain
        /// A drag from one paragraph into the one after next, which selects
        /// text across paragraphs.
        case dragAcross
        /// That drag going on into the next paragraph.
        case dragFurther
        /// Its release, which gives the page the focus for the selection.
        case dragEnds
        /// A Shift-click further down, which extends the selection.
        case shiftClick
        /// Escape, which ends it.
        case selectionEnds
        /// The page no longer following playback, as after a manual scroll.
        case followingStops
        /// Return to Playback, which follows it again.
        case returnToPlayback
        /// The window narrowed with room left for both sidebars, which folds
        /// neither.
        case resize
        /// The window narrowed past the room the inspector needs beside the
        /// library, which folds it.
        case inspectorFolds
        /// The window narrowed past the room the library needs, which folds it.
        case libraryFolds
        /// The window as wide again as it opened, which shows both.
        case sidebarsUnfold
    }

    /// What each change redraws of the structure. A change that reaches a piece
    /// not listed fails, and so does one that no longer reaches a piece listed,
    /// which would leave that piece showing what was: a change of the text alone
    /// reaches none, a change of what the structure shows the pieces that show it.
    private let mayRedraw: [Change: Set<Redraws.Piece>] = [
        .key: [],
        .pointer: [],
        .wordHeard: [],
        .click: [],
        .firstCorrection: [.library, .page, .tools],
        .handover: [],
        .replaceAll: [],
        .write: [],
        .findKey: [],
        .handoverWhileFinding: [],
        .flag: [.page, .tools],
        .rename: [.library, .page],
        .dismissWarning: [.page, .inspector],
        .jobStarts: [],
        .jobProgress: [],
        .jobEnds: [],
        .recordingGone: [.page, .tools],
        .recordingBack: [.page, .tools],
        .filesUnchanged: [],
        .exportWritten: [.page, .tools, .inspector],
        .exportGone: [.page, .tools, .inspector],
        .exportWrittenAgain: [.page, .tools, .inspector],
        .dragAcross: [],
        .dragFurther: [],
        .dragEnds: [],
        .shiftClick: [],
        .selectionEnds: [],
        .followingStops: [],
        .returnToPlayback: [],
        .resize: [],
        .inspectorFolds: [.page],
        .libraryFolds: [.window],
        .sidebarsUnfold: [.window, .page],
    ]

    /// Each change redraws exactly the pieces listed for it. Before any is
    /// counted, each piece redrawn alone redraws none of the pieces it holds.
    @MainActor
    @Test func eachChangeOnThePageRedrawsOnlyTheStructureListedForIt() async throws {
        // A copy of the clip, which the disk changes below take away and bring back.
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recording = folder.appending(path: "cours.wav")
        try FileManager.default.copyItem(at: HostedPage.clipFR, to: recording)
        try await withHostedPage(lecture(of: recording)) { page in
            try await openCounting(page)
            try await settle(page)
            var redrew = try await corrections(on: page)
            redrew.merge(try await shownFacts(on: page)) { $1 }
            redrew.merge(try await disks(on: page, holding: recording)) { $1 }
            redrew.merge(try await exports(on: page, beside: recording)) { $1 }
            redrew.merge(try await editing(on: page)) { $1 }
            redrew.merge(try await listening(on: page)) { $1 }
            redrew.merge(try await selecting(on: page)) { $1 }
            redrew.merge(try await returning(on: page)) { $1 }
            redrew.merge(try await finding(on: page)) { $1 }
            redrew.merge(try await resizing(on: page)) { $1 }
            for change in Change.allCases {
                #expect(redrew[change] == mayRedraw[change], "\(change)")
            }
        }
    }

    /// Where Transcribe the Repeats Again shows, it waits for other work: work
    /// starting or ending reaches the page, which hands the warnings to the text,
    /// and the inspector, which lists them.
    @MainActor
    @Test func workStartingOrEndingReachesTheFixOfTheRepeatsWhereItShows() async throws {
        try await withHostedPage(repeatedLecture()) { page in
            let model = page.model
            try await openCounting(page)
            try await settle(page)
            let checks = try #require(model.entry(page.id)).findings
            try #require(checks.repetitionWarning != nil && !checks.repeats.isEmpty)
            let starts = try await redrawn(in: model) { model.stage = .transcribing(0.1) }
            let ends = try await redrawn(in: model) { model.stage = .waiting }
            #expect(starts == [.page, .inspector])
            #expect(ends == [.page, .inspector])
        }
    }

    /// Opening the player runs `EntryPage` without running `EntryText` below it,
    /// because the text reads neither `model.player.isOpen` nor a state built
    /// in an initializer each update runs.
    @MainActor
    @Test func openingThePlayerRunsThePageWithoutRunningItsText() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recording = folder.appending(path: "cours.wav")
        try FileManager.default.copyItem(at: HostedPage.clipFR, to: recording)
        try await withHostedPage(lecture(of: recording)) { page in
            let model = page.model
            defer { model.player.stop() }
            try await openCounting(page)
            try await settle(page)
            // One standalone pass of the page ensures any initial async layout on its
            // text has settled before the player changes.
            Redraws.redraw(.page, in: model)
            await turns(2)
            let pageBefore = Redraws.counts(in: model)[.page, default: 0]
            let textBefore = Redraws.textCount(in: model)
            model.replay(page.id, from: 0.3, leadIn: 0)
            for _ in 0..<100 where !model.player.isOpen || model.player.isPreparing {
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(model.player.isOpen)
            await turns(2)
            #expect(Redraws.counts(in: model)[.page, default: 0] > pageBefore)
            #expect(Redraws.textCount(in: model) == textBefore)
        }
    }

    /// Opens the page, each piece running as it does: a count lost in a change of
    /// the code fails here rather than counting nothing. The inspector's body runs
    /// whether its column shows or is folded, so its count is what says it is
    /// counted, not the column.
    @MainActor
    private func openCounting(_ page: HostedPage) async throws {
        let closed = Redraws.counts(in: page.model)
        try await page.open()
        let opened = Redraws.counts(in: page.model)
        for piece in Redraws.Piece.allCases {
            #expect(opened[piece, default: 0] > closed[piece, default: 0], "\(piece) never ran")
        }
    }

    /// Waits until SwiftUI skips a piece given what it was given before, which
    /// every change below relies on. Observed, not documented: soon after a view
    /// appears, and for longer on a busy Mac, SwiftUI can take values equal to the
    /// last for new ones and run the body; those runs stop with AttributeGraph's
    /// private `AG_ASYNC_LAYOUTS=0`. So each piece is redrawn alone until none of
    /// those it holds is redrawn with it.
    @MainActor
    private func settle(_ page: HostedPage) async throws {
        var unsettled = try await unsettledPieces(of: page)
        for _ in 0..<100 where !unsettled.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            unsettled = try await unsettledPieces(of: page)
        }
        try #require(
            unsettled.isEmpty,
            """
            Redrawn alone, a piece redrew others: \(unsettled). Either SwiftUI has not \
            settled, or a piece is given something new at each run, such as a closure.
            """)
    }

    /// The pieces that redrew others when redrawn alone, with what they redrew.
    @MainActor
    private func unsettledPieces(of page: HostedPage) async throws
        -> [Redraws.Piece: Set<Redraws.Piece>]
    {
        var unsettled: [Redraws.Piece: Set<Redraws.Piece>] = [:]
        for piece in Redraws.Piece.allCases {
            let redrew = try await redrawn(in: page.model) { Redraws.redraw(piece, in: page.model) }
            if redrew != [piece] { unsettled[piece] = redrew }
        }
        return unsettled
    }

    /// The first correction, a later one, its write, then Replace All.
    @MainActor
    private func corrections(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let (model, id) = (page.model, page.id)
        var redrew: [Change: Set<Redraws.Piece>] = [:]
        let first = try #require(model.entry(id)?.paragraphs[0].text)
        redrew[.firstCorrection] = try await redrawn(
            in: model, drawn: { page.shown.contains(first + " ?") }
        ) {
            model.edit(id, paragraphAt: 0, text: first + " ?")
        }
        model.savePending()
        await model.finishWrites()
        await turns(2)

        let third = try #require(model.entry(id)?.paragraphs[2].text)
        let corrected = String(third.dropLast()) + "?"
        redrew[.handover] = try await redrawn(
            in: model, drawn: { page.shown.contains(corrected) }
        ) {
            model.edit(id, paragraphAt: 2, text: corrected)
        }

        // The handover's own write waits for a pause, which a slow machine can let
        // pass inside the step above: written now, wherever it fell, so that no
        // step below meets it, and the write timed is one that surely happens.
        model.savePending()
        await model.finishWrites()
        await turns(2)

        let record = try #require(model.entry(id))
        redrew[.write] = try await redrawn(in: model) {
            model.store(record)
            await model.finishWrites()
        }

        let paragraphs = try #require(model.entry(id)?.paragraphs)
        let matches = TranscriptSearch.matches(in: paragraphs, query: "concept").filter {
            $0.paragraph == 3
        }
        try #require(!matches.isEmpty)
        func showsReplaced() -> Bool {
            model.entry(id).map { page.shown.contains($0.paragraphs[3].text) } ?? false
        }
        redrew[.replaceAll] = try await redrawn(in: model, drawn: showsReplaced) {
            model.replace(id, matches: matches, with: "notion")
            await model.finishWrites()
        }
        return redrew
    }

    /// Changes of what the page's structure shows: a flag, a new name, a warning
    /// dismissed, and work on another recording starting, going on and ending.
    @MainActor
    private func shownFacts(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let (model, id) = (page.model, page.id)
        var redrew: [Change: Set<Redraws.Piece>] = [:]
        redrew[.flag] = try await redrawn(in: model) { model.toggleReview(id, paragraphAt: 1) }
        redrew[.rename] = try await redrawn(in: model) { model.rename(id, to: "Cours renommé") }
        redrew[.dismissWarning] = try await redrawn(in: model) {
            model.setDismissed([.resumed], true, on: id)
        }
        await model.finishWrites()
        // The stage a job sets, with no recording to transcribe behind it.
        redrew[.jobStarts] = try await redrawn(in: model) { model.stage = .transcribing(0.1) }
        redrew[.jobProgress] = try await redrawn(in: model) { model.stage = .transcribing(0.2) }
        redrew[.jobEnds] = try await redrawn(in: model) { model.stage = .waiting }
        return redrew
    }

    /// The recording's disk unmounted and mounted again, then the app made active
    /// with nothing moved, each as the system tells the app.
    @MainActor
    private func disks(on page: HostedPage, holding recording: URL) async throws
        -> [Change: Set<Redraws.Piece>]
    {
        let model = page.model
        var redrew: [Change: Set<Redraws.Piece>] = [:]
        let kept = recording.deletingLastPathComponent().appending(path: "kept.wav")
        try FileManager.default.copyItem(at: recording, to: kept)
        try FileManager.default.removeItem(at: recording)
        redrew[.recordingGone] = try await redrawn(in: model) { model.fileChanges.note() }
        try FileManager.default.copyItem(at: kept, to: recording)
        redrew[.recordingBack] = try await redrawn(in: model) { model.fileChanges.note() }
        redrew[.filesUnchanged] = try await redrawn(in: model) { model.fileChanges.note() }
        return redrew
    }

    /// An export written, moved away while the app was in the background, then
    /// written again where it was after a correction, which leaves the record's
    /// exports as they were.
    @MainActor
    private func exports(on page: HostedPage, beside recording: URL) async throws
        -> [Change: Set<Redraws.Piece>]
    {
        let (model, id) = (page.model, page.id)
        var redrew: [Change: Set<Redraws.Piece>] = [:]
        let export = recording.deletingLastPathComponent().appending(path: "cours.txt")
        redrew[.exportWritten] = try await redrawn(in: model) { model.export(id, to: export) }
        try FileManager.default.removeItem(at: export)
        redrew[.exportGone] = try await redrawn(in: model) { model.fileChanges.note() }

        let second = try #require(model.entry(id)?.paragraphs[1].text)
        model.edit(id, paragraphAt: 1, text: second + " !")
        for _ in 0..<20 where !page.shown.contains(second + " !") { await turns(1) }
        model.savePending()
        await model.finishWrites()
        await turns(2)
        redrew[.exportWrittenAgain] = try await redrawn(in: model) { model.export(id, to: export) }
        await model.finishWrites()
        return redrew
    }

    /// A click into another paragraph than the one being edited, then a key there.
    @MainActor
    private func editing(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let model = page.model
        let edited = try page.textView(of: 1)
        page.window.makeFirstResponder(edited)
        edited.setSelectedRange(NSRange(location: 5, length: 0))
        await turns(2)
        var redrew: [Change: Set<Redraws.Piece>] = [:]

        // Only the edge of each row reads which paragraph the reader works in:
        // the page's text and its list stay as they are.
        let clicked = try page.textView(of: 4)
        let cursor = try #require(Redraws.cursor(of: model))
        let (edges, texts) = (Redraws.draws(of: cursor), Redraws.textCount(in: model))
        redrew[.click] = try await redrawn(
            in: model, drawn: { Redraws.draws(of: cursor) > edges }
        ) {
            page.window.makeFirstResponder(clicked)
            clicked.setSelectedRange(NSRange(location: 5, length: 0))
        }
        #expect(cursor.paragraph == 4)
        #expect(Redraws.textCount(in: model) == texts)

        let editor = try #require(clicked.delegate as? ParagraphEditor.Coordinator)
        let untyped = clicked.string
        redrew[.key] = try await redrawn(in: model, drawn: { clicked.string != untyped }) {
            clicked.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
            // Out of the buffer every window shares, its pause put off: no other
            // test's handover, nor the pause, hands this key over while it is
            // counted.
            editor.commitAfterPause?.cancel()
            TypingBuffer.release(editor)
        }
        editor.commit()
        model.savePending()
        await model.finishWrites()
        await turns(2)
        return redrew
    }

    /// A word heard, the recording open and paused, then the pointer onto another
    /// paragraph.
    @MainActor
    private func listening(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let (model, player) = (page.model, page.model.player)
        model.replay(page.id, from: 0.3, leadIn: 0)
        for _ in 0..<100 where !player.isOpen || player.isPreparing {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(player.isOpen)
        if player.isPlaying { player.toggle() }
        await turns(2)
        var redrew: [Change: Set<Redraws.Piece>] = [:]

        let heard = try page.textView(of: 0)
        let word = heardWord(in: heard)
        redrew[.wordHeard] = try await redrawn(in: model, drawn: { heardWord(in: heard) != word }) {
            player.seek(to: 0.6)
        }

        let pointer = try #require(Redraws.pointer(of: model))
        pointer.point(at: 2)
        await turns(2)
        let greys = Redraws.draws(of: pointer)
        redrew[.pointer] = try await redrawn(
            in: model, drawn: { Redraws.draws(of: pointer) > greys }
        ) {
            pointer.point(at: 3)
        }
        return redrew
    }

    /// Following stopped, as a manual scroll stops it, then Return to Playback,
    /// the recording open: the player bar and the Playback menu show it, no
    /// view of the window's structure.
    @MainActor
    private func returning(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let model = page.model
        // The choice the selection put back follows again once the page has drawn it.
        await turns(2)
        let navigation = try #require(Redraws.navigation(of: model))
        let cursor = try #require(Redraws.cursor(of: model))
        let entry = try #require(model.entry(page.id))
        let scroll = PageNavigation(
            state: navigation, cursor: cursor,
            following: model.reading.following.effective(hasTimedWords: true),
            player: model.player)
        let steps = ParagraphSteps(
            model: model,
            facts: ParagraphSteps.Facts(entry: entry, hasRecording: true, hasTimedWords: true),
            state: navigation, cursor: cursor)
        try #require(model.player.isOpen && !navigation.isFollowSuspended)
        var redrew: [Change: Set<Redraws.Piece>] = [:]
        redrew[.followingStops] = try await redrawn(in: model) { scroll.suspendFollowing() }
        #expect(navigation.isFollowSuspended)
        redrew[.returnToPlayback] = try await redrawn(in: model) { steps.returnToPlayback() }
        #expect(!navigation.isFollowSuspended)
        return redrew
    }

    /// A selection across paragraphs made by a drag, extended by a Shift-click
    /// and ended by Escape. Each text view draws its own part, and the page's
    /// responder holds the focus for it. The recording is open and the cursor
    /// follows it, so that the press leaves following on and the selection
    /// stops it, which the player shows.
    @MainActor
    private func selecting(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let model = page.model
        let chosen = model.reading.following
        model.reading.following = .cursor
        defer { model.reading.following = chosen }
        await turns(2)
        try await settle(page)
        let views = try (0...4).map { try page.textView(of: $0) }
        let selection = try #require(views[0].pageSelection)
        let navigation = try #require(Redraws.navigation(of: model))
        // The press, which gives its paragraph the focus.
        page.window.makeFirstResponder(views[0])
        views[0].setSelectedRange(NSRange(location: 5, length: 0))
        await turns(2)
        try #require(model.player.isOpen && !navigation.isFollowSuspended)
        var redrew: [Change: Set<Redraws.Piece>] = [:]

        // As AppKit's tracking of the drag does at each move.
        let origin = NSRange(location: 5, length: 0)
        redrew[.dragAcross] = try await redrawn(
            in: model, drawn: { selectedPart(in: views[1]) == whole(views[1]) }
        ) {
            views[0].selectAcross(from: origin, to: point(in: views[2]))
        }
        #expect(navigation.isFollowSuspended)
        redrew[.dragFurther] = try await redrawn(
            in: model, drawn: { selectedPart(in: views[2]) == whole(views[2]) }
        ) {
            views[0].selectAcross(from: origin, to: point(in: views[3]))
        }
        #expect(navigation.isFollowSuspended)
        redrew[.dragEnds] = try await redrawn(
            in: model, drawn: { page.window.firstResponder is SelectionResponder }
        ) {
            selection.hold()
        }
        #expect(navigation.isFollowSuspended)

        redrew[.shiftClick] = try await redrawn(
            in: model, drawn: { selectedPart(in: views[3]) == whole(views[3]) }
        ) {
            press(at: point(in: views[4]), modifiers: .shift, in: page.window)
        }
        #expect(navigation.isFollowSuspended)

        redrew[.selectionEnds] = try await redrawn(
            in: model, drawn: { selection.isEmpty && selectedPart(in: views[1]) == nil }
        ) {
            type("\u{1b}", code: 53, in: page.window)
        }
        #expect(navigation.isFollowSuspended)
        return redrew
    }

    /// The window narrowed until each sidebar folds, the inspector first, then
    /// widened again, as tiling it to half a screen and back does. Only the
    /// columns' own modifiers, which nothing counts, read the window's width, so
    /// a resize that folds nothing runs no piece. A fold changes what one column
    /// shows, which the piece declaring that column reads: the split view's
    /// library in `ContentView`, the page's inspector in `EntryPage`. Nothing
    /// else runs: the inspector's content is given what it had.
    @MainActor
    private func resizing(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let layout = page.model.layout
        let library = CGFloat(layout.libraryWidth) + ContentView.libraryInset
        let both = library + ContentView.pageMinimumWidth + CGFloat(layout.inspectorWidth)
        let opened = page.window.frame.width
        try #require(opened > both + 10 && page.shows(library: true, inspector: true))
        try await settle(page)
        var redrew: [Change: Set<Redraws.Piece>] = [:]

        redrew[.resize] = try await redrawn(
            in: page.model, drawn: { abs(layout.windowWidth - Double(both + 10)) < 1 }
        ) {
            page.setWidth(both + 10)
        }
        #expect(page.shows(library: true, inspector: true))
        redrew[.inspectorFolds] = try await redrawn(
            in: page.model, drawn: { page.shows(library: true, inspector: false) }
        ) {
            page.setWidth(both - 10)
        }
        redrew[.libraryFolds] = try await redrawn(
            in: page.model, drawn: { page.shows(library: false, inspector: false) }
        ) {
            page.setWidth(library + ContentView.pageMinimumWidth - 10)
        }
        redrew[.sidebarsUnfold] = try await redrawn(
            in: page.model, drawn: { page.shows(library: true, inspector: true) }
        ) {
            page.setWidth(opened)
        }
        return redrew
    }

    /// Find opened on a word, as its button and its field do, then a key typed in
    /// it, and a correction handed over that moves the results it shows.
    @MainActor
    private func finding(on page: HostedPage) async throws -> [Change: Set<Redraws.Piece>] {
        let (model, id) = (page.model, page.id)
        let find = try #require(Redraws.find(of: model))
        let text = try #require(model.entry(id)?.paragraphs[0].text)
        func firstResult() -> Int? {
            page.textViews.first { $0.string == text }.flatMap(results(in:))?.first?.length
        }
        find.isShown = true
        find.query = "conce"
        for _ in 0..<20 where firstResult() != 5 { await turns(1) }
        try #require(firstResult() == 5, "Find shows no result")
        try await settle(page)
        var redrew: [Change: Set<Redraws.Piece>] = [:]

        redrew[.findKey] = try await redrawn(in: model, drawn: { firstResult() == 7 }) {
            find.query = "concept"
        }

        let corrected = "Bien." + text
        redrew[.handoverWhileFinding] = try await redrawn(
            in: model, drawn: { page.shown.contains(corrected) }
        ) {
            model.edit(id, paragraphAt: 0, text: corrected)
        }
        model.savePending()
        await model.finishWrites()
        return redrew
    }

    /// The stretches a paragraph's text view marks as results of Find, with a
    /// background in its text.
    @MainActor
    private func results(in view: WordTextView) -> [NSRange]? {
        guard let storage = view.textStorage else { return nil }
        var marked: [NSRange] = []
        storage.enumerateAttribute(
            .backgroundColor, in: NSRange(location: 0, length: storage.length)
        ) { value, range, _ in
            if value != nil { marked.append(range) }
        }
        return marked
    }

    /// The word a paragraph's text view shows as heard: the stretch its editor
    /// marks with a background of the layout manager's own.
    @MainActor
    private func heardWord(in view: WordTextView) -> NSRange? {
        background(in: view) { _ in true }
    }

    /// The whole of a paragraph's text.
    @MainActor
    private func whole(_ view: WordTextView) -> NSRange {
        NSRange(location: 0, length: (view.string as NSString).length)
    }

    /// A point inside a paragraph's first line, in its window.
    @MainActor
    private func point(in view: WordTextView) -> NSPoint {
        view.convert(NSPoint(x: 20, y: 8), to: nil)
    }

    /// The part of a selection across paragraphs that a paragraph's text view
    /// draws, in either selection colour.
    @MainActor
    private func selectedPart(in view: WordTextView) -> NSRange? {
        let colours = [
            NSColor.selectedTextBackgroundColor, NSColor.unemphasizedSelectedTextBackgroundColor,
        ]
        return background(in: view) { colours.contains($0) }
    }

    /// The first stretch of a paragraph's text view that the layout manager
    /// draws with a background `accepts`, whole: the layout manager keeps the
    /// runs an earlier background left, so an effective range can end inside a
    /// longer stretch (seen as a selection grows).
    @MainActor
    private func background(in view: WordTextView, where accepts: (NSColor) -> Bool) -> NSRange? {
        guard let manager = view.layoutManager else { return nil }
        let whole = NSRange(location: 0, length: (view.string as NSString).length)
        var index = 0
        while index < whole.length {
            var stretch = NSRange()
            let value = manager.temporaryAttribute(
                .backgroundColor, atCharacterIndex: index, longestEffectiveRange: &stretch,
                in: whole)
            if let colour = value as? NSColor, accepts(colour) { return stretch }
            index = max(NSMaxRange(stretch), index + 1)
        }
        return nil
    }

    /// The pieces whose body ran for `change`: from the change until the page
    /// has drawn it, polled over a bound of run loop turns, then two turns more
    /// for what the drawing set off.
    @MainActor
    private func redrawn(
        in model: AppModel, drawn: () -> Bool = { true }, by change: () async throws -> Void
    ) async throws -> Set<Redraws.Piece> {
        let before = Redraws.counts(in: model)
        try await change()
        for _ in 0..<20 where !drawn() { await turns(1) }
        try #require(drawn(), "the page did not draw the change")
        await turns(2)
        let after = Redraws.counts(in: model)
        return Set(Redraws.Piece.allCases.filter { after[$0, default: 0] > before[$0, default: 0] })
    }

    /// A short lecture in which the engine said one phrase twelve times in a row.
    @MainActor
    private func repeatedLecture() -> Entry {
        let segments = (0..<24).map { index in
            Segment(
                start: Double(index) * 2, end: Double(index) * 2 + 1.5,
                text: (6..<18).contains(index)
                    ? " Le concept de psychopathologie." : " Une phrase \(index) du cours.")
        }
        var entry = Entry(
            recording: HostedPage.clipFR, modelFile: ModelCatalog.recommended.id, glossary: nil,
            skipsSilence: false, subtitles: false)
        entry.publish(segments, partial: false)
        entry.state = .finished
        return entry
    }

    /// A lecture of 300 paragraphs, of words short enough for the first ones to
    /// be inside the clip the player opens, resumed once, which the warnings say.
    @MainActor
    private func lecture(of recording: URL) -> Entry {
        let vocabulary = [
            "Le", "concept", "de", "psychopathologie", "désigne", "l'étude", "des", "troubles",
            "mentaux,", "de", "leurs", "causes", "et", "de", "leurs", "mécanismes.",
        ]
        var segments: [Segment] = []
        var time = 0.0
        for index in 0..<600 {
            var words: [Segment.Word] = []
            for offset in 0..<18 {
                let spoken = vocabulary[(index + offset) % vocabulary.count]
                words.append(.init(text: spoken, start: time, end: time + 0.05, confidence: 0.9))
                time += 0.06
            }
            let text = words.map { " " + $0.text }.joined()
            segments.append(Segment(start: words[0].start, end: time, text: text, words: words))
            // A silence after every second segment, so that two make a paragraph.
            if index % 2 == 1 { time += 2 }
        }
        var entry = Entry(
            recording: recording, modelFile: ModelCatalog.recommended.id, glossary: nil,
            skipsSilence: false, subtitles: false)
        entry.publish(segments, partial: false)
        entry.state = .finished
        entry.resumedAt = [1.0]
        return entry
    }

#endif
