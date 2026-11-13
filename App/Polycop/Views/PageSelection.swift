// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Text selected across paragraphs on a transcript's page. The page owns it,
/// not the text views: a paragraph it covers may have none, scrolled far away,
/// so each row is given its part to show. Text selected within one paragraph
/// stays that paragraph's own.
@Observable
final class PageSelection {
    /// Not observed: it changes at each move of a drag, and each paragraph's
    /// text view draws its own part (`WordTextView.showHighlights`), so that
    /// a move redraws only the paragraphs whose part it changes, and no view
    /// of SwiftUI.
    @ObservationIgnored private(set) var range: TranscriptSelection?

    /// Whether nothing is selected across paragraphs, which the page reads:
    /// it changes only as a selection begins or ends.
    private(set) var isEmpty = true

    /// Whether the parts are drawn as in the window with the keyboard's
    /// focus, which the page tells from SwiftUI's `appearsActive`.
    @ObservationIgnored var isEmphasized = true {
        didSet {
            if isEmphasized != oldValue { showParts() }
        }
    }

    /// The open transcript's paragraphs, read from the model that holds them
    /// when a selection begins and when it is copied: the page's own copy is
    /// a SwiftUI update behind the model, and typing just handed over is not
    /// in it yet.
    @ObservationIgnored private let transcript: () -> [Transcript.Paragraph]

    /// The paragraphs the selection was made on, or that a change last left
    /// it standing on. They cannot be done without: the model keeps only the
    /// present text, and the page's previous paragraphs, which SwiftUI gives
    /// with a change, may be older than the selection, so a paragraph typed in
    /// just before it would read as changed under it.
    @ObservationIgnored private var standing: [Transcript.Paragraph] = []

    /// Holds the focus for the selection once the drag ends: the paragraph it
    /// began in loses the focus when scrolling hides it.
    @ObservationIgnored weak var responder: SelectionResponder?

    /// The text views of the paragraphs that have one, kept by the editors, so
    /// that a drag finds the paragraph under the pointer among few views. Each
    /// view knows its own paragraph.
    @ObservationIgnored private let views = NSHashTable<WordTextView>.weakObjects()

    init(transcript: @escaping () -> [Transcript.Paragraph]) {
        self.transcript = transcript
    }

    /// Sets the selection, which a drag does at each move. A selection begins
    /// on the transcript as the model has it once typing is handed over: the
    /// text views it is computed in are ahead of the model until then.
    func select(_ range: TranscriptSelection?) {
        guard self.range != range else { return }
        if self.range == nil, range != nil {
            TypingBuffer.flush()
            standing = transcript()
        } else if range == nil {
            standing = []
        }
        self.range = range
        if isEmpty != (range == nil) { isEmpty = range == nil }
        showParts()
    }

    /// The part of `view`'s paragraph that the selection covers.
    func part(of view: WordTextView) -> NSRange? {
        guard let range, let index = view.paragraph else { return nil }
        return range.part(ofParagraph: index, length: (view.string as NSString).length)
    }

    /// Each text view redraws its part if it changed: as many as the page
    /// keeps, whatever the length of the transcript or of the selection.
    private func showParts() {
        for view in views.allObjects { view.showHighlights() }
    }

    /// Told when the transcript changes, and only then, rather than at each
    /// draw: the selection ends if a paragraph it covers changed, and
    /// otherwise stands on the new paragraphs, which a Shift-click may then
    /// reach. The page tells it from the update that shows the change.
    func paragraphsChanged() {
        guard let range else { return }
        let paragraphs = transcript()
        if range.stands(from: standing, to: paragraphs) {
            standing = paragraphs
        } else {
            end()
        }
    }

    /// The selected text, as Copy and VoiceOver read it.
    var text: String? {
        range?.text(in: transcript())
    }

    /// Gives the focus to the page while text is selected across paragraphs.
    /// The paragraph that had it drops its own selection, as any paragraph
    /// left does, and draws its part as the others do.
    func hold() {
        guard range != nil, let responder, let window = responder.window else { return }
        window.makeFirstResponder(responder)
    }

