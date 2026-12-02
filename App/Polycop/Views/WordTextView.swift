// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// A text view that plays the recording from a word clicked with Option held.
/// A plain click still places the cursor for editing.
final class WordTextView: NSTextView {
    /// Reached with Tab only. AppKit also walks the key view loop for a window
    /// first shown and when the view with the focus hides, as the library does:
    /// the cursor would land in the text, and the next Space would type there
    /// rather than play.
    override var canBecomeKeyView: Bool {
        let tab: UInt16 = 48  // kVK_Tab
        guard let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == tab else {
            return false
        }
        return super.canBecomeKeyView
    }

    /// Within a change of this view's size, which may set its size again.
    private var isResizing = false

    override func setFrameSize(_ size: NSSize) {
        let wasResizing = isResizing
        isResizing = true
        defer { isResizing = wasResizing }
        super.setFrameSize(size)
    }

    /// Asked of a text view by AppKit as its size changes, to keep the selection
    /// in view, which it does not document. That is for the paragraph being
    /// edited: another one cut by the foot of the page, resized as the window or
    /// the scroll bar change the text's width, pulled the page up to show a
    /// cursor nobody uses.
    override func scrollToVisible(_ rect: NSRect) -> Bool {
        guard !isResizing || window?.firstResponder === self else { return false }
        return super.scrollToVisible(rect)
    }

    /// Plays from the word at a character index; false when no word is there.
    var playFromCharacter: ((Int) -> Bool)?

