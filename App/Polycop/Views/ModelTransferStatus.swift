// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The current model download or check, shown wherever a transfer can start:
/// what runs and how far, with its way to stop, over the progress bar.
struct ModelTransferStatus: View {
    let model: AppModel

    private var progress: Double? {
        if case .downloading(let progress) = model.stage { progress } else { nil }
    }

    var body: some View {
        if model.stage == .stopping {
            Text("Stopping…").foregroundStyle(.secondary)
        } else if model.stage == .loading || progress != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label {
                        Text(model.stage == .loading ? "Checking the model" : "Downloading")
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    }
                    Spacer()
                    if let progress {
                        Text(progress.formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        model.cancel()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Cancel")
                    .help("Cancel")
                }
                if let progress {
                    ProgressView(value: progress).accessibilityLabel("Model download")
                } else {
                    ProgressView().progressViewStyle(.linear).accessibilityLabel("Model check")
                }
            }
        }
    }
}
