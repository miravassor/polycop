// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// Choosing, downloading and removing transcription models, in their own sheet.
struct ModelManagerView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    private enum Removal {
        case catalogue(Model)
        case imported(ModelStore.Imported)
    }

    @State private var removing: Removal?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Models").font(.sheetTitle)
                .padding([.horizontal, .top], Spacing.sheet)
            Form {
                ForEach(Engine.allCases, id: \.self) { engine($0) }
                imported
            }
            .formStyle(.grouped)
            if let failure = model.modelsFailure {
                Notice(failure, .failure)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Spacing.sheet)
                    .padding(.top, Spacing.block)
            }
            HStack {
                Button("Import Downloaded Model…") { importing = true }
                    .disabled(model.stage.isBusy)
                    .help(
                        "Only unchanged catalog models are accepted; their SHA-256 is verified before use."
                    )
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Spacing.sheet)
        }
        .frame(width: 620, height: 550)
        .confirmationDialog("Delete this model?", item: $removing) { removal in
            Button("Delete Model", role: .destructive) {
                switch removal {
                case .catalogue(let item): model.delete(item)
                case .imported(let item): model.delete(item)
                }
            }
        } message: { _ in
            Text(
                "Existing transcripts are kept. You will need to download or import the model again to use it."
            )
        }
        // ModelStore.install identifies weights by size and SHA-256 regardless
        // of extension, so .data keeps renamed or extensionless files selectable.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let file): model.importModel(file)
            case .failure(let error): model.modelsFailure = error.localizedDescription
            }
        }
    }

    /// An engine's models, with who made it on the title line and what it
    /// can do under them.
    private func engine(_ engine: Engine) -> some View {
        Section {
            ForEach(ModelCatalog.all.filter { $0.engine == engine }) { row($0) }
            if engine == .qwen { aligner }
        } header: {
            HStack {
                Text(engine.name)
                Spacer()
                Text(engine.developer).foregroundStyle(.secondary).fontWeight(.regular)
            }
        } footer: {
            Text(LocalizedStringKey(engine.features(aligned: model.canAlignQwen)))
                .help(LocalizedStringKey(Engine.wordTimings))
        }
    }

    /// A model: its name, what it is good at, its size and licence, and what
    /// can be done with it at the trailing edge.
    @ViewBuilder private func row(_ item: Model) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if model.installed.contains(item.id) {
                    if model.selected == item.id {
                        Label("In Use", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.tint)
                    } else {
                        Button("Use") { model.selected = item.id }
                    }
                    Menu {
                        Button("Delete…", role: .destructive) { removing = .catalogue(item) }
                            .disabled(model.stage.isBusy || model.isNeeded(item.id))
                    } label: {
                        Label("Model Actions", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Perform tasks with this model")
                } else if model.downloadingModel?.id != item.id {
                    Button("Download and Use") {
                        model.selected = item.id
                        model.download(item)
                    }
                    .disabled(model.stage.isBusy)
                }
            }
        } label: {
            Text(item.name)
            Text(LocalizedStringKey(item.detail))
            Text(
                "\(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) · \(item.license) license"
            )
        }
        if model.downloadingModel?.id == item.id { ModelTransferStatus(model: model) }
    }

    /// Models imported by hand, which the catalogue does not vouch for.
    @ViewBuilder private var imported: some View {
        if !model.imported.isEmpty {
            Section("Imported") {
                ForEach(model.imported) { item in
                    LabeledContent {
                        Button("Delete…", role: .destructive) { removing = .imported(item) }
                            .disabled(model.stage.isBusy)
                    } label: {
                        Text(item.name)
                        Text(
                            "Unverified · \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))"
                        )
                    }
                }
            }
        }
    }

    /// Qwen's optional aligner: not a model to transcribe with, so it has a
    /// download and a delete, and no Use.
    @ViewBuilder private var aligner: some View {
        let item = ModelCatalog.qwenAligner
        LabeledContent {
            if model.alignerInstalled {
                Button("Delete…", role: .destructive) { removing = .catalogue(item) }
                    .disabled(model.stage.isBusy)
            } else if model.downloadingModel?.id != item.id {
                Button("Download") { model.download(item) }
                    .disabled(model.stage.isBusy)
            }
        } label: {
            Text(item.name)
            Text("Optional. \(item.detail).")
            Text(
                "\(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) · \(item.license) license"
            )
        }
        if model.downloadingModel?.id == item.id { ModelTransferStatus(model: model) }
    }
}

#Preview {
    // Empty folders and settings of its own, never the user's.
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    ModelManagerView(
        model: AppModel(
            history: folder.appending(path: "History"),
            glossaries: folder.appending(path: "Glossaries"),
            models: folder.appending(path: "Models"),
            playbackCopies: folder.appending(path: "Replay"),
            defaults: MemoryDefaults()))
}
