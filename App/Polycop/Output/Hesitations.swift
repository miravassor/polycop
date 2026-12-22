// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NaturalLanguage
import RegexBuilder

/// Hesitation sounds, removed from a text export on request.
///
/// Only sounds without meaning are listed. Words such as "ben", "du coup" or
/// "voilà" can carry sense, so they stay and the text keeps its meaning.
nonisolated enum Hesitations {
    /// The sounds listed are French and English ones. "um", "Heu", "hum" and
    /// "bah" are words in other offered languages, so a transcript without a
    /// told language keeps the option and checks its text when exporting.
    static func cover(_ language: String?) -> Bool {
        language == nil || language == "fr" || language == "en"
    }

    /// A transcript whose language is not known keeps the option.
    static func cover(_ entry: Entry) -> Bool {
        cover(entry.toldLanguage)
    }

    /// Built where it is used, since a Regex is not Sendable.
    private static func sound(includingWords: Bool) -> Regex<Substring> {
        let always = /e+u+h+|h+m+|m+h+|u+h+|e+r+m+/
        let words = /h+e+u+|h+u+m+|bah|u+m+/
        let core =
            includingWords
            ? ChoiceOf {
                always
                words
            }.regex : always
        return Regex {
            /\b/
            core
            /\b(?:,|…|\.\.\.)*\s*/
        }
        .ignoresCase()
    }

    /// The text without its hesitations. A sentence that opened on one opens
    /// on the next word, capitalized. A text that was nothing else is empty.
    static func removed(from text: String) -> String {
        removed(from: text, matching: sound(includingWords: true))
    }

    /// Removes hesitation sounds from `paragraphs` for export, dropping any
    /// paragraph left empty. When `language` is nil, "um", "Heu", "hum" and
    /// "bah" go only when the text reads as French or English.
    static func removed(
        from paragraphs: [Transcript.Paragraph], language: String?
    ) -> [Transcript.Paragraph] {
        guard cover(language) else { return paragraphs }
        let all = sound(includingWords: true)
        let matching =
            language != nil || readsAsFrenchOrEnglish(paragraphs, stripping: all)
            ? all : sound(includingWords: false)
        return paragraphs.compactMap { paragraph in
            let text = removed(from: paragraph.text, matching: matching)
            // A paragraph that was only "Euh." would export as a bare time.
            guard !text.isEmpty else { return nil }
            var updated = paragraph
            updated.text = text
            return updated
        }
    }

    private static func readsAsFrenchOrEnglish(
        _ paragraphs: [Transcript.Paragraph], stripping sounds: Regex<Substring>
    ) -> Bool {
        // NLLanguageRecognizer.h warns that identification is less reliable below 30 characters.
        let eligible = paragraphs.filter { $0.text.count >= 30 }
        let count = min(eligible.count, 20)
        guard count > 0 else { return false }
        let recognizer = NLLanguageRecognizer()
        var agreed = false
        for step in 0..<count {
            let index = count == 1 ? 0 : step * (eligible.count - 1) / (count - 1)
            let text = removed(from: eligible[index].text, matching: sounds)
            guard text.count >= 30 else { continue }
            recognizer.reset()
            recognizer.processString(text)
            let hypotheses = recognizer.languageHypotheses(withMaximum: 4)
            if (hypotheses[.french] ?? 0) + (hypotheses[.english] ?? 0) >= 0.7 {
                agreed = true
            } else if hypotheses.contains(where: {
                $0.key != .french && $0.key != .english && $0.value >= 0.5
            }) {
                return false
            }
        }
        return agreed
    }

    private static func removed(from text: String, matching sound: Regex<Substring>) -> String {
        var result = ""
        var capitalizesNext = false
        var rest = text[...]
        for match in text.matches(of: sound) {
            let word = match.0.prefix(while: \.isLetter)
            guard
                isHesitationCasing(
                    word, startsSentence: endsSentence(text[..<match.range.lowerBound]))
            else { continue }
            append(
                text[rest.startIndex..<match.range.lowerBound], to: &result,
                capitalizing: capitalizesNext)
            capitalizesNext = endsSentence(result)
            rest = text[match.range.upperBound...]
            // A hesitation said as a sentence of its own takes its full stop
            // or question mark with it.
            if capitalizesNext, let end = rest.prefixMatch(of: /[.!?]+\s*/) {
                rest = rest[end.range.upperBound...]
            }
        }
        append(rest, to: &result, capitalizing: capitalizesNext)
        let cleaned =
            result
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            // A comma left before the end of the sentence goes with the hesitation.
            .replacingOccurrences(of: ",.", with: ".")
            .replacingOccurrences(of: ", ?", with: " ?")
            .replacingOccurrences(of: ", !", with: " !")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.contains { $0.isLetter || $0.isNumber } ? cleaned : ""
    }

    // Abbreviations and units such as "HMM" and "5 mH" are not hesitations.
    private static func isHesitationCasing(_ word: Substring, startsSentence: Bool) -> Bool {
        if word.allSatisfy(\.isLowercase) { return true }
        guard startsSentence, let first = word.first else { return false }
        return first.isUppercase && word.dropFirst().allSatisfy(\.isLowercase)
    }

    private static func endsSentence(_ text: some StringProtocol) -> Bool {
        guard let last = text.last(where: { !$0.isWhitespace }) else { return true }
        return ".!?…".contains(last)
    }

    private static func append(_ piece: Substring, to result: inout String, capitalizing: Bool) {
        guard capitalizing, let first = piece.first else {
            result += piece
            return
        }
        result += first.uppercased() + piece.dropFirst()
    }
}
