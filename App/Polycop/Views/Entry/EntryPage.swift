// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The transcript page's structure: title, toolbar tools, inspector, focused
/// values, confirmation dialogs, and page interaction state. Given only facts
/// a correction typed in the text leaves equal, so `EntryText` below redraws
/// the text without rebuilding the toolbar or the inspector.
struct EntryPage: View {
    let model: AppModel
    let facts: Facts
    let segments: PageSegments

    /// What the page's structure shows of the transcript, which a correction
    /// typed in the text leaves as it is.
    struct Facts: Equatable {
        var id: Entry.ID
        var name: String
        var tools: EntryTools.Facts
        var inspector: EntryInspector.Facts
        var steps: ParagraphSteps.Facts
    }

    @State private var pointer = ParagraphPointer()
    @State private var cursor = ParagraphCursor()
    @State private var navigation = PageNavigationState()
    @State private var find = TranscriptFind()
    @FocusState private var isSearchFocused: Bool
    @State private var confirmingRemoval = false
    @State private var confirmingRevert = false

    private var reading: ReadingSettings { model.reading }

    /// Twice the reading width when the original shows beside the text.
    private var readingWidth: CGFloat {
        EntryView.readingWidth(textSize: reading.textSize) * (reading.isComparing ? 2 : 1)
    }

    private var following: Following {
        reading.following.effective(hasTimedWords: facts.steps.hasTimedWords)
    }

    private var page: PageNavigation {
        PageNavigation(
            state: navigation, cursor: cursor, following: following, player: model.player)
    }

    private var steps: ParagraphSteps {
        ParagraphSteps(model: model, facts: facts.steps, state: navigation, cursor: cursor)
    }

    private var text: PageText { PageText(find: find, isSearchFocused: $isSearchFocused) }

    var body: some View {
        // For RedrawTests, in the test host only, with the pointer they move.
        let _ = Redraws.count(.page, in: model)
        let _ = Redraws.keep(pointer, of: model)
        let _ = Redraws.keep(cursor, of: model)
        let _ = Redraws.keep(navigation, of: model)
        let _ = Redraws.keep(find, of: model)
        EntryText(
            model: model, checks: facts.inspector.checks, steps: facts.steps,
            segments: segments, pointer: pointer, cursor: cursor, navigation: navigation,
            find: find, isSearchFocused: $isSearchFocused
        )
        // A reading column: a wide window adds margins, not longer lines.
        .frame(maxWidth: readingWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.page)
        .padding(.top, Spacing.block)
        .libraryWarnings(model, showsUpdateBanner: false)
        .navigationTitle(facts.name)
        .toolbar { pageTools }
        .modifier(InspectorToggle(layout: model.layout))
        .inspector(isPresented: .constant(model.layout.isInspectorShown)) { inspector }
        // The Playback menu's steps and File menu transcript commands, which
        // work with the inspector and sidebar hidden.
        .focusedSceneValue(\.paragraphSteps, steps)
        .focusedSceneValue(\.comparesOriginal, Bindable(reading).isComparing)
        .focusedSceneValue(\.selectedTranscripts, [facts.id])
        // Find and the text size in the menu bar, while there is text.
        .focusedSceneValue(\.pageText, facts.tools.hasText ? text : nil)
        .onChange(of: model.player.isOpen) { _, isOpen in
            if !isOpen { navigation.isFollowSuspended = false }
        }
        // A choice made while the page stood still is a request to follow.
        .onChange(of: reading.following) { navigation.isFollowSuspended = false }
        .confirmationDialog(
            "Throw away every correction of this transcript?", isPresented: $confirmingRevert
        ) {
            Button("Revert to Original", role: .destructive) { model.revert(facts.id) }
        } message: {
            Text(
                "The text goes back to what the engine wrote. Files already exported stay as they are, and a correction can be stepped back one at a time instead."
            )
        }
        .confirmationDialog(
            "Remove this transcript from the library?", isPresented: $confirmingRemoval
        ) {
            Button("Remove Transcript", role: .destructive) { model.removeEntry(facts.id) }
        } message: {
            Text(
                "It moves to Recently Deleted, with its corrections, for 30 days. Audio files and exports are kept."
            )
        }
    }

    /// Above the text they act on, the inspector's button alone at the
    /// trailing edge.
    @ToolbarContentBuilder private var pageTools: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            EntryTools(
                model: model, id: facts.id, facts: facts.tools, page: page, text: text,
                confirmingRevert: $confirmingRevert, confirmingRemoval: $confirmingRemoval)
        }
    }

    /// The recording, the warnings and the export, beside the text in the
    /// system's inspector, which the reader hides or shows.
    private var inspector: some View {
        EntryInspector(model: model, facts: facts.inspector)
            .modifier(InspectorColumn(layout: model.layout))
    }
}

