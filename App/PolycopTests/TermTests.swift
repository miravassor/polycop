// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreText
import Foundation
import SwiftUI
import Testing

@testable import Polycop

// Synthetic pages in the shape of French course material; no real lecture
// document is used, since the rules under test do not depend on one.

private let slide = """
    Le cours porte sur la psychanalyse. Jean Oury a fondé la clinique de La Borde.
    On lit Freud pour la première topique, et Piaget pour la période sensorimotrice.
    Les échelles utilisées sont le DSM-5 et la WAIS-IV.
    """

@Test func keepsNamesAndAcronymsAndRefusesOrdinaryWords() async {
    let terms = await Terms.candidates(in: [slide])

    #expect(terms.contains("Jean Oury"))
    #expect(terms.contains("Freud"))
    #expect(terms.contains("Piaget"))
    #expect(terms.contains("DSM-5"))
    #expect(terms.contains("WAIS-IV"))
    // Capitalised because the sentence opens, or because it is furniture.
    #expect(!terms.contains("Le"))
    #expect(!terms.contains("Les"))
    #expect(!terms.contains("Cours"))
}

@Test func refusesALoneWordCapitalisedOnlyBecauseItOpensASentence() async {
    let once = await Terms.candidates(in: ["Zorglub commence la phrase. On lit Wallon ensuite."])
    let twice = await Terms.candidates(in: ["Zorglub ouvre la phrase.", "Zorglub encore."])

    #expect(once.contains("Wallon"))
    #expect(!once.contains("Zorglub"))
    // Another page carrying it is support enough.
    #expect(twice.contains("Zorglub"))
}

@Test func believesALoneNameThePageRepeats() async {
    let bullets = "• Freud, première topique\n• Freud, seconde topique\n• Wallon"

    let terms = await Terms.candidates(in: [bullets])

    #expect(terms.contains("Freud"))
    // Named once, at the head of a bullet, where any word would be capitalised.
    #expect(!terms.contains("Wallon"))
}

@Test func dropsWhatEveryPageCarries() async {
    let pages = (1...6).map { "Université du Val, licence de psychologie\nGibello, page \($0)" }

    let terms = await Terms.candidates(in: pages)

    #expect(!terms.contains("Gibello"))
}

@Test func readsAcronymsOfAShoutingPageOnlyWhenMarkedOrAlreadyKnown() async {
    let page = "PSYCHOLOGIE DU DEVELOPPEMENT: LE MODELE DE GIBELLO, CIM-11, TSA"

    let plain = await Terms.candidates(in: [page])
    let known = await Terms.candidates(in: [page], attested: ["TSA"])

    #expect(plain.contains("CIM-11"))
    #expect(!plain.contains("TSA"))
    #expect(known.contains("TSA"))
}

@Test func keepsOneFormOfATermAndRanksTheStrongestLast() async {
    let pages = [
        "On lit Jean Piaget, puis Jean Piaget encore.",
        "Le stade décrit par Jean Piaget suit Wallon.",
    ]

    let terms = await Terms.candidates(in: pages)

    #expect(terms.contains("Jean Piaget"))
    #expect(!terms.contains("Piaget"))
    // whisper.cpp keeps the end of a prompt, so the most frequent term is last.
    #expect(terms.last == "Jean Piaget")
}

@Test func stopsAtThePromptBudget() async throws {
    let page = (1...400).map { "Le terme Xylo\($0) Machin\($0) est cité." }.joined(separator: " ")

    let terms = await Terms.candidates(in: [page], budget: 200)
    let candidate = Glossary(name: "", text: terms.joined(separator: "\n")).prompt()
    let prompt = try #require(candidate)

    #expect(!terms.isEmpty)
    #expect(Glossary.estimatedTokens(of: prompt) <= 200)
}

@Test func readsTheTextOfEveryPageOfAPDF() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "diapos.pdf")
    try write(["Jean Oury et la psychothérapie", "Le DSM-5 est cité"], to: file)

    let pages = try await Documents.pages(of: file)

    #expect(pages.count == 2)
    #expect(pages.first?.contains("Oury") == true)
}

