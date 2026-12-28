// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Edits a paragraph with native spelling and selection. Undo is the
/// transcript's (`TranscriptUndo`).
/// Both comparison columns use attributed text to highlight changed words.
struct ParagraphEditor: NSViewRepresentable {
    let text: String
    /// The paragraph as the engine wrote it, to tell corrections apart.
    let original: String
    let size: CGFloat
    let isEditable: Bool
    var isRemoved = false
    let edit: (String) -> Void
    var showsChanges = true
    var matches: [NSRange] = []
    var currentMatch: NSRange?
    var activate: () -> Void = {}
    /// The timed words found in the text, for playing from one and marking
    /// the uncertain ones.
    var words: [WordLayout.Placed] = []
    /// The paragraph's opening second when its words are timed, so that a click
    /// in text written since still plays from about there.
    var timedStart: TimeInterval?
    var playingWord: NSRange?
    /// Takes the text cursor along with the word being heard.
    var movesCursor = false
    var showsUncertainWords = true
    var playFrom: (TimeInterval) -> Void = { _ in }
    /// Called at each key, before the model has the text.
    var typing: () -> Void = {}
    /// The paragraph's place in the transcript, for a selection that runs
    /// into it; nil for the original text, which none reaches.
    var paragraph: Int?
    /// Text selected across paragraphs, whose part here the text view draws.
    var pageSelection: PageSelection?
    /// The page's cursor, which the text view tells of a click holding the
    /// cursor and of the cursor hidden with its row.
    var cursor: ParagraphCursor?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WordTextView {
        let view = Self.makeTextView()
        view.delegate = context.coordinator
        return view
    }