    // A text view made in code follows the system's text input settings,
    // all on by default. A typed apostrophe would then differ from the
    // engine's, which Find, Replace All and course corrections look for, and
    // spelling correction would rewrite the names a lecture is full of.
    // Writing Tools, which rewrite a passage in one go, stay off until they
    // are designed with the words' times.
    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        turnOffSubstitutions()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        turnOffSubstitutions()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        turnOffSubstitutions()
    }

    private func turnOffSubstitutions() {
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        if #available(macOS 15, *) {
            writingToolsBehavior = .none
        }
    }

    /// Option-click without the mouse: plays from the word at the text cursor.
    /// Play From Cursor sends it along the responder chain, so it reaches the
    /// paragraph being edited.
    @objc func playFromCursor(_ sender: Any?) {
        if playFromCharacter?(selectedRange().location) != true { NSSound.beep() }
    }

    /// The cursor of this view's page, which keeps whether a click holds the
    /// cursor where the reader put it and whether its row was hidden with it.
    weak var cursor: ParagraphCursor?

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let playFromCharacter {
            let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            if playFromCharacter(index) { return }
        }
        // The cursor stays where the reader put it rather than follow playback.
        cursor?.isHeld = true
        // No drag from this view is under way once it is clicked again.
        isDraggingSelection = false
        isTracking = true
        dragOrigin = nil
        trackedScrollView = enclosingScrollView
        super.mouseDown(with: event)
        trackedScrollView = nil
        isTracking = false
        pressEnded()
    }

    /// The scroll view this view was in at the press, for as long as AppKit
    /// tracks the press here. A lazy list takes a row scrolled far out of
    /// sight out of the window while the tracking goes on in it (see
    /// ARCHITECTURE.md), and the row's ancestors then lead to no scroll view.
    private weak var trackedScrollView: NSScrollView?

    /// AppKit's tracking of a drag here asks this view to autoscroll at each
    /// of its periodic events, also while the pointer rests (tried on macOS 26
    /// and 27), and the clip view scrolls when the pointer is outside it,
    /// proportionally to the distance, as the page on
    /// `NSClipView.autoscroll(with:)` says. Asked through this view's
    /// ancestors, as `NSView` does, the request stops reaching it once the row
    /// leaves the window; it goes to the scroll view of the press instead.
    override func autoscroll(with event: NSEvent) -> Bool {
        guard let document = trackedScrollView?.documentView else {
            return super.autoscroll(with: event)
        }
        return document.autoscroll(with: event)
    }

    /// Called once AppKit's tracking of a press here ends; internal so that
    /// tests call it. A drag that ended in another paragraph leaves the page
    /// holding the selection. A drag that scrolls this paragraph out of sight
    /// hides it, which takes the focus from it, then takes it out of the
    /// window, and the tracking goes on selecting in it (tried on macOS 26).
    /// Hidden or gone at the release, the paragraph keeps nothing selected,
    /// which it would show when it comes back; back in sight, it takes the
    /// focus again with what the reader selected.
    func pressEnded() {
        if let pageSelection, pageSelection.range != nil {
            // The reader holds a selection, not a cursor to bring back.
            cursor?.isLost = false
            pageSelection.hold()
            if window?.firstResponder !== self { dropSelection() }
            return
        }
        guard window?.firstResponder !== self, !isDraggingSelection else { return }
        if let window, !isHiddenOrHasHiddenAncestor {
            window.makeFirstResponder(self)
        } else {
            dropSelection()
        }
    }

    /// Gives this paragraph the focus with `range` selected, as a click
    /// there does: the cursor stays where the reader put it.
    func takeFocus(selecting range: NSRange) {
        window?.makeFirstResponder(self)
        setSelectedRange(range)
        cursor?.isHeld = true
    }

    /// The paragraph this view shows, for a selection that runs into it: nil
    /// in the column of the original text, which none reaches. Set by the
    /// page's selection as it registers this view.
    var paragraph: Int?

    /// The page's selection across paragraphs, which a drag begun here extends.
    weak var pageSelection: PageSelection?

    /// Within AppKit's tracking of a press in this view.
    private var isTracking = false

    /// The range AppKit selected at the press: its place, or the word or
    /// paragraph a double or triple click took, which a drag keeps whole.
    private var dragOrigin: NSRange?

    /// Where the pointer is, on the screen. Tests give one of their own:
    /// posted events do not land exactly where they are placed.
    var pointerOnScreen: () -> NSPoint = { NSEvent.mouseLocation }

    /// Where a drag that leaves this paragraph is followed. AppKit's own
    /// tracking of the press takes its events before the window, a monitor or
    /// the page sees them, and its documentation says only that this is
    /// called "in response to user action", `stillSelecting` true while the
    /// reader is still dragging. Tried on macOS 26 alone, the earlier systems
    /// the app runs on being out of reach: called first for the press, then
    /// at each move inside or outside this view, and at each step of
    /// autoscrolling. The press's call came with `stillSelecting` true or
    /// false for a double click, so the drag's origin is the first call's
    /// range whatever it says. A system that did not call it outside the view
    /// would leave the drag in its paragraph, as it was before selections
    /// across paragraphs, since nothing else starts one. The pointer is read
    /// on the screen, which holds whatever the current event.
    override func setSelectedRanges(
        _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard isTracking, !isDraggingSelection else { return }
        guard let dragOrigin else {
            dragOrigin = ranges.first?.rangeValue
            return
        }
        // The window of the press, which this view may have left.
        guard stillSelecting, let window = trackedScrollView?.window else { return }
        selectAcross(from: dragOrigin, to: window.convertPoint(fromScreen: pointerOnScreen()))
    }

    /// Extends a selection begun here at `origin` to the place in the
    /// transcript nearest `point`, in the window's coordinates: from `origin`
    /// to the end of this paragraph, or its start going up, the whole of the
    /// paragraphs between, and the last one up to the point. AppKit selects
    /// this paragraph's own part the same way (tried on macOS 26). Back in
    /// this paragraph, the selection is this view's own again. Internal so
    /// that tests give exact points.
    func selectAcross(from origin: NSRange, to point: NSPoint) {
        guard let pageSelection, let paragraph, let head = place(nearest: point) else { return }
        guard head.paragraph != paragraph else { return pageSelection.select(nil) }
        let anchor = TranscriptSelection.Position(
            paragraph: paragraph,
            offset: head.paragraph > paragraph ? origin.location : NSMaxRange(origin))
        pageSelection.select(TranscriptSelection(anchor: anchor, head: head))
    }

    /// The place in the transcript nearest `point`, in the window's
    /// coordinates, among the paragraphs on screen. A point past the edge of
    /// the text the reader sees counts at that edge, where autoscrolling
    /// brings the next paragraphs: over the player floating at the foot of
    /// the page, which the scroll view's content insets cover (tried on macOS
    /// 26, not on 14 and 15), the selection reaches the last line in sight. A
    /// point above or below the paragraphs there is the start or end of the
    /// nearest one: a drag past the transcript's last paragraph reaches its
    /// end, and one across the gap between two rows the edge of one.
    private func place(nearest point: NSPoint) -> TranscriptSelection.Position? {
        guard let pageSelection else { return nil }
        var point = point
        if let clip = (trackedScrollView ?? enclosingScrollView)?.contentView {
            // Window coordinates grow upward, so the bottom inset raises the foot.
            let insets = clip.contentInsets
            let visible = clip.convert(clip.bounds, to: nil)
            point.y = min(
                max(point.y, visible.minY + insets.bottom + 1), visible.maxY - insets.top - 1)
        }
        func distance(_ view: WordTextView) -> CGFloat {
            let frame = view.convert(view.bounds, to: nil)
            return max(frame.minY - point.y, point.y - frame.maxY, 0)
        }
        let shown = pageSelection.shownParagraphs
        guard let nearest = shown.min(by: { distance($0) < distance($1) }),
            let index = nearest.paragraph
        else { return nil }
        // Window coordinates grow upward.
        let frame = nearest.convert(nearest.bounds, to: nil)
        let offset =
            point.y > frame.maxY
            ? 0
            : point.y < frame.minY
                ? (nearest.string as NSString).length
                : nearest.characterIndexForInsertion(at: nearest.convert(point, from: nil))
        return TranscriptSelection.Position(paragraph: index, offset: offset)
    }

    /// The word being heard, which the editor gives.
    var heardWord: NSRange?

    /// What `showHighlights` last drew.
    private var shownHighlights: Highlights?

    private struct Highlights: Equatable {
        let word: NSRange?
        let selected: NSRange?
        let isEmphasized: Bool
    }

    /// Draws the word heard and this paragraph's part of a selection across
    /// paragraphs when either changes, or with `redrawing` after the text was
    /// replaced, which takes them away. Both are temporary attributes of the
    /// layout: the word moves several times a second, and the part at each
    /// move of a drag, and restyling the text each time would compare it with
    /// the original again. They are one attribute, so they are drawn together.
    func showHighlights(redrawing: Bool = false) {
        let selected = pageSelection?.part(of: self)
        let highlights = Highlights(
            word: heardWord, selected: selected,
            isEmphasized: selected != nil && pageSelection?.isEmphasized == true)
        guard redrawing || highlights != shownHighlights, let manager = layoutManager else {
            return
        }
        shownHighlights = highlights
        let whole = NSRange(location: 0, length: (string as NSString).length)
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
        if let word = highlights.word, NSMaxRange(word) <= whole.length {
            manager.addTemporaryAttribute(
                .backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.18),
                forCharacterRange: word)
        }
        // Over the word, in the colours a text view draws its own selection
        // with, which match it in shape and colour: the page reads as one text
        // with one selection.
        if let part = highlights.selected, part.length > 0, NSMaxRange(part) <= whole.length {
            manager.addTemporaryAttribute(
                .backgroundColor,
                value: highlights.isEmphasized
                    ? NSColor.selectedTextBackgroundColor
                    : NSColor.unemphasizedSelectedTextBackgroundColor,
                forCharacterRange: part)
        }
    }

    /// The page reads as one text, with one selection, in the paragraph being
    /// edited. A text view keeps its own when it loses the focus, so the one
    /// left drops it here, and so does a row hidden with the cursor in it.
    /// It drops it before AppKit takes the focus away, which hides the cursor:
    /// a change of selection after that shows the cursor again, since the
    /// window still names this view as the one with the focus, which AppKit
    /// does not document, and nothing hides it afterwards. Nothing here
    /// refuses to end editing: a delegate that did would keep the focus with
    /// the selection gone.
    override func resignFirstResponder() -> Bool {
        if !isDraggingSelection { dropSelection() }
        guard super.resignFirstResponder() else { return false }
        if isHiddenOrHasHiddenAncestor { cursor?.isLost = true }
        return true
    }

    /// True while this view drops its selection, which is not the reader
    /// moving the cursor here.
    private(set) var isDroppingSelection = false

    private func dropSelection() {
        // Text being composed, such as an accent waiting for its letter, is
        // AppKit's to end.
        guard selectedRange().length > 0, !hasMarkedText() else { return }
        isDroppingSelection = true
        defer { isDroppingSelection = false }
        setSelectedRange(NSRange(location: selectedRange().location, length: 0))
    }

    /// True during a drag of this paragraph's selection. As the drag ends,
    /// AppKit takes text moved to another paragraph, or to the Trash, out of this
    /// one, and only what is still selected here, which it does not document:
    /// the selection stays until then.
    private var isDraggingSelection = false

    override func dragSelection(with event: NSEvent, offset: NSSize, slideBack: Bool) -> Bool {
        isDraggingSelection = true
        let began = super.dragSelection(with: event, offset: offset, slideBack: slideBack)
        if !began { isDraggingSelection = false }
        return began
    }

    override func draggingSession(
        _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        super.draggingSession(session, endedAt: screenPoint, operation: operation)
        isDraggingSelection = false
        if window?.firstResponder !== self { dropSelection() }
    }

    /// Text dropped here is selected here, so the focus comes with it: a text
    /// view takes a drop without it, and the paragraph the reader was in would
    /// keep a selection of its own.
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        window?.makeFirstResponder(self)
        return super.performDragOperation(sender)
    }

    override func becomeFirstResponder() -> Bool {
        cursor?.isLost = false
        return super.becomeFirstResponder()
    }

    /// Select All selects this paragraph, as any text view does; pressed again
    /// once all of it is selected, the whole transcript, as a selection across
    /// paragraphs: one shortcut reaches both, a step further each time. In an
    /// empty paragraph the cursor is already all of it, and there is nothing
    /// of its own to select, so the first press takes the transcript.
    override func selectAll(_ sender: Any?) {
        let whole = NSRange(location: 0, length: (string as NSString).length)
        if selectedRange() == whole, pageSelection?.selectAll() == true { return }
        super.selectAll(sender)
    }

    /// Takes the cursor to the end of `word`, the one being heard, while the
    /// reader is editing the transcript with nothing selected, into this
    /// paragraph if the word is here, which becomes the one the reader works
    /// in: Replay Passage then replays what was just heard. Playback moving
    /// the cursor is not the reader at work, so following goes on.
    func follow(_ word: NSRange) {
        guard word.length > 0, cursor?.isHeld != true, let window,
            NSMaxRange(word) <= (string as NSString).length
        else { return }
        if let editing = window.firstResponder as? WordTextView {
            guard editing.selectedRange().length == 0 else { return }
            if editing !== self { window.makeFirstResponder(self) }
        } else {
            guard cursor?.isLost == true, window.firstResponder === window else { return }
            window.makeFirstResponder(self)
        }
        setSelectedRange(NSRange(location: NSMaxRange(word), length: 0))
        if let paragraph { cursor?.activate(paragraph) }
    }

    /// Escape leaves the text, so that Space plays and pauses again.
    override func cancelOperation(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }
}
