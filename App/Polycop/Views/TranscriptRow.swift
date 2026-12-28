// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// One paragraph of the transcript. Compared by what it shows, not by its
/// actions, so that typing redraws the paragraph being typed in rather than
/// every one on screen. The page is rebuilt for each transcript, so the
/// actions of a row that is not redrawn still belong to it; what they capture
/// that can change on the page, the Follow choice, is compared too.
struct TranscriptRow: View, Equatable {
    let index: Int
    let paragraph: Transcript.Paragraph
    /// How many times its typing was handed over. A correction taken back in
    /// the same turn leaves the paragraph as last drawn, while its text view
    /// shows the typing: the count alone tells the two apart.
    let handOvers: Int
    /// The paragraph as the engine wrote it.
    let written: String
    let player: Player
    let isEditable: Bool
    let isComparing: Bool
    let size: CGFloat
    let isPlaying: Bool
    /// The paragraph under the pointer, on this page.
    let pointer: ParagraphPointer
    /// The paragraph the reader works in, on this page.
    let cursor: ParagraphCursor
    let isFlagged: Bool
    let isResumed: Bool
    let matches: [NSRange]
    let currentMatch: NSRange?
    let words: [Segment.Word]
    let showsUncertainWords: Bool
    /// How the page follows playback, which `suspendForEditing` acts on.
    /// Compared with the rest, so that a row keeps no action made for an
    /// earlier choice; the cursor goes along with the word heard on `.cursor`.
    let following: Following
    let timeColumnWidth: CGFloat
    /// Text selected across paragraphs, whose part here the text draws.
    let pageSelection: PageSelection
    let play: (TimeInterval) -> Void
    let edit: (Int, String) -> Void
    let typing: () -> Void
    /// Called when the reader clicks or types in the text.
    let suspendForEditing: () -> Void
    let toggleReview: (Int) -> Void

    static func == (lhs: TranscriptRow, rhs: TranscriptRow) -> Bool {
        lhs.index == rhs.index && lhs.paragraph == rhs.paragraph && lhs.handOvers == rhs.handOvers
            && lhs.written == rhs.written
            && lhs.player === rhs.player && lhs.isEditable == rhs.isEditable
            && lhs.isComparing == rhs.isComparing && lhs.size == rhs.size
            && lhs.isPlaying == rhs.isPlaying && lhs.pointer === rhs.pointer
            && lhs.cursor === rhs.cursor && lhs.isFlagged == rhs.isFlagged
            && lhs.isResumed == rhs.isResumed && lhs.matches == rhs.matches
            && lhs.currentMatch == rhs.currentMatch && lhs.words == rhs.words
            && lhs.showsUncertainWords == rhs.showsUncertainWords
            && lhs.following == rhs.following
            && lhs.timeColumnWidth == rhs.timeColumnWidth
            && lhs.pageSelection === rhs.pageSelection
    }