    /// The text view of a paragraph, before it has an editor. Apart from
    /// `makeNSView`, which takes SwiftUI's context, so that tests check the
    /// view the app shows.
    static func makeTextView() -> WordTextView {
        // TextKit 1 on purpose: the height of the laid out text, which decides
        // the height of the row, is read from its layout manager.
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(
            size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let view = WordTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        // A history of its own would undo the typing and nothing else, and be
        // lost with the row.
        view.allowsUndo = false
        return view
    }

    func updateNSView(_ view: WordTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        view.isEditable = isEditable
        view.isSelectable = true
        if let paragraph, let pageSelection { pageSelection.register(view, as: paragraph) }
        view.cursor = cursor
        let words = words
        let timedStart = timedStart
        let playFrom = playFrom
        let placedIn = text
        view.playFromCharacter = { [weak view] index in
            guard let view, let timedStart else { return false }
            // The words were placed in the model's text, which does not have
            // yet the typing this click has just handed over.
            let index = WordLayout.index(index, in: view.string, placedIn: placedIn)
            playFrom(WordLayout.time(at: index, in: words, from: timedStart))
            return true
        }
        // While typing, the text view is ahead of the model: nothing here may
        // put the model's older text back, or style the text by stale ranges.
        guard context.coordinator.pending == nil else { return }
        // Composing changes the view alone, with nothing pending: an accent
        // waiting for its letter stays unless the model's text changed.
        let replacesText =
            view.string != text
            && (!view.hasMarkedText() || text != context.coordinator.modelText)
        context.coordinator.modelText = text
        if replacesText { replaceText(of: view) }
        view.takeCursorToChange()
        highlight(view, replacesText: replacesText)
        guard !view.hasMarkedText() else { return }
        if context.coordinator.revealed != currentMatch {
            context.coordinator.revealed = currentMatch
            if let currentMatch {
                let expected = text
                DispatchQueue.main.async { [weak view] in
                    guard let view, view.string == expected else { return }
                    view.scrollRangeToVisible(currentMatch)
                }
            }
        }
        let signature = Style(
            text: text, original: original, size: size, isRemoved: isRemoved,
            showsChanges: showsChanges, matches: matches, currentMatch: currentMatch,
            uncertain: showsUncertainWords ? words.filter(\.isUncertain).map(\.range) : [])
        guard context.coordinator.styled != signature else { return }
        style(view)
        context.coordinator.styled = signature
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView view: WordTextView, context: Context
    ) -> CGSize? {
        // Fall back to the current width when SwiftUI leaves it unspecified.
        // AppKit's unbounded intrinsic height would create an endless scroll area.
        let proposed = proposal.width ?? view.bounds.width
        guard proposed > 0, proposed.isFinite,
            let container = view.textContainer, let manager = view.layoutManager
        else { return nil }
        let width = proposed
        container.containerSize = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let height = Self.height(of: manager, in: container)
        context.coordinator.height = height
        return CGSize(width: width, height: ceil(max(height, size * 1.5)))
    }

    static func dismantleNSView(_ view: WordTextView, coordinator: Coordinator) {
        view.pageSelection?.unregister(view)
        coordinator.commit()
    }

    private static func height(of manager: NSLayoutManager, in container: NSTextContainer)
        -> CGFloat
    {
        max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
    }

    /// Puts the model's text in place of what the view shows, the cursor where
    /// it was.
    private func replaceText(of view: NSTextView) {
        // An accent waiting for its letter ends first, taken out of the text,
        // or the cursor keeps its width in the new one and the letter lands
        // past its place.
        if view.hasMarkedText() {
            view.inputContext?.discardMarkedText()
            view.setMarkedText(
                "", selectedRange: NSRange(location: 0, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let selected = view.selectedRange()
        view.string = text
        let end = (text as NSString).length
        view.setSelectedRange(NSRange(location: min(selected.location, end), length: 0))
    }

    /// Shows the word heard, with the selected part, and takes the cursor
    /// along with a new word.
    private func highlight(_ view: WordTextView, replacesText: Bool) {
        let heard = view.heardWord
        view.heardWord = playingWord
        view.showHighlights(redrawing: replacesText)
        if movesCursor, let playingWord, replacesText || heard != playingWord {
            view.follow(playingWord)
        }
    }

    /// Corrections in their own colour, the rest as written.
    private func style(_ view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let whole = NSRange(location: 0, length: (view.string as NSString).length)
        storage.beginEditing()
        storage.setAttributes(
            [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor],
            range: whole)
        let changed = showsChanges ? Edits.changed(from: original, to: view.string) : []
        for range in Edits.ranges(of: changed, in: view.string) {
            let marked = NSRange(range, in: view.string)
            // A line, not the colour of the text: green or red letters fall
            // below a readable contrast, and colour alone does not say which
            // of two words replaced the other. Added words are underlined,
            // removed ones struck through.
            storage.addAttributes(
                isRemoved
                    ? [
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .strikethroughColor: NSColor.systemRed,
                    ]
                    : [
                        .underlineStyle: NSUnderlineStyle.thick.rawValue,
                        .underlineColor: NSColor.systemGreen,
                    ], range: marked)
        }
        for range in matches where range.location >= 0 && NSMaxRange(range) <= whole.length {
            storage.addAttribute(
                .backgroundColor,
                value: NSColor.systemYellow.withAlphaComponent(0.22), range: range)
        }
        if showsUncertainWords {
            for word in words where word.isUncertain && NSMaxRange(word.range) <= whole.length {
                storage.addAttributes(
                    [
                        .underlineStyle: NSUnderlineStyle.single.rawValue
                            | NSUnderlineStyle.patternDot.rawValue,
                        .underlineColor: NSColor.systemOrange,
                        .toolTip: String(localized: "The model was unsure of this word"),
                    ], range: word.range)
            }
        }
        if let currentMatch, currentMatch.location >= 0, NSMaxRange(currentMatch) <= whole.length {
            storage.addAttribute(
                .backgroundColor,
                value: NSColor.controlAccentColor.withAlphaComponent(0.30), range: currentMatch)
        }
        storage.endEditing()
        view.typingAttributes = [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor,
        ]
    }

    struct Style: Equatable {
        let text: String
        let original: String
        let size: CGFloat
        let isRemoved: Bool
        let showsChanges: Bool
        let matches: [NSRange]
        let currentMatch: NSRange?
        let uncertain: [NSRange]
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ParagraphEditor
        var styled: Style?
        var revealed: NSRange?
        var updating = false
        /// Typed text the model has not received yet. A key then redraws this
        /// paragraph alone; the model, and the page with it, follow after a
        /// pause or before anything reads the transcript (`TypingBuffer`), and
        /// at `longestWait` if neither comes first.
        var pending: String?
        /// The model's text as this view last had it from the model or gave it.
        var modelText = ""
        /// Tests shorten this.
        var longestWait = TypingBuffer.longestWait
        /// When the text now pending has waited `longestWait`.
        private var handOverBy = ContinuousClock.now
        /// When the pause after the last key ends.
        private var pauseEnds = ContinuousClock.now
        /// Whether the reader is typing here: no pause has followed the last
        /// key, even where the model has the text already, as after
        /// `longestWait` or a shortcut.
        var isBeingTypedIn: Bool {
            pending != nil || ContinuousClock.now < pauseEnds
        }
        /// The height of the laid out text, last given to SwiftUI.
        var height: CGFloat = 0
        private(set) var commitAfterPause: Task<Void, Never>?

        init(_ parent: ParagraphEditor) { self.parent = parent }

        /// Whether a change in a text view is the reader at work in it: not
        /// this editor updating the view, a paragraph left dropping its
        /// selection, or text a drag takes out of a paragraph left.
        private func readerIsIn(_ view: Any?) -> Bool {
            guard !updating, let view = view as? WordTextView else { return false }
            return !view.isDroppingSelection && view.window?.firstResponder === view
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            if readerIsIn(notification.object) { parent.activate() }
        }

        func textDidBeginEditing(_ notification: Notification) {
            if readerIsIn(notification.object) { parent.activate() }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.cursor?.isHeld = false
            styled = nil
            if pending == nil { handOverBy = .now + longestWait }
            pending = view.string
            pauseEnds = .now + TypingBuffer.pause
            parent.typing()
            fitHeight(of: view)
            TypingBuffer.hold(self)
            commitAfterPause?.cancel()
            commitAfterPause = nil
            // An accent typed with a dead key waits for its letter: "pr^" is
            // not a correction. The next key, or a hand over, commits it.
            guard !view.hasMarkedText() else { return }
            let deadline = min(pauseEnds, handOverBy)
            commitAfterPause = Task { [weak self] in
                try? await Task.sleep(until: deadline, clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.commit()
            }
        }

        /// Comes as the focus leaves, and right after a change in a view that
        /// does not have it: a drag taking out of here the text it put in
        /// another paragraph, which still holds it. Both go together.
        func textDidEndEditing(_ notification: Notification) {
            TypingBuffer.flush()
        }

        /// Hands the typed text to the model.
        func commit() {
            commitAfterPause?.cancel()
            commitAfterPause = nil
            TypingBuffer.release(self)
            guard let text = pending else { return }
            pending = nil
            modelText = text
            parent.edit(text)
        }

        /// A new line changes the height of the row. SwiftUI learns it from
        /// the intrinsic size, since the model hears of the text only later.
        private func fitHeight(of view: NSTextView) {
            guard let manager = view.layoutManager, let container = view.textContainer else {
                return
            }
            manager.ensureLayout(for: container)
            let laidOut = ParagraphEditor.height(of: manager, in: container)
            guard laidOut != height else { return }
            height = laidOut
            view.invalidateIntrinsicContentSize()
        }
    }
}
