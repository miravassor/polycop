// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Quiet update banner at the top of pages without running text, sharing
/// `Banner` with library warnings.
struct UpdateNoticeBanner: View {
    @Environment(Updater.self) private var updater: Updater?

    var body: some View {
        if let updater {
            if updater.asksToEnableAutomaticChecks {
                Banner(
                    "Check for updates automatically?",
                    text: "Asks GitHub once a day whether a newer version is out.",
                    symbol: "arrow.down.circle",
                    tint: .accentColor
                ) {
                    Button("Don't Check") { updater.allowAutomaticChecks(false) }
                    Button("Check Automatically") { updater.allowAutomaticChecks(true) }
                }
            } else if updater.showsAvailableNotice, let notice = UpdateNoticeContent(updater) {
                Banner(
                    LocalizedStringKey(notice.title),
                    symbol: "arrow.down.circle",
                    tint: .accentColor
                ) {
                    notice.buttons(with: updater)
                }
            }
        }
    }
}

/// Quiet update capsule above a transcript, matching the page's other notices
/// so the text keeps its place.
struct UpdateNoticeCapsule: View {
    @Environment(Updater.self) private var updater: Updater?

    var body: some View {
        if let updater {
            if updater.asksToEnableAutomaticChecks {
                HStack(spacing: 12) {
                    Label("Check for updates automatically?", systemImage: "arrow.down.circle")
                        .notice(.accentColor)
                        .help("Asks GitHub once a day whether a newer version is out.")
                    Button("Don't Check") { updater.allowAutomaticChecks(false) }
                    Button("Check Automatically") { updater.allowAutomaticChecks(true) }
                }
                .statusCapsule()
            } else if updater.showsAvailableNotice, let notice = UpdateNoticeContent(updater) {
                HStack(spacing: 12) {
                    Label(notice.title, systemImage: "arrow.down.circle")
                        .notice(.accentColor)
                    notice.buttons(with: updater)
                }
                .statusCapsule()
            }
        }
    }
}

private struct UpdateNoticeContent {
    let title: String
    let actionTitle: String
    let isReady: Bool

    @MainActor
    init?(_ updater: Updater) {
        if case .readyToRestart(let staged) = updater.phase {
            title = String(localized: "Polycop \(staged.version) is ready to install.")
            actionTitle = String(localized: "Restart to Update")
            isReady = true
        } else if let release = updater.availableRelease {
            title = String(localized: "Polycop \(release.version) is available.")
            actionTitle = String(localized: "Review Update…")
            isReady = false
        } else {
            return nil
        }
    }

    @MainActor
    @ViewBuilder
    func buttons(with updater: Updater) -> some View {
        Button(actionTitle) {
            if isReady { updater.startInstall() } else { updater.openAvailableUpdate() }
        }
        DismissalButton(title: "Dismiss", symbol: "xmark", isEnabled: true) {
            updater.dismissNotice()
        }
    }
}

/// Presents the software update sheet on the window without adding observation
/// dependencies to its parent view.
struct UpdateSheetPresenter: ViewModifier {
    @Environment(Updater.self) private var updater: Updater?

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { updater?.isSheetPresented ?? false },
                set: { updater?.isSheetPresented = $0 }),
            onDismiss: { updater?.sheetDidDismiss() }
        ) {
            if let updater { UpdateSheet(updater: updater) }
        }
    }
}

