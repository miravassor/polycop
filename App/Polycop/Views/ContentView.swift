// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ContentView: View {
    let model: AppModel
    /// What the sidebar has selected. Several rows can be selected with shift
    /// or command, to file or remove them together; one of them is also what
    /// the window shows, which is why the pane follows this.
    @State private var selection: Set<AppModel.Pane>
    @State private var removing: [Entry.ID] = []
    @State private var moving: [Entry.ID] = []
    @State private var destinationFolder: UUID?
    @State private var namingFolder = false
    @State private var renamedFolder: UUID?
    @State private var parentFolder: UUID?
    @State private var folderName = ""
    @State private var renamedEntry: Entry.ID?
    @State private var entryName = ""
    @State private var reverting: Entry.ID?
    @State private var tagging: [Entry.ID] = []
    @State private var importingTranscript = false

    private var layout: WindowLayout { model.layout }

    init(model: AppModel) {
        self.model = model
        _selection = State(initialValue: model.pane == .new ? [] : [model.pane])
    }

    /// The narrowest page: the player bar and the page margins around it. A
    /// window narrower than its sidebars folds the inspector first, then the
    /// library, so split screen can reach half of any display.
    static let pageMinimumWidth: CGFloat = PlayerBar.narrowest + 2 * Spacing.page
    /// The library shown or hidden, as the layout decides; what SwiftUI
    /// writes back changes nothing (`WindowLayout.isLibraryShown`).
    private var columns: Binding<NavigationSplitViewVisibility> {
        .constant(layout.isLibraryShown ? .automatic : .detailOnly)
    }
    /// The margin macOS 26 leaves outside the floating sidebar platter, which
    /// the inspector on the trailing edge does not have.
    static var libraryInset: CGFloat {
        if #available(macOS 26, *) { PlayerBar.foot } else { 0 }
    }
    /// The library's widths, up to the inspector's widest with the floating
    /// sidebar's leading margin included.
    static var libraryWidths: ClosedRange<CGFloat> {
        220...(EntryView.inspectorWidths.upperBound - libraryInset)
    }
    /// The inspector's ideal width with the floating sidebar's leading margin
    /// included, so that both side columns first take the same room from the
    /// window's edges and keep the middle page centred.
    static var idealLibraryWidth: CGFloat {
        EntryView.idealInspectorWidth - libraryInset
    }

    var body: some View {
        // For RedrawTests, in the test host only.
        let _ = Redraws.count(.window, in: model)
        applyingSheets(to: applyingDialogs(to: splitContent))
            .modifier(UpdateSheetPresenter())
            .minimumSize(width: Self.pageMinimumWidth, height: 600)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                layout.windowWidth = Double($0)
            }
            .disabled(model.isShuttingDown)
            .dropDestination(for: URL.self) { urls, _ in
                guard !model.isShuttingDown else { return false }
                model.transcribe(urls)
                return !urls.isEmpty
            }
    }

    private var splitContent: some View {
        Group {
            // Nothing until the window's width is known, which its first
            // layout tells: a split view drawn before would open the inspector
            // of a window too narrow for it, over the page, until its next
            // update. SwiftUI draws the library on a split view's first frame
            // whatever it is told, within the room the page leaves it.
            if layout.hasMeasuredWindow {
                splitView
            } else {
                Color.clear
            }
        }
        .modifier(PublishesWindowWithoutSheet(layout: layout))
        .onChange(of: selection) { _, chosen in
            // Several rows are a selection to act on, not a page to show, so
            // the window only follows a single one.
            guard chosen.count == 1, let only = chosen.first, only != model.pane else { return }
            model.pane = only
        }
        .onChange(of: model.pane) { _, pane in
            let expected: Set<AppModel.Pane> = pane == .new ? [] : [pane]
            guard selection != expected else { return }
            selection = expected
        }
        .task(id: model.newTranscriptionRequest) {
            guard model.newTranscriptionRequest != nil else { return }
            model.newTranscriptionRequest = nil
            selection.removeAll()
            model.pane = .new
        }
        .background { PictureInPictureSource(model: model) }
        .task(id: model.folderRequest) {
            guard let request = model.folderRequest else { return }
            model.folderRequest = nil
            switch request {
            case .new(let parent):
                startNewFolder(in: parent)
            case .rename(let id):
                if let folder = model.folder(id) { startRenameFolder(folder) }
            }
        }
        .task(id: model.transcriptImportRequest) {
            guard model.transcriptImportRequest != nil else { return }
            model.transcriptImportRequest = nil
            importingTranscript = true
        }
        .sheet(isPresented: $importingTranscript) { TranscriptImportView(model: model) }
        .alert(folderAlertTitle, isPresented: $namingFolder) {
            TextField("Folder name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button(renamedFolder == nil ? "Create" : "Rename") {
                attempt {
                    if let renamedFolder {
                        try model.renameFolder(renamedFolder, to: folderName)
                    } else {
                        let created = try model.createFolder(named: folderName, in: parentFolder)
                        model.revealFolder(created)
                    }
                }
            }
            .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Folders organize your library. Audio files stay where they are.")
        }
        .modifier(RenameAlert(renamed: $renamedEntry, name: $entryName, model: model))
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: columns) {
            LibrarySidebar(
                model: model,
                selection: $selection,
                removing: $removing,
                moving: $moving,
                destinationFolder: $destinationFolder,
                tagging: $tagging,
                renamedEntry: $renamedEntry,
                entryName: $entryName,
                reverting: $reverting
            )
            // Inside the column's width: outside it, the toolbar's modifiers
            // leave the library at the split view's own narrowest width.
            .modifier(LibraryToggle(layout: layout))
            .modifier(LibraryColumn(layout: layout))
        } detail: {
            Group {
                if selectedEntryCount > 1 {
                    SelectionView(
                        model: model, selection: selection,
                        move: { ids in
                            destinationFolder = nil
                            moving = ids
                        },
                        remove: { removing = $0 },
                        tag: { tagging = $0 }
                    )
                    .libraryWarnings(model)
                } else if let page = UnavailableRecordPage(model: model) {
                    page.libraryWarnings(model)
                } else if case .entry(let id) = model.pane {
                    EntryView(model: model, id: id)
                        .id(id)
                } else {
                    NewTranscriptionView(model: model)
                }
            }
            // The detail column asks for a minimum of its own: the player
            // under the text, and the page's margins.
            .minimumSize(width: Self.pageMinimumWidth, height: 450)
        }
    }

    private func applyingDialogs(to content: some View) -> some View {
        content
            .confirmationDialog(
                removing.count > 1
                    ? "Remove \(removing.count) transcripts from the library?"
                    : "Remove this transcript from the library?",
                isPresented: Binding(
                    get: { !removing.isEmpty }, set: { if !$0 { removing = [] } }
                )
            ) {
                Button(
                    removing.count > 1 ? "Remove Transcripts" : "Remove Transcript",
                    role: .destructive
                ) {
                    model.removeEntries(removing)
                    removing = []
                }
            } message: {
                Text(
                    removing.count > 1
                        ? "They move to Recently Deleted, with their corrections, for 30 days. Audio files and exports are kept."
                        : "It moves to Recently Deleted, with its corrections, for 30 days. Audio files and exports are kept."
                )
            }
            .confirmationDialog(
                "Throw away every correction of this transcript?",
                isPresented: Binding(get: { reverting != nil }, set: { if !$0 { reverting = nil } })
            ) {
                Button("Revert to Original", role: .destructive) {
                    if let reverting { model.revert(reverting) }
                    reverting = nil
                }
            } message: {
                Text(
                    "The text goes back to what the engine wrote. Files already exported stay as they are, and a correction can be stepped back one at a time instead."
                )
            }
    }

    private func applyingSheets(to content: some View) -> some View {
        content
            .sheet(
                isPresented: Binding(get: { !moving.isEmpty }, set: { if !$0 { moving = [] } })
            ) {
                MoveTranscriptsSheet(
                    model: model, moving: $moving, destinationFolder: $destinationFolder,
                    opened: {
                        if let folder = $0 {
                            model.revealFolder(folder)
                        } else {
                            layout.showsUnfiled = true
                        }
                    })
            }
            .sheet(
                isPresented: Binding(get: { !tagging.isEmpty }, set: { if !$0 { tagging = [] } })
            ) {
                NewTagSheet(model: model, targets: $tagging)
            }
    }

    private var folderAlertTitle: LocalizedStringKey {
        if renamedFolder != nil { return "Rename folder" }
        return parentFolder == nil ? "New folder" : "New subfolder"
    }
}

// Folder actions and selection helpers.
extension ContentView {
    private func startNewFolder(in parent: UUID?) {
        renamedFolder = nil
        parentFolder = parent
        folderName = ""
        namingFolder = true
    }

    private func startRenameFolder(_ folder: TranscriptFolder) {
        renamedFolder = folder.id
        parentFolder = folder.parentID
        folderName = folder.name
        namingFolder = true
    }

    /// The transcripts selected in the sidebar, counted without reading the
    /// library so edits do not redraw the window root.
    private var selectedEntryCount: Int {
        selection.reduce(0) { count, pane in
            if case .entry = pane { count + 1 } else { count }
        }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { model.report(error) }
    }
}

#Preview {
    // An empty library and glossaries of its own, never the user's.
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    ContentView(
        model: AppModel(
            history: folder.appending(path: "History"),
            glossaries: folder.appending(path: "Glossaries")))
}
