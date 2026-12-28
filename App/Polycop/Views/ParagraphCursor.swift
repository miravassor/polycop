// SPDX-License-Identifier: GPL-3.0-or-later

import Observation

/// The paragraph the reader works in, which Replay Passage, the steps and the
/// flags act from and whose row shows an edge, and what the text cursor asks
/// of playback. The paragraph is not always the cursor's: Find, a flag or a
/// step takes the page to one and leaves the cursor where it was. A page owns
/// one and hands it down; only the edge of each row reads which paragraph it
/// is, so a click into another paragraph that leaves following as it was
/// redraws those edges and not the page's text or its list.
@Observable
final class ParagraphCursor {
    private(set) var paragraph: Int?

    /// Whether the reader works in a paragraph, which Replay Passage asks.
    /// Apart from `paragraph`, so that moving between paragraphs does not
    /// notify the Playback menu.
    private(set) var hasParagraph = false

    /// A click put the cursor where the reader wants it: it stays there until
    /// they type or playback reaches another paragraph, rather than follow
    /// playback. Read by the text views alone, which observe nothing.
    @ObservationIgnored var isHeld = false

    /// The paragraph being edited was hidden, or left the window, with the
    /// cursor in it, as rows far from playback are after a jump: the reader is
    /// still editing, and the paragraph heard may take the cursor.
    @ObservationIgnored var isLost = false

    /// Undo and redo of the open transcript, which Edit's commands reach from
    /// the views given the cursor. Given once by `EntryText`.
    @ObservationIgnored var undo: TranscriptUndo?

    /// Has the focus once the reader leaves a paragraph, in either column, or
    /// its row is hidden or gone, so that undo stays in reach. Set by
    /// `SelectionHolder`.
    @ObservationIgnored weak var responder: SelectionResponder?

    /// Where an undo changed the text, with the text its paragraph then has:
    /// the paragraph's text view shows it once it has that text in sight,
    /// which may be after the page has scrolled.
    struct Destination {
        let position: TranscriptSelection.Position
        let text: String
        /// Whether the cursor goes there too: only for a reader in the text,
        /// or the next Space would type rather than play.
        let takesFocus: Bool
    }

    /// Dropped once the reader works elsewhere.
    @ObservationIgnored var destination: Destination?

    /// Makes `paragraph` the one the reader works in, or none. Observers hear
    /// of a change only.
    func activate(_ paragraph: Int?) {
        destination = nil
        if self.paragraph != paragraph { self.paragraph = paragraph }
        if hasParagraph != (paragraph != nil) { hasParagraph = paragraph != nil }
    }
}
