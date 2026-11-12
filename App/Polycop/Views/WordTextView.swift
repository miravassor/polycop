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
    }

    /// Option-click without the mouse: plays from the word at the text cursor.
    /// Play From Cursor sends it along the responder chain, so it reaches the
    /// paragraph being edited.
    @objc func playFromCursor(_ sender: Any?) {
        if playFromCharacter?(selectedRange().location) != true { NSSound.beep() }
    }

    /// A click puts the cursor where the reader wants it: it stays there until
    /// they type, rather than follow playback.
    static var holdsCursor = false

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let playFromCharacter {
            let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            if playFromCharacter(index) { return }
        }
        Self.holdsCursor = true
        // No drag from this view is under way once it is clicked again.
        isDraggingSelection = false
        if event.modifierFlags.contains(.shift), extendSelection(to: event.locationInWindow) {
            return
        }
        isTracking = true
        dragOrigin = nil
        dragLocation = nil
        super.mouseDown(with: event)
        isTracking = false
        pressEnded()
        // A drag that ended in another paragraph leaves the page holding the
        // selection, whichever paragraphs scrolling hides.
        pageSelection?.hold()
    }

    /// Called once AppKit's tracking of a press here ends; internal so that
    /// tests call it. A drag that scrolls this paragraph far out of sight
    /// hides it, which takes the focus from it, and the tracking goes on
    /// selecting in it (tried on macOS 26). Hidden at the release, the
    /// paragraph keeps nothing selected, which it would show when it comes
    /// back; back in sight, it takes the focus again with what the reader
    /// selected.
    func pressEnded() {
        guard let window, window.firstResponder !== self, !isDraggingSelection else { return }
        if isHiddenOrHasHiddenAncestor {
            dropSelection()
        } else {
            window.makeFirstResponder(self)
        }
    }

    /// The paragraph this view shows, for a selection that runs into it: nil
    /// in the column of the original text, which none reaches.
    var paragraph: Int?

    /// The page's selection across paragraphs, which a drag begun here extends.
    weak var pageSelection: PageSelection?

    /// Within AppKit's tracking of a press in this view.
    private var isTracking = false

    /// The range AppKit selected at the press: its place, or the word or
    /// paragraph a double or triple click took, which a drag keeps whole.
    private var dragOrigin: NSRange?

    /// Where the pointer was at the last move, for the steps of autoscrolling,
    /// whose events carry no place.
    private var dragLocation: NSPoint?

    /// Called by AppKit's tracking of a drag at each move, inside this view or
    /// out of it, and at each step of autoscrolling, which is where a drag
    /// leaving this paragraph is followed: its own loop takes the events
    /// before anything else sees them.
    override func setSelectedRanges(
        _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard isTracking, stillSelecting, !isDraggingSelection else { return }
        guard let dragOrigin else {
            dragOrigin = ranges.first?.rangeValue
            return
        }
        if let event = NSApp.currentEvent, event.type == .leftMouseDragged {
            dragLocation = event.locationInWindow
        }
        if let dragLocation { selectAcross(from: dragOrigin, to: dragLocation) }
    }

    /// Extends a selection begun here at `origin` to the place in the
    /// transcript nearest `point`, in the window's coordinates: from `origin`
    /// to the end of this paragraph, or its start going up, the whole of the
    /// paragraphs between, and the last one up to the point. AppKit selects
    /// this paragraph's own part the same way. Back in this paragraph, the
    /// selection is this view's own again.
    func selectAcross(from origin: NSRange, to point: NSPoint) {
        guard let pageSelection, let paragraph, let head = place(nearest: point) else { return }
        guard head.paragraph != paragraph else { return pageSelection.select(nil) }
        let anchor = TranscriptSelection.Position(
            paragraph: paragraph,
            offset: head.paragraph > paragraph ? origin.location : NSMaxRange(origin))
        pageSelection.select(TranscriptSelection(anchor: anchor, head: head))
    }

    /// Shift-click in another paragraph than the one being edited selects
    /// from there, or from where the page's selection began, to the click.
    private func extendSelection(to point: NSPoint) -> Bool {
        guard let pageSelection, let paragraph, let window else { return false }
        let head = TranscriptSelection.Position(
            paragraph: paragraph, offset: characterIndexForInsertion(at: convert(point, from: nil)))
        let anchor: TranscriptSelection.Position
        if let range = pageSelection.range {
            anchor = range.anchor
        } else if let editing = window.firstResponder as? WordTextView, editing !== self,
            editing.pageSelection === pageSelection, let from = editing.paragraph
        {
            let selected = editing.selectedRange()
            anchor = TranscriptSelection.Position(
                paragraph: from,
                offset: paragraph > from ? selected.location : NSMaxRange(selected))
        } else {
            return false
        }
        guard anchor.paragraph != paragraph else {
            // Back in the paragraph it began in: the selection is its own.
            window.makeFirstResponder(self)
            let from = min(anchor.offset, head.offset)
            setSelectedRange(NSRange(location: from, length: abs(anchor.offset - head.offset)))
            return true
        }
        pageSelection.select(TranscriptSelection(anchor: anchor, head: head))
        pageSelection.hold()
        return true
    }

    /// The place in the transcript nearest `point`, in the window's
    /// coordinates, among the paragraphs on the page. A point past the edge of
    /// the page counts at that edge, where autoscrolling brings the next
    /// paragraphs. A point above or below the paragraphs there is the start or
    /// end of the nearest one: a drag past the transcript's last paragraph
    /// reaches its end, and one across the gap between two rows the edge of one.
    private func place(nearest point: NSPoint) -> TranscriptSelection.Position? {
        guard let page = enclosingScrollView?.documentView ?? window?.contentView else {
            return nil
        }
        var point = point
        if let clip = enclosingScrollView?.contentView {
            let visible = clip.convert(clip.bounds, to: nil)
            point.y = min(max(point.y, visible.minY + 1), visible.maxY - 1)
        }
        func distance(_ view: WordTextView) -> CGFloat {
            let frame = view.convert(view.bounds, to: nil)
            return max(frame.minY - point.y, point.y - frame.maxY, 0)
        }
        guard let nearest = paragraphs(in: page).min(by: { distance($0) < distance($1) }),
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

    /// The paragraphs of this page on screen: rows scrolled away are hidden.
    private func paragraphs(in view: NSView) -> [WordTextView] {
        if let text = view as? WordTextView {
            let isParagraph = text.paragraph != nil && text.pageSelection === pageSelection
            return isParagraph && !text.isHiddenOrHasHiddenAncestor ? [text] : []
        }
        return view.subviews.flatMap(paragraphs(in:))
    }

    /// Whether the paragraph being edited was hidden with the cursor in it, as
    /// rows far from playback are after a jump. The reader is still editing.
    static var lostCursor = false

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
        if isHiddenOrHasHiddenAncestor { Self.lostCursor = true }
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
        Self.lostCursor = false
        return super.becomeFirstResponder()
    }

    /// Takes the cursor to the end of `word`, the one being heard, while the
    /// reader is editing the transcript with nothing selected, into this
    /// paragraph if the word is here.
    func follow(_ word: NSRange) {
        guard word.length > 0, !Self.holdsCursor, let window,
            NSMaxRange(word) <= (string as NSString).length
        else { return }
        if let editing = window.firstResponder as? WordTextView {
            guard editing.selectedRange().length == 0 else { return }
            if editing !== self { window.makeFirstResponder(self) }
        } else {
            guard Self.lostCursor, window.firstResponder === window else { return }
            window.makeFirstResponder(self)
        }
        setSelectedRange(NSRange(location: NSMaxRange(word), length: 0))
    }

    /// Escape leaves the text, so that Space plays and pauses again.
    override func cancelOperation(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }
}
