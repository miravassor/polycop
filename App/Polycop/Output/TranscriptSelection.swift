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

    /// The selected text, its paragraphs apart as the plain text export sets
    /// them, without the blank line after the last one: a copy ends where the
    /// selection does. An empty part at either end, as when the selection
    /// stops at the very start of a paragraph, adds nothing.
    func text(in transcript: [Transcript.Paragraph]) -> String {
        guard transcript.indices.contains(start.paragraph) else { return "" }
        var parts = (start.paragraph...min(end.paragraph, transcript.count - 1)).compactMap {
            index -> String? in
            let text = transcript[index].text as NSString
            guard let part = part(ofParagraph: index, length: text.length) else { return nil }
            return text.substring(with: part)
        }
        while parts.first?.isEmpty == true { parts.removeFirst() }
        while parts.last?.isEmpty == true { parts.removeLast() }
        return parts.joined(separator: Transcript.paragraphEnd)
    }

    /// Whether the selection still stands once the paragraphs change from
    /// `old` to `new`: each it covers is still there, unchanged or only grown
    /// at its end, as an engine still writing grows the last one. A paragraph
    /// added after them leaves it; a correction, Replace All or a repair that
    /// rebuilds them ends it.
    func stands(from old: [Transcript.Paragraph], to new: [Transcript.Paragraph]) -> Bool {
        guard old.indices.contains(end.paragraph), new.indices.contains(end.paragraph) else {
            return false
        }
        return paragraphs.allSatisfy { index in
            old[index].start == new[index].start && new[index].text.hasPrefix(old[index].text)
        }
    }
}