/// Release notes, verification progress, and one-click update confirmation.
struct UpdateSheet: View {
    let updater: Updater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.block) {
            header
            statusBody
            Divider()
            footer
        }
        .padding(Spacing.sheet)
        .frame(width: 520)
    }

    @ViewBuilder private var header: some View {
        if let release = updater.availableRelease {
            Text("Polycop \(release.version)").font(.sheetTitle)
            Text("Version \(updater.currentVersion) is currently installed.")
                .foregroundStyle(.secondary)
        } else {
            Text("Software Update").font(.sheetTitle)
        }
    }

    @ViewBuilder private var statusBody: some View {
        if let release = updater.availableRelease, !release.notes.isEmpty {
            ScrollView {
                ReleaseNotesView(notes: release.notes)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
            .frame(maxHeight: 260)
        }
        phaseStatus
    }

    @ViewBuilder private var phaseStatus: some View {
        switch updater.phase {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…").foregroundStyle(.secondary)
            }
        case .upToDate(let version):
            Label("Polycop \(version) is the latest version.", systemImage: "checkmark.circle.fill")
                .notice(.accentColor)
        case .updateAvailable(let release) where release.asset == nil:
            Notice("This release can only be downloaded from the release page.", .warning)
        case .updateAvailable:
            EmptyView()
        case .verifying:
            progressLine(title: "Verifying release…", progress: nil)
        case .downloading(let progress):
            progressLine(title: "Downloading update…", progress: progress)
        case .staging:
            progressLine(title: "Checking application signature…", progress: nil)
        case .readyToRestart(let staged):
            Label(
                "Polycop \(staged.version) is verified and ready to install.",
                systemImage: "checkmark.circle.fill"
            )
            .notice(.accentColor)
        case .stagedInFinder(_, let reason):
            Notice(cannotReplaceMessage(reason), .warning)
        case .failed(let message):
            Notice(message, .failure).textSelection(.enabled)
        }
    }

    private func progressLine(title: LocalizedStringKey, progress: Double?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                if let progress {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if let progress {
                ProgressView(value: progress)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 12) {
            leadingAction
            Spacer()
            Button(dismissTitle, role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            primaryAction
        }
    }

    @ViewBuilder private var leadingAction: some View {
        if updater.isInstalling {
            Button("Cancel") { updater.cancelInstall() }
        } else if case .updateAvailable = updater.phase {
            Button("Skip This Version") { updater.skipAvailableUpdate() }
        } else if case .failed = updater.phase, updater.availableRelease != nil {
            Button("Open Release Page") { updater.openReleasePage() }
        }
    }

    @ViewBuilder private var primaryAction: some View {
        switch updater.phase {
        case .updateAvailable(let release) where release.asset == nil:
            Button("Open Release Page") { updater.openReleasePage() }
                .buttonStyle(.borderedProminent)
        case .updateAvailable:
            Button("Update and Restart") { updater.startInstall() }
                .buttonStyle(.borderedProminent)
        case .readyToRestart:
            Button("Restart to Update") { updater.startInstall() }
                .buttonStyle(.borderedProminent)
        case .stagedInFinder:
            Button("Show in Finder") { updater.revealStagedUpdate() }
                .buttonStyle(.borderedProminent)
        case .failed where updater.availableRelease != nil:
            Button("Try Again") { updater.startInstall() }
                .buttonStyle(.borderedProminent)
        case .failed:
            Button("Try Again") { updater.checkForUpdates() }
                .buttonStyle(.borderedProminent)
        default:
            EmptyView()
        }
    }

    private var dismissTitle: LocalizedStringKey {
        switch updater.phase {
        case .upToDate, .stagedInFinder: "Done"
        case .checking, .verifying, .downloading, .staging: "Hide"
        default: "Later"
        }
    }

    private func cannotReplaceMessage(_ reason: UpdateInstaller.CannotReplaceReason) -> String {
        switch reason {
        case .readOnlyVolume:
            String(
                localized:
                    "Polycop is running from a disk image. Quit Polycop and drag the verified copy into Applications."
            )
        case .translocated:
            String(
                localized:
                    "macOS opened Polycop from a temporary location. Quit Polycop and move the verified copy into Applications."
            )
        case .noWritePermission:
            String(
                localized:
                    "This account cannot replace Applications directly. Move the verified copy into Applications yourself."
            )
        }
    }
}

/// Renders structured headings, bullet items, and paragraphs from release notes.
private struct ReleaseNotesView: View {
    enum Block: Equatable {
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    let notes: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(from: notes).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let title):
                    Text(title).font(.headline).padding(.top, 4)
                case .bullet(let item):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        inlineMarkdown(item)
                    }
                case .paragraph(let text):
                    inlineMarkdown(text)
                }
            }
        }
        .font(.callout)
        .textSelection(.enabled)
    }

    private func inlineMarkdown(_ raw: String) -> Text {
        if let parsed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace))
        {
            Text(parsed)
        } else {
            Text(raw)
        }
    }

    static func blocks(from notes: String) -> [Block] {
        var result: [Block] = []
        var paragraphLines: [String] = []
        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            result.append(.paragraph(paragraphLines.joined(separator: " ")))
            paragraphLines.removeAll()
        }
        for rawLine in notes.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
            } else if line.hasPrefix("### ") {
                flushParagraph()
                result.append(.heading(String(line.dropFirst(4))))
            } else if line.hasPrefix("* ") || line.hasPrefix("- ") {
                flushParagraph()
                result.append(.bullet(String(line.dropFirst(2))))
            } else {
                paragraphLines.append(line)
            }
        }
        flushParagraph()
        return result
    }
}

// Their made-up release exists in debug builds only.
#if DEBUG
    #Preview("Sheet Available") {
        UpdateSheet(updater: .previewAvailable())
    }

    #Preview("Notices") {
        let optIn = Updater(defaults: MemoryDefaults(), isHostingTests: false)
        optIn.showOptInForPreview()
        return VStack(spacing: Spacing.block) {
            UpdateNoticeBanner().environment(optIn)
            UpdateNoticeBanner().environment(Updater.previewAvailable())
            UpdateNoticeCapsule().environment(optIn)
            UpdateNoticeCapsule().environment(Updater.previewAvailable())
        }
        .padding()
    }
#endif
