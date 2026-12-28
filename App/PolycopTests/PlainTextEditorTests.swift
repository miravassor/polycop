// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Polycop

/// The text of a `PlainTextEditor`, set from outside as the glossaries do.
@Observable
private final class Shown {
    var text = "Descartes"
}

private struct ShownEditor: View {
    @Bindable var shown: Shown

    var body: some View {
        PlainTextEditor(text: $shown.text, label: "Terms")
    }
}

/// A text given while an accent waits for its letter is shown at once: the next
/// key would otherwise put the old text back over it.
@MainActor
@Test func aTextGivenWhileAnAccentWaitsIsShown() async throws {
    let shown = Shown()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
        styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    defer { window.close() }
    let host = NSHostingView(rootView: ShownEditor(shown: shown))
    window.contentView = host
    let editor = try await waitForTextView(in: host, matching: "Descartes")
    editor.setMarkedText(
        "^", selectedRange: NSRange(location: 1, length: 0),
        replacementRange: NSRange(location: 9, length: 0))

    let given = "Descartes\nPascal"
    shown.text = given

    _ = try await waitForTextView(in: host, matching: given)
    editor.insertText("s", replacementRange: NSRange(location: 16, length: 0))
    #expect(shown.text == given + "s")
}