    /// Ends the selection, and the focus held for it.
    func end() {
        if let responder, let window = responder.window, window.firstResponder === responder {
            window.makeFirstResponder(nil)
        } else {
            select(nil)
        }
    }

    /// Takes `view` as the text view of the paragraph at `index`, for as long
    /// as it shows that paragraph.
    func register(_ view: WordTextView, as index: Int) {
        view.paragraph = index
        view.pageSelection = self
        views.add(view)
    }

    func unregister(_ view: WordTextView) {
        views.remove(view)
    }

    /// The text view of the paragraph at `index`, if it is on screen.
    func view(of index: Int) -> WordTextView? {
        shownParagraphs.first { $0.paragraph == index }
    }

    /// The paragraphs' text views on screen; rows scrolled away are hidden.
    var shownParagraphs: [WordTextView] {
        views.allObjects.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
    }
}

/// Places the page's responder for a selection across paragraphs.
struct SelectionHolder: NSViewRepresentable {
    let selection: PageSelection

    func makeNSView(context: Context) -> SelectionResponder {
        SelectionResponder()
    }

    func updateNSView(_ view: SelectionResponder, context: Context) {
        view.selection = selection
        selection.responder = view
    }

    static func dismantleNSView(_ view: SelectionResponder, coordinator: ()) {
        view.stopWatching()
    }
}

/// The focus while text is selected across paragraphs: Copy copies it, Escape
/// or an arrow key ends it, and so does the focus going anywhere else, a click
/// in the text or Tab among them. Typing, Delete, Cut and Paste find nothing
/// here to act on, so they change nothing: joining paragraphs would change
/// their times.
final class SelectionResponder: NSView, NSUserInterfaceValidations {
    var selection: PageSelection?
    private var monitor: Any?

    override var acceptsFirstResponder: Bool { selection?.range != nil }

    /// Never reached with Tab: nothing here is selected with the keyboard.
    override var canBecomeKeyView: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resignFirstResponder() -> Bool {
        selection?.select(nil)
        return super.resignFirstResponder()
    }

    // MARK: Presses