@Test func readsARichTextFileAndRefusesWhatItCannotOpen() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let rich = folder.appending(path: "notes.rtf")
    let text = NSAttributedString(string: "Jean Oury, DSM-5")
    try text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:])?
        .write(to: rich)
    let sound = folder.appending(path: "cours.wav")
    try Data([0, 1, 2]).write(to: sound)

    #expect(try await Documents.pages(of: rich).first?.contains("Oury") == true)
    await #expect(throws: DocumentError.self) { _ = try await Documents.pages(of: sound) }
}

@Test func cutsAPagelessDocumentIntoBlocks() {
    let text = (1...90).map { "ligne \($0)" }.joined(separator: "\n")

    #expect(Documents.blocks(of: text, lines: 40).count == 3)
    #expect(Documents.blocks(of: "\n\n").isEmpty)
}

/// A PDF of one line per page, as CoreGraphics writes it.
private func write(_ pages: [String], to file: URL) throws {
    var box = CGRect(x: 0, y: 0, width: 400, height: 200)
    guard let context = CGContext(file as CFURL, mediaBox: &box, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    for page in pages {
        context.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: page,
                attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 12, nil)]
            ))
        context.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(line, context)
        context.endPDFPage()
    }
    context.closePDF()
}

@Test func namesAcrossSentencesAreNotJoined() async {
    let found = await Terms.candidates(in: [
        "Nous étudions Freud. Piaget intervient.",
        "Nous lisons Piaget. Freud répond.",
    ])
    #expect(found.contains("Freud"))
    #expect(found.contains("Piaget"))
    #expect(!found.contains("Freud Piaget"))
    #expect(!found.contains("Piaget Freud"))
}

/// Names beyond Latin-1, and names joined to an elided word, are names too.
@Test func readsNamesWithŒAndAfterAnElision() async {
    let page = "Freud décrit le complexe d’Œdipe chez l'enfant, que reprend Mélanie Klein."
    let decomposed = "La théorie de Re\u{301}ne\u{301} Spitz."

    let terms = await Terms.candidates(in: [page, decomposed])

    #expect(terms.contains("Œdipe"))
    #expect(!terms.contains("d’Œdipe"))
    #expect(terms.contains("Mélanie Klein"))
    #expect(terms.contains("Réné Spitz"))
}

/// A document with thousands of names stops at the budget, keeping one form
/// of each.
@Test func manyCandidatesStillStopAtTheBudget() async throws {
    let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
    func letters(_ number: Int) -> String {
        var number = number
        var word = ""
        repeat {
            word.append(alphabet[number % 26])
            number /= 26
        } while number > 0
        return word
    }
    let names = (0..<3000).map { "Nom\(letters($0)) Prénom\(letters($0))" }
    let page = names.map { "On lit \($0) ici." }.joined(separator: " ")

    let terms = await Terms.candidates(in: [page])
    let prompt = try #require(Glossary(name: "", text: terms.joined(separator: "\n")).prompt())

    #expect(!terms.isEmpty)
    #expect(Glossary.estimatedTokens(of: prompt) <= 200)
}

/// A pasted paragraph or a line of symbols would hold whisper.cpp's tokenizer
/// for minutes, so it stays out of the prompt.
@Test func aLineTooLongForATermStaysOutOfThePrompt() {
    let pasted = String(repeating: "─", count: 5_000)
    let glossary = Glossary(name: "", text: "Descartes\n\(pasted)\nPascal")
    #expect(glossary.prompt() == "Ce cours porte sur Descartes, Pascal.")
}

