// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Beside the text, in the system's inspector: the picture of a video, then a
/// grouped form with the export, the warnings about the text, and the settings
/// the transcript was made with. Each section folds.
struct EntryInspector: View {
    let model: AppModel
    let facts: Facts
    /// The size of the recording's picture, nil for sound alone.
    @State private var picture: CGSize?
    /// Where the recording is, found once rather than at each redraw.
    @State private var source: URL?
    @State private var height: CGFloat?
    /// How much of the inspector's height the picture may take, to leave the
    /// settings room at the smallest window, an upright video included.
    private static let pictureShare = 0.55

    /// What the inspector shows of the transcript, which a correction typed in
    /// the text leaves as it is.
    struct Facts: Equatable {
        var id: Entry.ID
        var recording: URL
        var resume: TimeInterval
        var export: EntryExportSection.Facts
        var checks: TextChecks.Facts
        var details: EntryDetails.Facts
    }

    var body: some View {
        // For RedrawTests, in the test host only.
        let _ = Redraws.count(.inspector, in: model)
        VStack(spacing: 0) {
            if let picture, let source {
                VideoSection(
                    model: model, id: facts.id, source: source, picture: picture,
                    resume: facts.resume,
                    tallest: height.map { $0 * Self.pictureShare })
            }
            Form {
                EntryExportSection(model: model, facts: facts.export)
                WarningsSection(
                    checks: TextChecks(facts: facts.checks, model: model).all,
                    reading: model.reading)
                EntryDetails(facts: facts.details, reading: model.reading)
            }
            .formStyle(.grouped)
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = $0
        }
        .task(id: facts.recording) {
            guard let entry = model.entry(facts.id) else { return }
            let recording = model.recording(of: entry)
            let size = await Player.pictureSize(of: recording)
            // SwiftUI cancels this task when the page moves to another recording
            // or closes, some time after the model has: the model checks the
            // page again before opening the player.
            guard !Task.isCancelled else { return }
            source = recording
            picture = size
            // The picture shows where the reader left off, before playing.
            if size != nil { model.prepare(recording, of: facts.id, at: facts.resume) }
        }
    }
}

extension EntryInspector.Facts {
    init(
        entry: Entry, findings: Entry.Findings, textGaps: [ClosedRange<TimeInterval>],
        canRebuild: Bool, lastExport: URL?, model: AppModel
    ) {
        let isRunning = model.busyEntry == entry.id
        self.init(
            id: entry.id,
            recording: entry.recording,
            resume: entry.playbackPosition ?? 0,
            export: EntryExportSection.Facts(
                entry: entry, isRunning: isRunning, lastExport: lastExport),
            checks: TextChecks.Facts(
                entry: entry, findings: findings, textGaps: textGaps, canRebuild: canRebuild,
                isRunning: isRunning, model: model),
            details: EntryDetails.Facts(entry))
    }
}

/// An inspector's width, the same on every page: it starts where the reader
/// left it, since each page has an inspector of its own.
struct InspectorColumn: ViewModifier {
    let layout: WindowLayout

    private var maxWidth: CGFloat { layout.maxInspectorColumnWidth }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                layout.recordInspectorWidth($0)
            }
            .inspectorColumnWidth(
                min: EntryView.inspectorWidths.lowerBound,
                ideal: min(CGFloat(layout.inspectorWidth), maxWidth),
                max: maxWidth
            )
            // Dragged past its minimum, its divider would shut it behind the
            // layout, which SwiftUI would not open again: only its button and
            // command hide it.
            .interactiveDismissDisabled()
    }
}
