// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Places the page's responder for a selection across paragraphs.
struct SelectionHolder: NSViewRepresentable {
    let selection: PageSelection
    let cursor: ParagraphCursor

    func makeNSView(context: Context) -> SelectionResponder {
        SelectionResponder()
    }

    func updateNSView(_ view: SelectionResponder, context: Context) {
        view.selection = selection
        view.cursor = cursor
        cursor.responder = view
        selection.responder = view
    }

    static func dismantleNSView(_ view: SelectionResponder, coordinator: ()) {
        view.stopWatching()
    }
}

/// The focus while text is selected across paragraphs: Copy copies it, Select
/// All takes the whole transcript, Escape or an arrow key ends it, and so does
/// the focus going anywhere else, a click in the text or Tab among them.
/// Typing, Delete, Cut and Paste find nothing here to act on, so they change
/// nothing: joining paragraphs would change their times. It also has the focus
/// once the reader leaves the text, for undo alone, which the window would not
/// answer: other keys then do what they do with the focus on the window.
final class SelectionResponder: NSView, NSUserInterfaceValidations {
    var selection: PageSelection?
    var cursor: ParagraphCursor?
    private var monitor: Any?
    private var isRelieving = false

    /// Takes the focus from a row being scrolled away. AppKit gives it to the
    /// window once the row has hidden, where a press of undo would be lost:
    /// refused, that once.
    func relieveHiddenRow() {
        window?.makeFirstResponder(self)
        isRelieving = true
        DispatchQueue.main.async { self.isRelieving = false }
    }

    override var acceptsFirstResponder: Bool { true }

    /// Never reached with Tab: nothing here is selected with the keyboard.
    override var canBecomeKeyView: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resignFirstResponder() -> Bool {
        if isRelieving {
            isRelieving = false
            return false
        }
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
    /// which is refused. With nothing selected the window has them, but for
    /// Tab, which leaves this responder either way.
    override func keyDown(with event: NSEvent) {
        let (tab, escape): (UInt16, UInt16) = (48, 53)  // kVK_Tab, kVK_Escape
        if selection?.range != nil || event.keyCode == tab {
            interpretKeyEvents([event])
        } else {
            // Leaves the text for good, as in a paragraph still in sight.
            if event.keyCode == escape { cursor?.isLost = false }
            window?.keyDown(with: event)
        }
    }

    override func insertText(_ insertString: Any) {
        NSSound.beep()
    }

    override func cancelOperation(_ sender: Any?) { selection?.end() }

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

    /// Select All with text selected across paragraphs selects the whole
    /// transcript.
    override func selectAll(_ sender: Any?) {
        _ = selection?.selectAll()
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
        if [#selector(undo(_:)), #selector(redo(_:))].contains(item.action) {
            return cursor?.undo?.validate(item) == true
        }
        return [#selector(copy(_:)), #selector(selectAll(_:))].contains(item.action)
            && selection?.range != nil
    }

    // MARK: Undo

    @objc func undo(_ sender: Any?) { cursor?.undo?.undo() }
    @objc func redo(_ sender: Any?) { cursor?.undo?.redo() }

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
