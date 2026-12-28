// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Polycop

private func paragraphs(_ texts: [String]) -> [Transcript.Paragraph] {
    texts.enumerated().map { Transcript.Paragraph(start: $0 * 5_000, text: $1) }
}

@Test func unknownLanguageGermanAloneKeepsWordsAndRemovesUnambiguousFillers() {
    let input = [
        "Euh, wir beginnen um neun Uhr mit dem ersten Kapitel.",
        "Die Bauern ernten das Heu um neun Uhr auf der Wiese.",
    ]
    let expected = [
        "Wir beginnen um neun Uhr mit dem ersten Kapitel.",
        "Die Bauern ernten das Heu um neun Uhr auf der Wiese.",
    ]
    #expect(Hesitations.removed(from: paragraphs(input), language: nil).map(\.text) == expected)
}

@Test func unknownLanguagePortugueseAloneKeepsUmAndRemovesUnambiguousFillers() {
    let input = ["Euh, hoje vamos começar um livro sobre a história moderna."]
    let expected = ["Hoje vamos começar um livro sobre a história moderna."]
    #expect(Hesitations.removed(from: paragraphs(input), language: nil).map(\.text) == expected)
}

@Test func unknownLanguageDutchAloneKeepsHumAndRemovesUnambiguousFillers() {
    let input = ["Euh, hij was die ochtend echt in zijn hum, zei ze."]
    let expected = ["Hij was die ochtend echt in zijn hum, zei ze."]
    #expect(Hesitations.removed(from: paragraphs(input), language: nil).map(\.text) == expected)
}

@Test func frenchIntroductionBeforeGermanKeepsUm() {
    let intro =
        "Euh, bonjour à tous, aujourd'hui nous accueillons notre invité pour un séminaire."
    let cleanedIntro =
        "Bonjour à tous, aujourd'hui nous accueillons notre invité pour un séminaire."
    let body = "Wir beginnen um neun Uhr mit dem ersten Kapitel unserer Vorlesung."
    let shortResult = Hesitations.removed(from: paragraphs([intro, body]), language: nil)
    #expect(shortResult.map(\.text) == [cleanedIntro, body])

    let longInput = Array(repeating: intro, count: 4) + Array(repeating: body, count: 40)
    let longResult = Hesitations.removed(from: paragraphs(longInput), language: nil)
    #expect(longResult.first?.text == cleanedIntro)
    #expect(longResult.dropFirst(4).allSatisfy { $0.text == body })
}

@Test func halfAndHalfFrenchAndGermanKeepsUm() {
    let french = "Euh, bonjour à tous, aujourd'hui nous reprenons le cours de philosophie moderne."
    let cleaned = "Bonjour à tous, aujourd'hui nous reprenons le cours de philosophie moderne."
    let german = "Wir beginnen um neun Uhr mit dem ersten Kapitel unserer Vorlesung."
    let input = Array(repeating: french, count: 30) + Array(repeating: german, count: 30)
    let result = Hesitations.removed(from: paragraphs(input), language: nil)
    #expect(result.prefix(30).allSatisfy { $0.text == cleaned })
    #expect(result.dropFirst(30).allSatisfy { $0.text == german })
}

@Test func englishAndFrenchAloneRemoveUmThroughout() {
    let english = Array(
        repeating: "Um, today we examine how, um, working memory interacts with, um, storage.",
        count: 30)
    let cleanedEnglish = Hesitations.removed(from: paragraphs(english), language: nil)
    #expect(
        cleanedEnglish.allSatisfy {
            $0.text == "Today we examine how, working memory interacts with, storage."
        })

    let french = [
        "Euh, bonjour à tous, um, aujourd'hui nous reprenons la question de la mémoire.",
        "Heu, bah, nous verrons trois étapes : l'encodage, le stockage et le rappel.",
    ]
    let cleanedFrench = Hesitations.removed(from: paragraphs(french), language: nil)
    #expect(
        cleanedFrench.map(\.text) == [
            "Bonjour à tous, aujourd'hui nous reprenons la question de la mémoire.",
            "Nous verrons trois étapes : l'encodage, le stockage et le rappel.",
        ])
}

