// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Beside the text, in the system's inspector: the picture of a video, then a
/// grouped form with the export, the warnings about the text, and the settings
/// the transcript was made with. Each section folds.
struct EntryInspector: View {
    let model: AppModel
    let entry: Entry
    let findings: Entry.Findings
    let canRebuild: Bool
    let isRunning: Bool
    let engine: Engine?
    /// The size of the recording's picture, nil for sound alone.
    @State private var picture: CGSize?
    /// Where the recording is, found once rather than at each redraw.
    @State private var source: URL?
    @State private var height: CGFloat?
    /// How much of the inspector's height the picture may take, to leave the
    /// settings room at the smallest window, an upright video included.
    private static let pictureShare = 0.55

    var body: some View {
        // For RedrawTests, in the test host only.
        let _ = Redraws.count(.inspector, in: model)
        VStack(spacing: 0) {
            if let picture, let source {
                VideoSection(
                    model: model, id: entry.id, source: source, picture: picture,
                    resume: entry.playbackPosition ?? 0,
                    tallest: height.map { $0 * Self.pictureShare })
            }
            Form {
                EntryExportSection(model: model, entry: entry, isRunning: isRunning)
                WarningsSection(
                    checks: TextChecks(
                        entry: entry, findings: findings, canRebuild: canRebuild, model: model,
                        isRunning: isRunning, engine: engine
                    ).all,
                    reading: model.reading)
                EntryDetails(entry: entry, reading: model.reading)
            }
            .formStyle(.grouped)
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = $0
        }
        .task(id: entry.recording) {
            let recording = model.recording(of: entry)
            source = recording
            picture = await Player.pictureSize(of: recording)
            // The picture shows where the reader left off, before playing.
            if picture != nil { model.player.prepare(recording, at: entry.playbackPosition ?? 0) }
        }
    }
}

/// An inspector's width, the same on every page: it starts where the reader
/// left it, since each page has an inspector of its own.
struct InspectorColumn: ViewModifier {
    let layout: WindowLayout

    private var maxWidth: CGFloat {
        layout.isResettingSize ? EntryView.idealInspectorWidth : layout.maxInspectorColumnWidth
    }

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
