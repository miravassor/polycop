// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Course glossaries: one term per line, saved as it is typed.
struct GlossaryEditor: View {
    /// The sheet's size, internal so tests can verify it fits inside a
    /// half-screen window (735 by 600 on a 1470 pt screen).
    static let sheetSize = CGSize(width: 700, height: 500)

    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @State private var selection: String?
    @State private var corrections: [CourseCorrection] = []
    @State private var text = ""
    /// The text as read, so that only what is typed here is written, never a
    /// copy older than a file edited in another application.
    @State private var loaded = ""
    @State private var count = 0
    @State private var exact = false
    @State private var problem: String?
    @State private var importing = false
    @State private var naming = false
    @State private var newName = ""
    @State private var confirmingDeletion = false
    @State private var findingTerms = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.block) {
            Text("Glossaries").font(.sheetTitle)
            if !model.unreadableGlossaries.isEmpty {
                Notice(
                    "Glossary files that cannot be read, left as they are: \(model.unreadableGlossaries.formatted(.list(type: .and)))",
                    .warning
                )
                .font(.callout)
                .frame(maxWidth: .infinity)
            }
            HStack(alignment: .top, spacing: Spacing.block) {
                glossaryList
                terms
            }
            if let problem {
                Notice(problem, .failure)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
            }
            Divider()
            HStack {
                Spacer()
                // No Return shortcut: Return starts the next term. Closing
                // even when the save fails: the model keeps the text, and the
                // library offers Retry Saving.
                Button("Done") {
                    save()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Use This Glossary") {
                    save()
                    model.glossaryName = selection
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection == nil)
            }
        }
        .padding(Spacing.sheet)
        .frame(width: Self.sheetSize.width, height: Self.sheetSize.height)
        .sheet(isPresented: $findingTerms) {
            TermFinder(attested: Set(Glossary.terms(in: text)), add: append)
        }
        .task(id: text) { await recount() }
        .onAppear {
            model.refreshGlossaries()
            select(model.glossaryName ?? model.glossaries.first?.name)
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let files):
                if let file = files.first { attempt { try select(model.importGlossary(file)) } }
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .confirmationDialog("Move this glossary to the Trash?", isPresented: $confirmingDeletion) {
            Button("Move to Trash", role: .destructive) { attempt { try delete() } }
        } message: {
            Text(selection ?? "")
        }
        .alert("New Glossary", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") {
                attempt { try select(model.createGlossary(named: newName)) }
                newName = ""
            }
            Button("Cancel", role: .cancel) { newName = "" }
        }
    }

    /// The glossaries, with the Mac's + and − at the foot of the list: + makes or
    /// imports one, − moves the selected one to the Trash. Show in Finder is in each
    /// glossary's menu.
    private var glossaryList: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(model.glossaries, selection: Binding(get: { selection }, set: { select($0) })) {
                glossary in
                Text(glossary.name)
                    .contextMenu {
                        Button("Show in Finder") { reveal(glossary.name) }
                        Divider()
                        Button("Move to Trash…") {
                            select(glossary.name)
                            confirmingDeletion = true
                        }
                    }
            }
            .listStyle(.plain)
            Divider()
            HStack(spacing: 0) {
                Menu {
                    Button("New Glossary…") { naming = true }
                    Button("Import…") { importing = true }
                } label: {
                    Label("Add Glossary", systemImage: "plus")
                        .labelStyle(.iconOnly)
                        .frame(width: 24, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Make a new glossary, or import a text file with one term per line")
                Divider().frame(height: 16)
                Button {
                    confirmingDeletion = true
                } label: {
                    Label("Move to Trash…", systemImage: "minus")
                        .labelStyle(.iconOnly)
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(selection == nil)
                .help("Remove the selected glossary")
            }
            .padding(4)
        }
        // + and − inside the list's edge, the Mac's convention.
        .editorBorder()
        .frame(width: 200)
    }

    @ViewBuilder
    private var terms: some View {
        if selection == nil {
            Text("Add a glossary with +, or import a text file with one term per line.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("One term per line: authors, concepts, words to spell as they are taught.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: typedText)
                    .font(.body)
                    .autocorrectionDisabled()
                    .editorBorder()
                    .accessibilityLabel("Glossary terms")
                if count > 0 {
                    counter
                }
                HStack(spacing: 8) {
                    Button("Find Terms in Documents…", systemImage: "doc.text.magnifyingglass") {
                        findingTerms = true
                    }
                    .buttonBorderShape(.capsule)
                    BetaBadge()
                }
                if !corrections.isEmpty { correctionList }
            }
            .task(id: selection) { reloadCorrections() }
        }
    }

    /// Replacements remembered from Replace All, applied to new transcripts.
    private var correctionList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Corrections Applied to New Transcripts").font(.headline)
            // Scrolls on its own, so a long list never squeezes the terms.
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(corrections, id: \.self) { correction in
                        HStack(spacing: 8) {
                            Text("\(correction.text) → \(correction.replacement)")
                                .textSelection(.enabled)
                            Spacer()
                            Button("Forget") {
                                guard let selection else { return }
                                model.forget(correction, forCourse: selection)
                                reloadCorrections()
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .frame(maxHeight: 110)
        }
    }

    private func reloadCorrections() {
        corrections = selection.map { model.courseCorrections(forCourse: $0) } ?? []
    }

    @ViewBuilder
    private var counter: some View {
        let over = count > Glossary.tokenBudget
        Group {
            if exact {
                Text("Whisper: \(count) of \(Glossary.tokenBudget) tokens")
            } else {
                Text("Whisper: about \(count) of \(Glossary.tokenBudget) tokens")
            }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(over ? .primary : .secondary)
        if over {
            Notice(
                "Whisper reads only the last \(Glossary.tokenBudget) tokens, so the first terms would be ignored. MOSS uses the terms as hotwords.",
                .warning
            )
            .font(.caption)
            .frame(maxWidth: .infinity)
        }
    }

    private func select(_ name: String?) {
        guard save() else { return }
        show(name)
        problem = nil
    }

    /// Saves each key, once the text view is done with it, since a save can
    /// replace its text. Not in an `onChange`: SwiftUI drops one that comes a
    /// few times in one frame, and the end of a burst of keys would not be saved.
    private var typedText: Binding<String> {
        Binding(
            get: { text },
            set: { typed in
                text = typed
                Task { save() }
            })
    }

    /// Reads the glossary from its file, and closes the editor on one that
    /// cannot be read: typing there would replace it.
    private func show(_ name: String?) {
        let glossary = name.flatMap { model.glossary(named: $0) }
        selection = glossary?.name
        loaded = glossary?.text ?? ""
        put(loaded)
    }

    /// Shows a text that was not typed in the editor. What there is to undo was
    /// typed in the text shown until now, and does not fit this one.
    private func put(_ new: String) {
        text = new
        undoManager?.removeAllActions()
    }

    @discardableResult
    private func save() -> Bool {
        guard let selection else { return true }
        do {
            let glossary = Glossary(name: selection, text: text)
            // With nothing to save, as when a changed file has just been shown
            // again, the reason given for it stays on screen.
            if try model.saveGlossary(glossary, loaded: loaded) { problem = nil }
            loaded = text
            return true
        } catch let error as GlossaryStore.ChangedElsewhere {
            show(selection)
            problem = error.localizedDescription
            return false
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    /// Keeps the order the finder gave: the terms it trusts most go last,
    /// where whisper.cpp reads them even when a glossary is too long.
    private func append(_ terms: [String]) {
        guard let merged = Self.appending(terms, to: text) else { return }
        put(merged)
        // Refused when the file has changed while the finder was open: the text
        // is then the file's, and the terms go in that one.
        if !save(), selection != nil { append(terms) }
    }

    /// Adds terms not already present (ignoring case) in the order given,
    /// returning `nil` when nothing is new so untouched text is not rewritten.
    /// Static so tests can check the rule directly.
    nonisolated static func appending(_ terms: [String], to text: String) -> String? {
        let existing = Glossary.terms(in: text)
        let known = Set(existing.map { $0.lowercased() })
        let added = terms.filter { !known.contains($0.lowercased()) }
        guard !added.isEmpty else { return nil }
        return (existing + added).joined(separator: "\n")
    }

    private func delete() throws {
        guard let selection else { return }
        try model.deleteGlossary(named: selection)
        self.selection = nil
        select(model.glossaries.first?.name)
    }

    /// Errors show here, where the user is looking, not under the sheet.
    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Counts what is actually sent: the sentence, not the raw list.
    private func recount() async {
        guard text.utf8.count <= GlossaryStore.largestImport,
            let prompt = Glossary(name: "", text: text).prompt(in: model.language)
        else {
            count = 0
            return
        }
        let result = await model.tokens(in: prompt)
        guard !Task.isCancelled else { return }
        count = result.count
        exact = result.exact
    }

    private func reveal(_ name: String) {
        NSWorkspace.shared.activateFileViewerSelecting([
            GlossaryStore.location(of: name, in: model.glossaryFolder)
        ])
    }
}

#Preview {
    // Isolated temporary folders and in-memory settings, never the user's library.
    let model: AppModel = {
        let folder = URL.temporaryDirectory.appending(path: "Polycop-GlossaryEditor-Preview")
        try? FileManager.default.removeItem(at: folder)
        let glossaries = folder.appending(path: "Glossaries")
        try? GlossaryStore.save(
            Glossary(
                name: "Philosophie",
                text: "Descartes\nPascal\nMontaigne\ndoute méthodique"),
            in: glossaries)
        try? GlossaryStore.save(
            Glossary(name: "Histoire", text: "Tocqueville\nBraudel\nMarc Bloch"),
            in: glossaries)
        return AppModel(
            history: folder.appending(path: "History"),
            glossaries: glossaries,
            models: folder.appending(path: "Models"),
            playbackCopies: folder.appending(path: "Copies"),
            defaults: MemoryDefaults())
    }()
    GlossaryEditor(model: model)
}
