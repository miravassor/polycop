// SPDX-License-Identifier: GPL-3.0-or-later

import Observation
import SwiftUI

/// Whether a transcript page follows playback, and where it was asked to
/// scroll, kept on an observable object so scrolling away from playback
/// updates only the text and the Playback menu without redrawing the page's
/// toolbar or inspector.
@Observable
final class PageNavigationState {
    var isFollowSuspended = false
    /// Brings a paragraph into view, or with `true` to the top of the page at
    /// once, without the animation another step would interrupt. Set by the
    /// text, and called rather than observed: SwiftUI drops an `onChange` that
    /// comes several times in a frame, as undo's do with its shortcut held.
    @ObservationIgnored var jump: (Int, Bool) -> Void = { _, _ in }
    var showAtTop: Int?
}

/// Taking the page to a paragraph the reader asked for, from Find or a flag,
/// which stops it following playback until they come back. Holds the page's
/// navigation state reference rather than bindings, so SwiftUI compares it as
/// equal across updates of the page and its tools.
struct PageNavigation {
    let state: PageNavigationState
    let cursor: ParagraphCursor
    let following: Following
    let player: Player

    /// Stops following while the reader looks elsewhere, and offers the way
    /// back, to where the recording stands, paused or not. With none open
    /// there is nowhere to come back to, so one opened later is followed from
    /// the start.
    func suspendFollowing() {
        guard following != .off, player.isOpen, !state.isFollowSuspended else { return }
        state.isFollowSuspended = true
    }

    /// A click or typing in the text stops following, unless the cursor
    /// follows playback: editing is then what following is for.
    func suspendForEditing() {
        if following.stopsWhenEditing { suspendFollowing() }
    }

    /// Brings a paragraph into view and makes it the active one.
    func show(_ paragraph: Int, atOnce: Bool = false) {
        suspendFollowing()
        cursor.activate(paragraph)
        state.jump(paragraph, atOnce)
    }
}
