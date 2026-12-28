// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// Typing held in paragraph editors before the model has it. A click, a
/// shortcut, a menu or quitting hands it over first, so whatever reads a
/// transcript reads what was typed. VoiceOver and Voice Control can press a
/// button with none of these, so each action of `AppModel` that reads or
/// rewrites the text calls `flush()` first, those a menu has handed over for
/// included.
enum TypingBuffer {
    /// How long typing waits before reaching the model on its own.
    static let pause: Duration = .milliseconds(500)
    /// The longest typed text waits to reach the model, and then the disk,
    /// while the typing goes on without the pause either waits for: a crash
    /// loses what waits.
    static let longestWait: Duration = .seconds(10)
    private static var editors: [ObjectIdentifier: ParagraphEditor.Coordinator] = [:]
    private static var isWatching = false

    static func hold(_ editor: ParagraphEditor.Coordinator) {
        editors[ObjectIdentifier(editor)] = editor
        watch()
    }

    static func release(_ editor: ParagraphEditor.Coordinator) {
        editors[ObjectIdentifier(editor)] = nil
    }

    /// The transcripts corrected by the hand over under way, nil outside one.
    private static var corrected: Set<Entry.ID>?

    /// Hands every held text to the model.
    static func flush() {
        corrected = []
        defer { corrected = nil }
        for editor in editors.values { editor.commit() }
    }

    /// Whether a paragraph now handed over makes a correction of its own. Text
    /// dragged into another paragraph leaves both held, and their hand over is
    /// one move, which one undo takes back from both.
    static func beginsCorrection(of id: Entry.ID) -> Bool {
        corrected?.insert(id).inserted ?? true
    }

    /// Plain keys go on typing; anything else may act on the transcript.
    private static func watch() {
        guard !isWatching else { return }
        isWatching = true
        NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { event in
            if event.type != .keyDown
                || !event.modifierFlags.isDisjoint(with: [.command, .control])
            {
                flush()
            }
            return event
        }
        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { flush() }
        }
    }
}