extension EntryPage.Facts {
    init(
        entry: Entry, hasRecording: Bool, hasTimedWords: Bool,
        inspector: EntryInspector.Facts, model: AppModel
    ) {
        self.init(
            id: entry.id,
            name: entry.name,
            tools: EntryTools.Facts(
                entry: entry, hasRecording: hasRecording, hasTimedWords: hasTimedWords,
                hasExport: inspector.export.lastExport != nil, model: model),
            inspector: inspector,
            steps: ParagraphSteps.Facts(
                entry: entry, hasRecording: hasRecording, hasTimedWords: hasTimedWords))
    }
}

/// The transcript's content below the page's structure: progress, notices,
/// Find, the editable text, and the floating player. Reads the record itself
/// so edits redraw here without running `EntryPage`.
private struct EntryText: View {
    let model: AppModel
    let checks: TextChecks.Facts
    let steps: ParagraphSteps.Facts
    let segments: PageSegments
    let pointer: ParagraphPointer
    let cursor: ParagraphCursor
    let navigation: PageNavigationState
    let find: TranscriptFind
    var isSearchFocused: FocusState<Bool>.Binding
    /// Text selected across paragraphs. No view of the page's structure reads
    /// its `isEmpty`, and it is kept as default `@State` rather than built in
    /// `init` (`https://developer.apple.com/documentation/swiftui/state`) so each
    /// run of `EntryPage` skips `EntryText`: making, moving or ending one runs
    /// only the views that draw it, plus `EntryText`, the player bar and the
    /// Playback menu when stopping following lights Return to Playback.
    @State private var selection = PageSelection()
    @State private var handOvers = HandOvers()

    private var reading: ReadingSettings { model.reading }
    private var following: Following {
        reading.following.effective(hasTimedWords: steps.hasTimedWords)
    }

    private var page: PageNavigation {
        PageNavigation(
            state: navigation, cursor: cursor, following: following, player: model.player)
    }

    private var paragraphSteps: ParagraphSteps {
        ParagraphSteps(model: model, facts: steps, state: navigation, cursor: cursor)
    }

    var body: some View {
        // For RedrawTests, in the test host only.
        let _ = Redraws.countText(in: model)
        if let entry = model.entry(steps.id) {
            let isRunning = model.busyEntry == entry.id
            VStack(alignment: .leading, spacing: Spacing.block) {
                Group {
                    EntryProgress(model: model, entry: entry, isRunning: isRunning)
                    EntryNotices(checks: checks, hasRecording: steps.hasRecording, model: model)
                    UpdateNoticeCapsule()
                    unsaved(for: entry, isRunning: isRunning)
                }
                .frame(maxWidth: .infinity)
                if !entry.paragraphs.isEmpty { findBar(for: entry, isRunning: isRunning) }
                transcript(for: entry, isRunning: isRunning)
            }
            .onAppear {
                let (model, id) = (model, steps.id)
                selection.transcript = { model.entry(id)?.paragraphs ?? [] }
                cursor.undo = TranscriptUndo(model: model, id: id)
            }
            .onChange(of: entry.paragraphs) {
                // Nothing to find: no search to run again at each edit.
                if !find.query.isEmpty {
                    find.refresh(in: entry.paragraphs, startingOver: false)
                }
                if let paragraph = cursor.paragraph, !entry.paragraphs.indices.contains(paragraph) {
                    cursor.activate(nil)
                }
            }
            // Called rather than observed, as `PageNavigationState.jump`.
            .onChange(of: steps, initial: true) { model.showStep[steps.id] = showChange }
            .onDisappear { model.showStep[steps.id] = nil }
            // Here, where Find is drawn, rather than on the page: a key in the
            // field then runs this view and not the toolbar or the inspector.
            .onChange(of: find.query) { refreshSearch() }
            .onChange(of: find.isShown) { _, isShown in
                if isShown { isSearchFocused.wrappedValue = true } else { find.close() }
            }
        }
    }

    @ViewBuilder private func transcript(for entry: Entry, isRunning: Bool) -> some View {
        if entry.paragraphs.isEmpty {
            EntryEmptyState(model: model, entry: entry, isRunning: isRunning)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            playerBar(for: entry).padding(.bottom, PlayerBar.foot)
        } else {
            TranscriptView(
                paragraphs: entry.paragraphs, handOvers: handOvers.counts,
                resumed: entry.resumedParagraphs,
                player: model.player, isEditable: !isRunning,
                play: { model.replay(entry.id, from: $0) },
                edit: {
                    handOvers.counts[$0, default: 0] += 1
                    model.edit(entry.id, paragraphAt: $0, text: $1)
                },
                typing: { model.player.pauseForTyping() },
                original: entry.original, isComparing: reading.isComparing,
                isFollowing: following != .off && !navigation.isFollowSuspended,
                suspendFollowing: page.suspendFollowing,
                suspendForEditing: page.suspendForEditing,
                navigation: navigation, showAtTop: Bindable(navigation).showAtTop,
                start: entry.readingParagraph,
                scrolled: { model.readingParagraph = $0 }, pointer: pointer, cursor: cursor,
                size: reading.textSize, review: entry.reviewParagraphs,
                toggleReview: { model.toggleReview(entry.id, paragraphAt: $0) },
                matches: find.matches, currentMatch: find.current,
                // Relies on `LoadedEntryView`, above, having updated `segments`
                // for this record earlier in the same update.
                words: segments.words,
                showsUncertainWords: reading.showsUncertainWords,
                following: following,
                selection: selection
            )
            // As in Music, the player floats at the foot of the text, which
            // scrolls under it; Find stays at the top, away from it.
            .floatingBar { playerBar(for: entry).padding(.bottom, PlayerBar.foot) }
        }
    }

