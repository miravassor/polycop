// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Polycop

/// Typing stays in the text view: the model has it after a pause, when it is
/// handed over, or when the paragraph goes away, never at each key.
@MainActor
@Test func typingReachesTheModelOnceHandedOver() async throws {
    var edits: [String] = []
    var keys = 0
    let editor = ParagraphEditor(
        text: "Bonjour.", original: "Bonjour.", size: 13, isEditable: true,
        edit: { edits.append($0) }, typing: { keys += 1 })
    let coordinator = editor.makeCoordinator()
    let view = WordTextView()
    func type(_ text: String) {
        view.string = text
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
    }

    type("Bonjour à tous.")
    #expect(keys == 1)
    #expect(edits.isEmpty)
    TypingBuffer.flush()
    #expect(edits == ["Bonjour à tous."])

    type("Bonsoir à tous.")
    for _ in 0..<100 where edits.count < 2 {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(edits == ["Bonjour à tous.", "Bonsoir à tous."])

    type("Bonsoir à toutes.")
    ParagraphEditor.dismantleNSView(view, coordinator: coordinator)
    #expect(edits.last == "Bonsoir à toutes.")
    TypingBuffer.flush()
    #expect(edits.count == 3)
}

/// A control reached with the keyboard, as buttons are with Full Keyboard Access.
private final class FocusableControl: NSControl {
    override var acceptsFirstResponder: Bool { true }
}

/// Space plays or pauses outside the text, types a space inside it, and leaves
/// modified keys, focused controls and other windows alone. Escape leaves the text.
@MainActor
@Test func spacePlaysOutsideTheText() throws {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    let watcher = SpaceToPlay.Watcher()
    let text = WordTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    let field = NSTextField(frame: NSRect(x: 0, y: 120, width: 200, height: 22))
    let list = NSTableView(frame: NSRect(x: 0, y: 150, width: 200, height: 100))
    let control = FocusableControl(frame: NSRect(x: 220, y: 0, width: 40, height: 20))
    for view in [watcher, text, field, list, control] { window.contentView?.addSubview(view) }
    func key(_ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 49))
    }

    #expect(watcher.plays(on: try key(" ")))
    #expect(!watcher.plays(on: try key(" ", .shift)))
    #expect(!watcher.plays(on: try key("a")))
    window.makeFirstResponder(text)
    #expect(!watcher.plays(on: try key(" ")))
    text.cancelOperation(nil)
    #expect(watcher.plays(on: try key(" ")))
    text.isEditable = false
    window.makeFirstResponder(text)
    #expect(watcher.plays(on: try key(" ")))
    window.makeFirstResponder(field)
    #expect(!watcher.plays(on: try key(" ")))
    window.makeFirstResponder(list)
    #expect(watcher.plays(on: try key(" ")))
    window.makeFirstResponder(control)
    #expect(!watcher.plays(on: try key(" ")))
    window.makeFirstResponder(nil)
    watcher.isEnabled = false
    #expect(!watcher.plays(on: try key(" ")))
}

/// While the reader edits, the cursor follows the word heard into its
/// paragraph, which becomes the one the reader works in, but not after a
/// click placed it, nor over a selection.
@MainActor
@Test func theCursorFollowsTheWordHeardAfterTyping() {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    let first = WordTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
    let second = WordTextView(frame: NSRect(x: 0, y: 150, width: 300, height: 100))
    first.string = "Bonjour à tous."
    second.string = "Le cours commence."
    let cursor = ParagraphCursor()
    for (index, view) in [first, second].enumerated() {
        window.contentView?.addSubview(view)
        view.cursor = cursor
        view.paragraph = index
    }

    window.makeFirstResponder(first)
    cursor.activate(0)
    second.follow(NSRange(location: 3, length: 5))
    #expect(window.firstResponder === second)
    #expect(second.selectedRange() == NSRange(location: 8, length: 0))
    // Where Replay Passage and the edge go along with it.
    #expect(cursor.paragraph == 1)

    cursor.isHeld = true
    second.follow(NSRange(location: 9, length: 8))
    #expect(second.selectedRange() == NSRange(location: 8, length: 0))

    cursor.isHeld = false
    second.setSelectedRange(NSRange(location: 0, length: 2))
    second.follow(NSRange(location: 9, length: 8))
    #expect(second.selectedRange() == NSRange(location: 0, length: 2))

    window.makeFirstResponder(nil)
    first.follow(NSRange(location: 0, length: 7))
    #expect(window.firstResponder === window)
    #expect(cursor.paragraph == 1)
}

