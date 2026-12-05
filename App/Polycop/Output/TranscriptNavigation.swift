// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Which paragraph plays at a time of the recording, and which one a step,
/// a replay or a return to playback reaches: the player bar, the Playback
/// menu and the media keys go by the same paragraph.
nonisolated enum TranscriptNavigation {
    /// The paragraph playing at `position`, with the half second of slack a jump takes.
    static func paragraph(playingAt position: TimeInterval, starts: [TimeInterval]) -> Int? {
        starts.lastIndex { $0 <= position + 0.5 }
    }

    /// The paragraph to bring back to: before the first one opens, as a late
    /// start can leave it, the first one, so that coming back always moves the page.
    static func paragraph(returningTo position: TimeInterval, starts: [TimeInterval]) -> Int? {
        paragraph(playingAt: position, starts: starts) ?? (starts.isEmpty ? nil : 0)
    }

    /// The paragraph a step back plays: the one playing, from its start, once
    /// it has played a few seconds, and the one before until then, as the
    /// previous button of a music player does. So one press hears a paragraph
    /// again and two go back one. Before the first paragraph there is none:
    /// its start lies ahead.
    static func paragraph(steppingBackAt position: TimeInterval, starts: [TimeInterval]) -> Int? {
        guard let current = paragraph(playingAt: position, starts: starts) else { return nil }
        return position - starts[current] > 3 ? current : max(0, current - 1)
    }

    /// The paragraph Replay Passage replays: while the recording plays, the one
    /// being heard, which the reader asks to hear again, wherever they clicked
    /// before; otherwise the one they work in, as after a click to correct it.
    /// `playing` is the position while the recording plays, nil otherwise.
    static func paragraph(replayingAt playing: TimeInterval?, active: Int?, starts: [TimeInterval])
        -> Int?
    {
        guard let playing else { return active }
        return paragraph(playingAt: playing, starts: starts) ?? active
    }

    /// The paragraph `offset` places away, kept inside the transcript. With no
    /// current paragraph, as before the first one, both directions start at
    /// the first one.
    static func paragraph(from current: Int?, offset: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return 0 }
        return min(max(0, current + offset), count - 1)
    }

    /// The paragraph a step of `offset` plays: counted from the one at
    /// `position`, the playhead of a recording open or being prepared, or
    /// without one from `active`, the one the reader works in. A step back
    /// from inside a paragraph first goes to its start. From a position, a
    /// step never goes the other way: none follows the last paragraph.
    static func paragraph(
        steppingBy offset: Int, at position: TimeInterval?, from active: Int?,
        starts: [TimeInterval]
    ) -> Int? {
        guard let position else {
            return paragraph(from: active, offset: offset, count: starts.count)
        }
        if offset < 0 { return paragraph(steppingBackAt: position, starts: starts) }
        let playing = paragraph(playingAt: position, starts: starts)
        let next = paragraph(from: playing, offset: offset, count: starts.count)
        return next == playing ? nil : next
    }
}