/// Through the text view, as a paste does, and without touching the pasteboard.
@MainActor
@Test func refusesPastedTextTooLargeToDraw() async throws {
    func textViews(in view: NSView) -> [NSTextView] {
        (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(textViews)
    }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 550),
        styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let host = NSHostingView(rootView: TermFinder(attested: [], add: { _ in }))
    window.contentView = host
    var box: NSTextView?
    for _ in 0..<500 where box == nil {
        box = textViews(in: host).first
        try await Task.sleep(for: .milliseconds(10))
    }
    let pasted = try #require(box)

    pasted.insertText(
        String(repeating: "mot ", count: Documents.largestText / 4 + 1),
        replacementRange: NSRange(location: 0, length: 0))

    for _ in 0..<500 where !pasted.string.isEmpty {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(pasted.string.isEmpty)
}

/// Hosts `TermFinder` in a transparent window of its own size, with the text
/// views of the pasted text and of the found terms.
@MainActor
private func withTermFinder(
    add: @escaping ([String]) -> Void = { _ in },
    _ body: (NSWindow, _ pasted: NSTextView, _ found: NSTextView) async throws -> Void
) async throws {
    func textViews(in view: NSView) -> [NSTextView] {
        (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(textViews)
    }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 550),
        styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    defer { window.close() }
    let host = NSHostingView(rootView: TermFinder(attested: [], add: add))
    window.contentView = host
    window.orderFront(nil)
    for _ in 0..<500 where textViews(in: host).count < 2 {
        try await Task.sleep(for: .milliseconds(10))
    }
    let views = textViews(in: host)
    try #require(views.count == 2)
    await turns(3)
    try await body(window, views[0], views[1])
}

/// A click where the finder draws a button, sent to its window alone: these
/// buttons are no views of their own.
@MainActor
private func click(_ point: NSPoint, in window: NSWindow) async throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0)
        window.sendEvent(try #require(event))
        await turns(2)
    }
}

/// The two buttons at the foot of the finder.
private let findButton = NSPoint(x: 70, y: 36)
private let addButton = NSPoint(x: 556, y: 36)

/// A term typed in Terms Found then undone is not added to the glossary.
@MainActor
@Test func whatIsUndoneInTermsFoundIsNotAdded() async throws {
    var added: [String] = []
    try await withTermFinder(add: { added = $0 }) { window, _, found in
        found.insertText("Descartes", replacementRange: NSRange(location: 0, length: 0))
        await turns(3)
        // What follows is the one thing to undo: keys sent by a test share a group.
        found.breakUndoCoalescing()
        found.undoManager?.removeAllActions()
        found.insertText("\nSpinoza", replacementRange: NSRange(location: 9, length: 0))
        await turns(3)
        try #require(found.undoManager).undo()
        try #require(found.string == "Descartes")
        await turns(3)

        try await click(addButton, in: window)

        for _ in 0..<500 where added.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(added == ["Descartes"])
    }
}

/// The list of found terms is as tall as its lines once a search fills it, and
/// the form scrolls, also beside a scroll bar that takes width.
@MainActor
@Test func theFoundTermsListGrowsWithItsLines() async throws {
    let letters = "BDFGHJKLMN"
    // With a digit, each is a term even on a page that is all capitals.
    let acronyms = letters.flatMap { first in "QRSTV".map { "X\(first)\($0)-1" } }
    try await withTermFinder { window, pasted, found in
        let shown = try #require(found.enclosingScrollView)
        shown.scrollerStyle = .legacy
        let empty = shown.frame.height
        pasted.insertText(
            "On lit \(acronyms.joined(separator: ", ")) ensuite.",
            replacementRange: NSRange(location: 0, length: 0))
        await turns(3)

        try await click(findButton, in: window)

        for _ in 0..<500 where found.string.isEmpty || shown.frame.height < 2 * empty {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(found.string.components(separatedBy: "\n").count > 20)
        #expect(shown.frame.height >= 2 * empty)
    }
}

/// Requested size leaves room for the toolbar and sheet margin inside a
/// half-screen window (735 by 600 on a 1470 pt screen); actual nested-sheet
/// fit over GlossaryEditor is checked on captures.
@MainActor
@Test func termFinderRequestedSizeFitsInsideAHalfScreenWindow() {
    let size = NSHostingController(rootView: TermFinder(attested: [], add: { _ in }))
        .sizeThatFits(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))

    #expect(size.width > 0 && size.width <= 735)
    #expect(size.height > 0 && size.height <= 560)
}
