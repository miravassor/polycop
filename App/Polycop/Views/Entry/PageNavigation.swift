// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Taking the page to a paragraph the reader asked for, from Find or a flag,
/// which stops it following playback until they come back. A dynamic property
/// so that SwiftUI compares its bindings, which in a plain value would count
/// as changed at each update and redraw the toolbar's Review menu holding it.
struct PageNavigation: DynamicProperty {
    @Binding var activeParagraph: Int?
    @Binding var jump: Int?
    @Binding var isFollowSuspended: Bool
    let following: Following
    let player: Player

    /// Stops following while the reader looks elsewhere, and offers the way
    /// back, to where the recording stands, paused or not. With none open
    /// there is nowhere to come back to, so one opened later is followed from
    /// the start.
    func suspendFollowing() {
        guard following != .off, player.isOpen, !isFollowSuspended else { return }
        isFollowSuspended = true
    }

    /// A click or typing in the text stops following, unless the cursor
    /// follows playback: editing is then what following is for.
    func suspendForEditing() {
        if following.stopsWhenEditing { suspendFollowing() }
    }

    /// Brings a paragraph into view and makes it the active one.
    func show(_ paragraph: Int) {
        suspendFollowing()
        activeParagraph = paragraph
        jump = paragraph
    }
}