@Test func frenchAndEnglishLecturesWithInconclusiveParagraphsRemoveUm() {
    let figures = "1914, 1918, 1939, 1945, 1958, 1968."
    let names = "Freud, Lacan, Winnicott, Melanie Klein."
    let terms = "Kant, Hegel, Marx, Nietzsche, Husserl, Heidegger, Sartre."
    let mostlyFillers = "Um, uh, um, so, um, uh, um, uh, um, hm."
    let inconclusive = [figures, names, terms, mostlyFillers]

    let french =
        [
            "Euh, bonjour à tous, aujourd'hui nous reprenons le cours de philosophie moderne.",
            "Heu, bah, um, donc le plan du cours est au tableau.",
        ] + inconclusive
    #expect(
        Hesitations.removed(from: paragraphs(french), language: nil).map(\.text) == [
            "Bonjour à tous, aujourd'hui nous reprenons le cours de philosophie moderne.",
            "Donc le plan du cours est au tableau.",
            figures,
            names,
            terms,
            "So.",
        ])

    let english =
        [
            "Um, today we examine how, um, working memory interacts with, um, storage.",
            "Um, so the outline of the lecture is on the board.",
        ] + inconclusive
    #expect(
        Hesitations.removed(from: paragraphs(english), language: nil).map(\.text) == [
            "Today we examine how, working memory interacts with, storage.",
            "So the outline of the lecture is on the board.",
            figures,
            names,
            terms,
            "So.",
        ])

    #expect(
        Hesitations.removed(from: paragraphs([names, mostlyFillers]), language: nil).map(\.text)
            == [names, "Um, um, so, um, um, um."])
}

@Test func veryShortGermanParagraphKeepsUm() {
    let input = ["Um neun Uhr."]
    #expect(Hesitations.removed(from: paragraphs(input), language: nil).map(\.text) == input)
}

/// Each caption is long enough to be sampled, and under 30 characters once its
/// "um" is out.
@Test func shortPortugueseBesideAnEnglishLineKeepsUm() {
    let input = [
        "Temos aqui um exemplo de um caso.",
        "É um modelo de um tipo de memória.",
        "Vamos ver um outro caso um dia.",
        "Subtitles by the Amara.org community",
    ]
    #expect(Hesitations.removed(from: paragraphs(input), language: nil).map(\.text) == input)
}

@Test func toldLanguageKeepsExistingBehavior() {
    #expect(Hesitations.removed(from: paragraphs(["Um."]), language: "en").isEmpty)
    let german = ["Euh, wir beginnen um neun Uhr."]
    #expect(Hesitations.removed(from: paragraphs(german), language: "de").map(\.text) == german)
}

@MainActor
@Test func exportingDetectedGermanTranscriptKeepsUmAndRemovesUnambiguousFillers() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    var entry = Entry(
        recording: folder.appending(path: "vorlesung.wav"), modelFile: ModelCatalog.voxtral.id,
        glossary: nil, skipsSilence: false, subtitles: false, language: "fr")
    entry.publish(
        [Segment(start: 0, end: 5, text: "Euh, wir beginnen um neun Uhr mit dem ersten Kapitel.")],
        partial: false)
    entry.state = .finished
    entry.removesHesitations = true
    let history = folder.appending(path: "History")
    try HistoryStore.write(entry, in: history)
    let model = AppModel(history: history, defaults: MemoryDefaults())

    let destination = folder.appending(path: "export.txt")
    model.setExport(.plainText, times: false, for: entry.id)
    model.export(entry.id, to: destination)
    let written = try String(contentsOf: destination, encoding: .utf8)
    #expect(
        written.trimmingCharacters(in: .whitespacesAndNewlines)
            == "Wir beginnen um neun Uhr mit dem ersten Kapitel.")
}