    private func playerBar(for entry: Entry) -> some View {
        PlayerBar(
            player: model.player,
            marks: entry.paragraphs.map(\.seconds),
            pointer: pointer,
            isFollowSuspended: navigation.isFollowSuspended,
            length: entry.duration ?? 0,
            resume: entry.playbackPosition ?? 0,
            play: { model.replay(entry.id, from: $0, leadIn: 0) },
            jump: { navigation.jump($0, false) },
            // Steps read the paragraph starts, which the player compares, so
            // one kept from an earlier draw steps through the same paragraphs.
            step: { paragraphSteps.step(by: $0) },
            returnToPlayback: { paragraphSteps.returnToPlayback() }
        )
        .equatable()
    }

    /// Saving is the rule and goes unsaid; a library that could not be
    /// written says so.
    @ViewBuilder private func unsaved(for entry: Entry, isRunning: Bool) -> some View {
        if !isRunning && !entry.paragraphs.isEmpty && model.hasUnsavedHistory
            && model.storageFailure == nil
        {
            Notice("Library has unsaved changes", .warning)
                .statusCapsule()
        }
    }

    @ViewBuilder private func findBar(for entry: Entry, isRunning: Bool) -> some View {
        if find.isShown {
            EntryFindBar(
                model: model, entry: entry, isRunning: isRunning, find: find,
                isFocused: isSearchFocused, navigate: { navigateMatch(forward: $0) })
        }
    }

    /// Whether the reader works in the text: in a paragraph, with text selected
    /// across paragraphs, or in a row since scrolled away.
    private var isReaderInText: Bool {
        let focus = selection.responder?.window?.firstResponder
        if let paragraph = focus as? WordTextView { return paragraph.isEditable }
        return focus is SelectionResponder && (selection.range != nil || cursor.isLost)
    }

    /// Shows what an undo or a redo changed, with the cursor if the reader is in
    /// the text, and scrolls only if none of it is in sight, so that a step is
    /// never mistaken for one that did nothing
    /// (https://developer.apple.com/design/human-interface-guidelines/undo-and-redo).
    private func showChange(at changes: [TranscriptSelection.Position]) {
        let takesFocus = isReaderInText
        (selection.responder?.window?.firstResponder as? WordTextView)?.discardComposition()
        let inSight = changes.first { selection.view(of: $0.paragraph) != nil }
        guard let position = inSight ?? changes.first,
            let paragraphs = model.entry(steps.id)?.paragraphs,
            paragraphs.indices.contains(position.paragraph)
        else { return }
        if inSight == nil {
            page.show(position.paragraph, atOnce: true)
        } else {
            if takesFocus { page.suspendForEditing() }
            cursor.activate(position.paragraph)
        }
        // Playback, which may move the cursor, leaves it to get there.
        cursor.isHeld = true
        cursor.destination = .init(
            position: position, text: paragraphs[position.paragraph].text,
            takesFocus: takesFocus)
        // Now rather than at the next draw, which another step may come before
        // with the shortcut held: of two scrolls asked, the first would win.
        if inSight == nil { selection.responder?.window?.layoutIfNeeded() }
        selection.view(of: position.paragraph)?.takeCursorToChange()
    }

    private func refreshSearch() {
        guard let paragraphs = model.entry(steps.id)?.paragraphs else { return }
        find.refresh(in: paragraphs, startingOver: true)
        if let current = find.current { page.show(current.paragraph) }
    }

    private func navigateMatch(forward: Bool) {
        guard !find.matches.isEmpty else { return }
        // A step of Find leaves what was selected for its match, as in an
        // editor: a selection across paragraphs would be drawn over it.
        selection.end()
        find.step(forward: forward)
        if let current = find.current { page.show(current.paragraph) }
    }
}

/// How many times each paragraph's typing was handed over. A plain class rather
/// than state: the correction that follows is what draws the page, and a draw
/// before it would put the text without it back in the text view.
private final class HandOvers {
    var counts: [Int: Int] = [:]
}

#Preview {
    // An empty library and glossaries of its own, never the user's.
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let model = AppModel(
        history: folder.appending(path: "History"),
        glossaries: folder.appending(path: "Glossaries"),
        defaults: MemoryDefaults())
    var entry = Entry(
        recording: folder.appending(path: "Lecture.wav"),
        modelFile: ModelCatalog.recommended.id, glossary: nil,
        skipsSilence: false, subtitles: false)
    entry.publish([Segment(start: 0, end: 4, text: "Bonjour à tous.")], partial: false)
    entry.state = .finished
    model.entries = [entry]
    return EntryView(model: model, id: entry.id)
}
