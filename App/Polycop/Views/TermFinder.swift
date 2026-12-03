// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Builds a glossary from course material.
///
/// Files are read only here; their text is scanned for names and acronyms,
/// then discarded. Only the terms the user keeps are added to the glossary,
/// and the source material never enters the app's own folders.
struct TermFinder: View {
    /// Terms already written by hand, believed even on a page in capitals.
    let attested: Set<String>
    let add: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var pasted = ""
    @State private var found = ""
    @State private var choosing = false
    @State private var searching = false
    @State private var search: Task<Void, Never>?
    @State private var problem: String?
    @State private var foundNothing = false

    private var terms: [String] { Glossary.terms(in: found) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Find Terms in Documents").font(.sheetTitle)
                Text("BETA")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            .padding([.horizontal, .top], Spacing.sheet)
            Form {
                documents
                Section("Or Paste Text") {
                    TextEditor(text: $pasted)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(height: 44)
                        .accessibilityLabel("Text to read")
                        // Refused as it arrives: a text view holding this much
                        // freezes the window as it draws.
                        .onChange(of: pasted) { before, text in
                            guard text.utf8.count > Documents.largestText else { return }
                            pasted = before
                            problem = DocumentError.pastedTextTooLarge.localizedDescription
                        }
                }
                results
            }
            .formStyle(.grouped)
            HStack(spacing: 12) {
                Button("Find Terms", systemImage: "magnifyingglass") { find() }
                    .disabled(searching || (files.isEmpty && pasted.isEmpty))
                if searching { ProgressView().controlSize(.small) }
                if let problem {
                    Notice(problem, .failure)
                        .font(.callout)
                        .lineLimit(2)
                } else if foundNothing {
                    Notice("No names or specialist terms were found.", .warning)
                        .font(.callout)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add to Glossary") {
                    add(terms)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(terms.isEmpty || searching)
            }
            .padding(Spacing.sheet)
        }
        .onDisappear { search?.cancel() }
        // Fits inside a half-screen window (735 by 600 on a 1470 pt screen),
        // clear of the toolbar and foot while showing all three sections
        // without initial scrolling.
        .frame(width: 640, height: 550)
        .fileImporter(
            isPresented: $choosing, allowedContentTypes: Documents.readable,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let chosen):
                // Read at once: choosing documents is asking for their terms.
                files += chosen.filter { !files.contains($0) }
                find()
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    /// The chosen documents, with Add on the section header.
    private var documents: some View {
        Section {
            if files.isEmpty {
                Text("Slides, a syllabus or your notes: PDF, Word, RTF, Markdown or plain text.")
                    .foregroundStyle(.secondary)
            }
            ForEach(files, id: \.self) { file in
                HStack(spacing: 8) {
                    Label(file.lastPathComponent, systemImage: "doc.text")
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button {
                        files.removeAll { $0 == file }
                    } label: {
                        Label(
                            "Remove \(file.lastPathComponent)", systemImage: "xmark.circle.fill"
                        )
                        .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove \(file.lastPathComponent)")
                }
            }
        } header: {
            HStack {
                Text("Documents")
                Spacer()
                Button("Add…", systemImage: "plus") { choosing = true }
                    .buttonBorderShape(.capsule)
                    .disabled(searching)
            }
        } footer: {
            Text("Read for their words only; nothing is copied into Polycop.")
        }
    }

    private var results: some View {
        Section {
            TextEditor(text: $found)
                .font(.body)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .frame(minHeight: 100)
                .accessibilityLabel("Terms found")
        } header: {
            HStack {
                Text("Terms Found")
                Spacer()
                if !terms.isEmpty {
                    Text("\(terms.count)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(
                "Remove what the lecturer will not say. The last lines weigh most: the model reads the end of a glossary."
            )
        }
    }

    private func find() {
        search?.cancel()
        searching = true
        problem = nil
        foundNothing = false
        let chosen = files
        let text = pasted
        search = Task {
            // A search replaced by another leaves the spinner to it.
            defer { if !Task.isCancelled { searching = false } }
            do {
                var pages: [String] = []
                var bytes = text.utf8.count
                for file in chosen {
                    try Task.checkCancellation()
                    let read = try await Documents.pages(of: file)
                    bytes += read.reduce(0) { $0 + $1.utf8.count }
                    guard bytes <= Documents.largestText else { throw DocumentError.tooLarge(file) }
                    pages += read
                }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pages += Documents.blocks(of: text)
                }
                let candidates = await Terms.candidates(in: pages, attested: attested)
                try Task.checkCancellation()
                found = candidates.joined(separator: "\n")
                foundNothing = candidates.isEmpty
            } catch is CancellationError {
                return
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

#Preview {
    TermFinder(attested: ["Jean Oury", "DSM-5"], add: { _ in })
}
