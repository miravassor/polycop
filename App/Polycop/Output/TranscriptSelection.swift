// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Text selected across paragraphs, by its place in the transcript rather than
/// in text views: a paragraph scrolled far away has none, and keeps its part.
nonisolated struct TranscriptSelection: Equatable, Sendable {
    /// A place between two characters: a paragraph, and an offset in its text
    /// counted as `NSRange` counts, in UTF-16 units.
    struct Position: Comparable, Sendable {
        var paragraph: Int
        var offset: Int

        static func < (lhs: Position, rhs: Position) -> Bool {
            (lhs.paragraph, lhs.offset) < (rhs.paragraph, rhs.offset)
        }
    }

    /// Where the selection began, which Shift-click keeps.
    var anchor: Position
    /// Where it ends, at the pointer.
    var head: Position

    var start: Position { min(anchor, head) }
    var end: Position { max(anchor, head) }

    private var paragraphs: ClosedRange<Int> { start.paragraph...end.paragraph }

    /// The part of the paragraph at `index`, whose text is `length` long, or
    /// nil when the selection does not reach it.
    func part(ofParagraph index: Int, length: Int) -> NSRange? {
        guard paragraphs.contains(index) else { return nil }
        let from = index == start.paragraph ? min(start.offset, length) : 0
        let to = index == end.paragraph ? min(end.offset, length) : length
        return NSRange(location: from, length: max(0, to - from))
    }

    /// The selected text, its paragraphs apart as the plain text export puts
    /// them, without the blank line the export closes the last one with: a
    /// copy ends where the selection does.
    func text(in transcript: [Transcript.Paragraph]) -> String {
        guard transcript.indices.contains(start.paragraph) else { return "" }
        let selected = start.paragraph...min(end.paragraph, transcript.count - 1)
        let parts = selected.map { index in
            var paragraph = transcript[index]
            let text = paragraph.text as NSString
            if let part = part(ofParagraph: index, length: text.length) {
                paragraph.text = text.substring(with: part)
            }
            return paragraph
        }
        return String(Transcript.text(parts, layout: .plain, title: "").dropLast(2))
    }

    /// Whether the selection still stands once the paragraphs change from
    /// `old` to `new`: those it covers are still there, unchanged. Paragraphs
    /// an engine adds after them leave it; a correction, Replace All or a
    /// repair that rebuilds them ends it.
    func stands(from old: [Transcript.Paragraph], to new: [Transcript.Paragraph]) -> Bool {
        guard old.indices.contains(end.paragraph), new.indices.contains(end.paragraph) else {
            return false
        }
        return old[paragraphs] == new[paragraphs]
    }
}