/// Playback moves the cursor neither out of a paragraph holding typing the
/// model has not received, or text being composed, nor within it: the keys
/// that follow would land where it took the cursor.
@MainActor
@Test func playbackLeavesTheCursorWhereTheReaderTypes() async throws {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    let editor = ParagraphEditor(
        text: "Bonjour à tous.", original: "Bonjour à tous.", size: 13, isEditable: true,
        edit: { _ in })
    let coordinator = editor.makeCoordinator()
    let typed = ParagraphEditor.makeTextView()
    let other = ParagraphEditor.makeTextView()
    typed.delegate = coordinator
    typed.string = "Bonjour à tous."
    other.string = "Le cours commence."
    typed.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
    other.frame = NSRect(x: 0, y: 150, width: 300, height: 100)
    window.contentView?.addSubview(typed)
    window.contentView?.addSubview(other)
    window.makeFirstResponder(typed)
    typed.setSelectedRange(NSRange(location: 7, length: 0))
    let atTheKeys = NSRange(location: 8, length: 0)

    typed.insertText(",", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(coordinator.pending != nil)
    other.follow(NSRange(location: 3, length: 5))
    #expect(window.firstResponder === typed)
    typed.follow(NSRange(location: 0, length: 3))
    #expect(typed.selectedRange() == atTheKeys)

    // Handed over, and a pause after the key: the cursor goes with the word again.
    coordinator.commit()
    try await Task.sleep(for: TypingBuffer.pause)
    other.follow(NSRange(location: 3, length: 5))
    #expect(window.firstResponder === other)

    // Text being composed, with no editor to hold it.
    other.setMarkedText(
        "^", selectedRange: NSRange(location: 1, length: 0),
        replacementRange: NSRange(location: NSNotFound, length: 0))
    typed.follow(NSRange(location: 0, length: 7))
    #expect(window.firstResponder === other)
    #expect(other.hasMarkedText())
}

/// Typing that never stops for a pause reaches the model all the same, and
/// playback still leaves the cursor where the reader types once it has.
@MainActor
@Test func typingWithoutAPauseReachesTheModelAndKeepsTheCursor() async throws {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    let typed = ParagraphEditor.makeTextView()
    let other = ParagraphEditor.makeTextView()
    other.string = "Le cours commence."
    typed.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
    other.frame = NSRect(x: 0, y: 150, width: 300, height: 100)
    window.contentView?.addSubview(typed)
    window.contentView?.addSubview(other)
    var lastKey = ContinuousClock.now
    // Set once a hand over comes while the keys do: whether the cursor stayed.
    var stayed: Bool?
    let editor = ParagraphEditor(
        text: "", original: "", size: 13, isEditable: true,
        edit: { _ in
            guard lastKey.duration(to: .now) < TypingBuffer.pause else { return }
            other.follow(NSRange(location: 3, length: 5))
            stayed = window.firstResponder === typed
        })
    let coordinator = editor.makeCoordinator()
    coordinator.longestWait = .milliseconds(200)
    typed.delegate = coordinator
    window.makeFirstResponder(typed)

    for _ in 0..<200 where stayed == nil {
        lastKey = .now
        typed.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(stayed == true)

    // Once a pause follows the last key, the cursor goes with the word heard.
    coordinator.commit()
    try await Task.sleep(for: TypingBuffer.pause)
    other.follow(NSRange(location: 3, length: 5))
    #expect(window.firstResponder === other)
}

/// After a jump, the row being edited is hidden with the cursor in it; the
/// paragraph heard then takes the cursor, which a reader who left the text
/// with Escape does not see happen.
@MainActor
@Test func theCursorFollowsPastTheRowItLeft() {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)
    let first = WordTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
    let far = WordTextView(frame: NSRect(x: 0, y: 150, width: 300, height: 100))
    first.string = "Bonjour à tous."
    far.string = "Le cours commence."
    let cursor = ParagraphCursor()
    for view in [first, far] {
        window.contentView?.addSubview(view)
        view.cursor = cursor
    }

    window.makeFirstResponder(first)
    first.isHidden = true
    far.follow(NSRange(location: 3, length: 5))
    #expect(window.firstResponder === far)
    #expect(far.selectedRange() == NSRange(location: 8, length: 0))

    window.makeFirstResponder(nil)
    far.follow(NSRange(location: 9, length: 8))
    #expect(window.firstResponder === window)
}

/// What is typed stays as typed, whatever the system's text input settings:
/// a curly apostrophe would hide a word from Find and course corrections.
@MainActor
@Test func theEditorTypesWhatIsTyped() {
    for view in [WordTextView(), WordTextView(frame: .zero, textContainer: NSTextContainer())] {
        #expect(!view.isAutomaticQuoteSubstitutionEnabled)
        #expect(!view.isAutomaticDashSubstitutionEnabled)
        #expect(!view.isAutomaticSpellingCorrectionEnabled)
        #expect(!view.isAutomaticTextReplacementEnabled)
    }
}

/// Writing Tools stay off the paragraphs: out of the context menu, and dimmed
/// in the Edit menu, where AppKit adds them.
@MainActor
@Test func writingToolsStayOffTheParagraphs() {
    guard #available(macOS 15.2, *) else { return }
    let view = ParagraphEditor.makeTextView()
    #expect(view.writingToolsBehavior == .none)
    // The one standard item holds the commands in its submenu.
    let commands = NSMenuItem.writingToolsItems.flatMap { [$0] + ($0.submenu?.items ?? []) }
        .filter { $0.action == #selector(NSResponder.showWritingTools(_:)) }
    // Where Writing Tools can run, there are commands to check.
    #expect(!commands.isEmpty || !NSWritingToolsCoordinator.isWritingToolsAvailable)
    for item in commands {
        #expect(!view.validateMenuItem(item), "\(item.title)")
    }
}

/// An accent typed with a dead key is not a correction until its letter
/// follows, so no pause hands it to the model on its own.
@MainActor
@Test func anAccentWaitingForItsLetterIsNotCommittedAfterAPause() {
    var edits: [String] = []
    let editor = ParagraphEditor(
        text: "pr", original: "pr", size: 13, isEditable: true, edit: { edits.append($0) })
    let coordinator = editor.makeCoordinator()
    // On TextKit 1, as the editor is: reaching the layout manager of a
    // TextKit 2 view switches it over and drops the marked text.
    let view = ParagraphEditor.makeTextView()
    view.string = "pr"
    view.setSelectedRange(NSRange(location: 2, length: 0))
    let changed = Notification(name: NSText.didChangeNotification, object: view)

    view.setMarkedText(
        "^", selectedRange: NSRange(location: 1, length: 0),
        replacementRange: NSRange(location: NSNotFound, length: 0))
    coordinator.textDidChange(changed)
    #expect(view.hasMarkedText())
    #expect(coordinator.commitAfterPause == nil)

    view.insertText("ê", replacementRange: view.markedRange())
    coordinator.textDidChange(changed)
    #expect(!view.hasMarkedText())
    #expect(coordinator.commitAfterPause != nil)
    TypingBuffer.flush()
    #expect(edits == ["prê"])
}

/// Play From Cursor plays from where the text cursor stands, as Option-click
/// does from where the pointer is.
@MainActor
@Test func playFromCursorPlaysFromTheCursor() {
    let view = WordTextView()
    view.string = "Bonjour à tous."
    var played: [Int] = []
    view.playFromCharacter = { index in
        played.append(index)
        return true
    }

    view.setSelectedRange(NSRange(location: 8, length: 0))
    view.playFromCursor(nil)

    #expect(played == [8])
}

/// Hiding the library with the focus on it, as a window opening with the library
/// hidden does, must not put the cursor in the text: Space would type there.
@MainActor
@Test func hidingTheFocusedViewLeavesTheTextAlone() throws {
    final class Focusable: NSView {
        override var acceptsFirstResponder: Bool { true }
    }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled],
        backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let library = Focusable(frame: NSRect(x: 0, y: 0, width: 50, height: 200))
    let text = WordTextView(frame: NSRect(x: 50, y: 0, width: 150, height: 200))
    window.contentView?.addSubview(library)
    window.contentView?.addSubview(text)
    library.nextKeyView = text
    text.nextKeyView = library
    window.orderBack(nil)
    try #require(window.makeFirstResponder(library))
    library.isHidden = true
    #expect(window.firstResponder !== text)
}

/// A paragraph that resizes must not scroll the page, which AppKit does only in
/// the real window, checked there. A jump to a match still has to scroll a
/// paragraph not being edited.
@MainActor
@Test func aParagraphNotBeingEditedStillScrollsWhenAsked() {
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
    let page = FlippedPage(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
    let text = WordTextView(frame: NSRect(x: 0, y: 200, width: 300, height: 60))
    page.addSubview(text)
    scroll.documentView = page
    #expect(text.scrollToVisible(NSRect(x: 0, y: 0, width: 10, height: 20)))
    #expect(scroll.contentView.bounds.origin.y > 0)
}

private final class FlippedPage: NSView {
    override var isFlipped: Bool { true }
}
