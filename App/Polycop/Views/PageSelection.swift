// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Text selected across paragraphs on a transcript's page. The page's text
/// (`EntryText`) owns it, not the text views: a paragraph it covers may have
/// none, scrolled far away, so each row is given its part to show. Text
/// selected within one paragraph stays that paragraph's own.
@Observable
final class PageSelection {
    /// Not observed: it changes at each move of a drag, and each paragraph's
    /// text view draws its own part (`WordTextView.showHighlights`), so that
    /// a move redraws only the paragraphs whose part it changes, and no view
    /// of SwiftUI.
    @ObservationIgnored private(set) var range: TranscriptSelection?

    /// Whether nothing is selected across paragraphs, which the list of
    /// paragraphs reads (`TranscriptView`), and no view of the page's
    /// structure: it changes only as a selection begins or ends.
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
    /// in it yet. Given once by `EntryText` so it keeps `@State` with a
    /// default value.
    @ObservationIgnored var transcript: () -> [Transcript.Paragraph]

    /// Undo and redo of the open transcript, which Edit's commands reach from
    /// the text and from a selection across paragraphs. Given with
    /// `transcript`.
    @ObservationIgnored var undo: TranscriptUndo?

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

    init(transcript: @escaping () -> [Transcript.Paragraph] = { [] }) {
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

    /// Selects the whole transcript and gives the page the focus for it, as
    /// Select All does a second time; false for a transcript of one paragraph,
    /// which that paragraph's own selection covers. Typing is handed over
    /// first, so that the last paragraph ends where its text does.
    func selectAll() -> Bool {
        TypingBuffer.flush()
        let paragraphs = transcript()
        guard paragraphs.count > 1, let last = paragraphs.last else { return false }
        select(
            TranscriptSelection(
                anchor: .init(paragraph: 0, offset: 0),
                head: .init(
                    paragraph: paragraphs.count - 1, offset: (last.text as NSString).length)))
        hold()
        return true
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