    /// The flag and any other mark of a paragraph, under the digits of its
    /// time, past the place the time keeps for its symbol.
    private var marks: some View {
        HStack(spacing: 0) {
            Button {
                cursor.activate(index)
                toggleReview(index)
            } label: {
                Image(systemName: isFlagged ? "flag.fill" : "flag")
                    .frame(width: 24, height: 24, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(isFlagged ? Color.accentColor : Color.secondary)
            .disabled(!isEditable)
            // One label, with the flag as its state, as for any toggle.
            .accessibilityLabel("Flag paragraph \(index + 1) for review")
            .accessibilityAddTraits(isFlagged ? .isSelected : [])
            .help(isFlagged ? "Remove review flag" : "Review this passage later")
            if isResumed {
                Image(systemName: "arrow.clockwise")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Transcription resumed here")
                    .help("Words near this point can be missing or repeated.")
            }
        }
        .padding(.leading, ParagraphTime.digitsStart)
    }

    /// The paragraph's text, editable in place, apart from the body so that it stays short.
    private var text: some View {
        ParagraphText(
            player: player, isCurrent: isPlaying,
            words: WordLayout.place(words, in: paragraph.text),
            cursorFollows: following == .cursor,
            editor: ParagraphEditor(
                text: paragraph.text,
                original: written,
                size: size,
                isEditable: isEditable,
                edit: { edit(index, $0) },
                showsChanges: isComparing,
                matches: matches,
                currentMatch: currentMatch,
                activate: {
                    suspendForEditing()
                    cursor.activate(index)
                },
                timedStart: words.isEmpty ? nil : paragraph.seconds,
                showsUncertainWords: showsUncertainWords,
                playFrom: { time in
                    cursor.activate(index)
                    play(time)
                },
                typing: typing,
                paragraph: index,
                pageSelection: pageSelection,
                cursor: cursor
            )
        )
        .padding(.horizontal, isComparing ? 8 : 0)
        .padding(.vertical, isComparing ? 4 : 0)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityLabel("Paragraph \(index + 1)")
        .accessibilityHint("Corrections are stored automatically.")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                ParagraphTime(
                    player: player, paragraph: paragraph, isCurrent: isPlaying,
                    play: {
                        cursor.activate(index)
                        play(paragraph.seconds)
                    },
                    hover: { pointer.point(at: $0 ? index : nil) }
                )
                .frame(width: timeColumnWidth, alignment: .leading)
                marks
            }
            .frame(width: timeColumnWidth, alignment: .leading)
            if isComparing {
                ParagraphEditor(
                    text: written, original: paragraph.text,
                    size: size, isEditable: false, isRemoved: true, edit: { _ in },
                    cursor: cursor
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Original paragraph \(index + 1)")
            }
            text
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            if isPlaying {
                RoundedRectangle(cornerRadius: 1).fill(.tint).frame(width: 2)
            }
        }
        // Playing and pointed at each have a layer, so a row can show both.
        .background(PointedBackground(pointer: pointer, index: index))
        .background(
            isPlaying ? Color.accentColor.opacity(0.08) : .clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
        .overlay { CursorEdge(cursor: cursor, selection: pageSelection, index: index) }
    }
}

/// The edge of the paragraph the reader works in, on no row while text is
/// selected across paragraphs. It reads the cursor itself, so a click into
/// another paragraph redraws this and not the row.
private struct CursorEdge: View {
    let cursor: ParagraphCursor
    let selection: PageSelection
    let index: Int

    var body: some View {
        // For RedrawTests, in the test host only, which wait on it.
        let _ = Redraws.countDraw(of: cursor)
        let isActive = cursor.paragraph == index && selection.isEmpty
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(isActive ? Color.primary.opacity(0.12) : .clear)
            .allowsHitTesting(false)
    }
}

/// A paragraph's editor, which reads the player's position only while its
/// paragraph is playing, so the other rows are not redrawn four times a second.
private struct ParagraphText: View {
    let player: Player
    let isCurrent: Bool
    let words: [WordLayout.Placed]
    let cursorFollows: Bool
    let editor: ParagraphEditor

    var body: some View {
        var editor = editor
        editor.words = words
        editor.playingWord = isCurrent ? WordLayout.playing(words, at: player.position) : nil
        editor.movesCursor = isCurrent && player.isPlaying && cursorFollows
        return editor
    }
}

/// The time a paragraph opens on: a button that plays from there, bold while
/// that paragraph is the one being heard.
private struct ParagraphTime: View {
    let player: Player
    let paragraph: Transcript.Paragraph
    let isCurrent: Bool
    let play: () -> Void
    let hover: (Bool) -> Void

    private static let symbolWidth: CGFloat = 8
    private static let symbolGap: CGFloat = 4
    /// Where the digits start, past the place kept for the playing symbol, so
    /// that the times stay level whichever row plays.
    static let digitsStart = symbolWidth + symbolGap

    var body: some View {
        Button(action: play) {
            HStack(spacing: Self.symbolGap) {
                // Read only in the current row, so play and pause redraw that row alone.
                Image(systemName: isCurrent && player.isPlaying ? "play.fill" : "pause.fill")
                    .font(.caption2.weight(.semibold))
                    .imageScale(.small)
                    .frame(width: Self.symbolWidth)
                    .opacity(isCurrent ? 1 : 0)
                    .accessibilityHidden(true)
                Text(paragraph.time)
            }
        }
        .buttonStyle(.plain)
        .font(.callout.monospacedDigit())
        .fontWeight(isCurrent ? .bold : .regular)
        .foregroundStyle(.tint)
        .accessibilityLabel("Play from \(paragraph.time)")
        .accessibilityValue(isCurrent ? (player.isPlaying ? "Playing" : "Paused") : "")
        .help("Play from here")
        .onHover(perform: hover)
    }
}

/// The grey of the row the pointer is on, by its time or on the timeline. It
/// reads the pointer itself, so a move redraws this and not the row.
private struct PointedBackground: View {
    let pointer: ParagraphPointer
    let index: Int

    var body: some View {
        // For RedrawTests, in the test host only, which wait on it.
        let _ = Redraws.countDraw(of: pointer)
        RoundedRectangle(cornerRadius: 6)
            .fill(pointer.paragraph == index ? Color.primary.opacity(0.06) : .clear)
    }
}