    /// A local monitor sees a press before the window gives the focus to the
    /// view under it, which a Shift-click needs: the paragraph being edited
    /// still has its selection, and the page its own.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopWatching()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            guard let self, takes(event) else { return event }
            return nil
        }
    }

    func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Whether a press in this window is one the page takes: Shift-click
    /// extending a selection, which it then makes, or a secondary click on the
    /// selected text, which offers to copy it. A press on the page anywhere
    /// but its text, such as the gap between two rows or a time, ends the
    /// page's selection, as in an editor; one in the text ends it as the focus
    /// goes there. The monitor sees a press before the window refuses it, so a
    /// press while a sheet is attached, such as a confirmation, or while
    /// another window is modal, does nothing here.
    private func takes(_ event: NSEvent) -> Bool {
        guard let window, let selection, event.window === window,
            window.attachedSheet == nil, NSApp.modalWindow == nil,
            let frame = window.contentView?.superview
        else { return false }
        let point = event.locationInWindow
        let hit = frame.hitTest(point)
        let paragraph = (hit as? WordTextView).flatMap { $0.pageSelection === selection ? $0 : nil }
        // A right-click in a text view gives it the focus before asking for its
        // menu (tried on macOS 26), which would end the selection the menu is for.
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            guard let paragraph, let menu = menu(at: point, in: paragraph) else { return false }
            NSMenu.popUpContextMenu(menu, with: event, for: paragraph)
            return true
        }
        if event.modifierFlags.contains(.shift), let paragraph, extend(to: paragraph, at: point) {
            return true
        }
        if selection.range != nil, let hit, !(hit is NSTextView), !(hit is NSScroller),
            let page = enclosingScrollView, hit.isDescendant(of: page)
        {
            selection.end()
        }
        return false
    }

    /// The menu of a secondary click at `point`, in the window's coordinates,
    /// on text of `view` that the page's selection covers: Copy, which copies
    /// that selection, as an editor's menu does on its selection. Internal so
    /// that tests ask it, since showing a menu waits for the reader.
    func menu(at point: NSPoint, in view: WordTextView) -> NSMenu? {
        guard let range = selection?.range, let index = view.paragraph,
            let part = range.part(ofParagraph: index, length: (view.string as NSString).length),
            let manager = view.layoutManager, let container = view.textContainer
        else { return nil }
        let local = view.convert(point, from: nil)
        let origin = view.textContainerOrigin
        let inContainer = NSPoint(x: local.x - origin.x, y: local.y - origin.y)
        let glyph = manager.glyphIndex(for: inContainer, in: container)
        let bounds = manager.boundingRect(
            forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        guard bounds.contains(inContainer),
            NSLocationInRange(manager.characterIndexForGlyph(at: glyph), part)
        else { return nil }
        let menu = NSMenu()
        let copy = NSMenuItem(
            title: String(localized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        return menu
    }

    /// Shift-click in `view`, at `point` in the window's coordinates: selects
    /// from the cursor or selection of the paragraph being edited, or from
    /// where the page's selection began, to the click.
    private func extend(to view: WordTextView, at point: NSPoint) -> Bool {
        guard let selection, let window, let index = view.paragraph else { return false }
        let head = TranscriptSelection.Position(
            paragraph: index,
            offset: view.characterIndexForInsertion(at: view.convert(point, from: nil)))
        let anchor: TranscriptSelection.Position
        if let range = selection.range {
            anchor = range.anchor
        } else if let editing = window.firstResponder as? WordTextView, editing !== view,
            editing.pageSelection === selection, let from = editing.paragraph
        {
            let selected = editing.selectedRange()
            anchor = TranscriptSelection.Position(
                paragraph: from, offset: index > from ? selected.location : NSMaxRange(selected))
        } else {
            return false
        }
        guard anchor.paragraph != index else {
            // Back in the paragraph it began in: the selection is its own.
            let from = min(anchor.offset, head.offset)
            view.takeFocus(
                selecting: NSRange(location: from, length: abs(anchor.offset - head.offset)))
            return true
        }
        selection.select(TranscriptSelection(anchor: anchor, head: head))
        selection.hold()
        return true
    }

    // MARK: Keys

    /// Escape comes as a cancel command, an arrow as a move, Tab as a tab;
    /// keys that would edit come as commands nothing here performs, or as text,
    /// which is refused.
    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func insertText(_ insertString: Any) {
        NSSound.beep()
    }

    override func cancelOperation(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }

    /// Tab leaves the selection, as it leaves any view, then goes on along
    /// the window's key views: this responder is in none of them.
    override func insertTab(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        window?.selectNextKeyView(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        window?.selectPreviousKeyView(sender)
    }

    override func moveLeft(_ sender: Any?) { collapse(toStart: true) }
    override func moveUp(_ sender: Any?) { collapse(toStart: true) }
    override func moveRight(_ sender: Any?) { collapse(toStart: false) }
    override func moveDown(_ sender: Any?) { collapse(toStart: false) }

    /// Ends the selection with the cursor at its start or end, as an editor
    /// does, when that paragraph is on screen; otherwise ends it only.
    private func collapse(toStart: Bool) {
        guard let selection, let range = selection.range else { return }
        let place = toStart ? range.start : range.end
        guard let view = selection.view(of: place.paragraph) else { return selection.end() }
        let offset = min(place.offset, (view.string as NSString).length)
        view.takeFocus(selecting: NSRange(location: offset, length: 0))
    }

    // MARK: Copy

    @objc func copy(_ sender: Any?) {
        copy(to: .general)
    }

    /// Writes the selected text to `pasteboard`; tests give one of their own.
    func copy(to pasteboard: NSPasteboard) {
        guard let text = selection?.text else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) && selection?.range != nil
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { selection?.range != nil }

    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }

    override func accessibilityLabel() -> String? {
        String(localized: "Text selected across paragraphs")
    }

    override func accessibilityValue() -> Any? {
        selection?.text
    }
}
