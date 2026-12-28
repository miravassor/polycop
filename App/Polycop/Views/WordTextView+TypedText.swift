// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

extension WordTextView {
    /// A text view made in code follows the system's text input settings,
    /// all on by default. A typed apostrophe would then differ from the
    /// engine's, which Find, Replace All and course corrections look for, and
    /// spelling correction would rewrite the names a lecture is full of.
    /// Writing Tools are off: a transcript keeps what was said, and they
    /// rewrite it, many words at once.
    func keepTextAsTyped() {
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        if #available(macOS 15, *) {
            writingToolsBehavior = .none
        }
    }

    /// AppKit adds Writing Tools to the Edit menu, and the view enables their
    /// commands whatever its `writingToolsBehavior`.
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if #available(macOS 15.2, *), item.action == #selector(showWritingTools(_:)),
            writingToolsBehavior == .none
        {
            return false
        }
        if [#selector(undo(_:)), #selector(redo(_:))].contains(item.action) {
            return pageSelection?.undo?.validate(item) == true
        }
        return super.validateMenuItem(item)
    }
}
