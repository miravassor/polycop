// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import os

extension Updater {
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate(version: String)
        case updateAvailable(UpdateCheck.Release)
        case verifying
        case downloading(Double)
        case staging
        case readyToRestart(UpdateInstaller.StagedUpdate)
        case stagedInFinder(
            UpdateInstaller.StagedUpdate, reason: UpdateInstaller.CannotReplaceReason)
        case failed(String)
    }

    enum StageProgress: Sendable {
        case downloadStarted
        case downloadProgress(Double)
        case staging
    }

    enum SwapBlocker {
        case cannotReplace(UpdateInstaller.CannotReplaceReason)
        case failed(String)
    }

    enum SwapOutcome {
        case started
        case notStarted(SwapBlocker)
    }

    struct Environment: Sendable {
        var fetchLatest: @Sendable () async throws -> UpdateCheck.Release
        var resolveDigest: @Sendable (UpdateCheck.Asset) async throws -> String
        var verifyReleaseSignature:
            @Sendable (_ statement: UpdateSignature.Statement, _ signatureURL: URL?) async throws ->
                Void
        var checkAttestation:
            @Sendable (_ digest: String, _ tag: String, _ assetName: String) async throws -> Void
        var download:
            @Sendable (
                _ request: UpdateInstaller.DownloadRequest,
                _ onProgress: @escaping @Sendable (Double) -> Void
            ) async throws -> URL
        var stageAndVerify:
            @Sendable (
                _ dmg: URL,
                _ expectedVersion: String,
                _ currentVersion: String
            ) async throws -> UpdateInstaller.StagedUpdate
        var verifyStaged:
            @Sendable (_ staged: UpdateInstaller.StagedUpdate, _ currentVersion: String) throws ->
                Void
        var installability: @Sendable () -> UpdateInstaller.Installability
        var launchSwap: @Sendable (UpdateInstaller.StagedUpdate, _ relaunch: Bool) throws -> Void
        var reveal: @MainActor @Sendable (UpdateInstaller.StagedUpdate) -> Void
        var openURL: @MainActor @Sendable (URL) -> Void
        var activateApp: @MainActor @Sendable () -> Void
        var requestTerminate:
            @MainActor @Sendable (_ onDidNotTerminate: @escaping @MainActor @Sendable () -> Void) ->
                Void
        var currentVersion: String

        static let live = Environment(
            fetchLatest: { try await UpdateCheck.latest() },
            resolveDigest: { try await UpdateCheck.resolveDigest(for: $0) },
            verifyReleaseSignature: { statement, signatureURL in
                try await UpdateSignature.verifyRelease(
                    statement: statement, signatureURL: signatureURL,
                    pinnedKeys: UpdateSignature.pinnedPublicKeys)
            },
            checkAttestation: { digest, tag, name in
                try await UpdateCheck.checkAttestation(
                    forDigest: digest, tag: tag, assetName: name)
            },
            download: { request, progress in
                try await UpdateInstaller.download(request, onProgress: progress)
            },
            stageAndVerify: { dmg, expectedVersion, currentVersion in
                try await UpdateInstaller.stageAndVerify(
                    dmg: dmg,
                    expectation: UpdateInstaller.BundleExpectation(
                        currentVersion: currentVersion, expectedVersion: expectedVersion))
            },
            verifyStaged: { staged, currentVersion in
                try UpdateInstaller.verifyStaged(
                    staged,
                    expectation: UpdateInstaller.BundleExpectation(
                        currentVersion: currentVersion, expectedVersion: staged.version))
            },
            installability: { UpdateInstaller.installability() },
            launchSwap: { staged, relaunch in
                _ = try UpdateInstaller.launchSwapHelper(
                    plan: UpdateInstaller.SwapPlan(staged: staged, relaunch: relaunch))
            },
            reveal: { UpdateInstaller.reveal($0) },
            openURL: { NSWorkspace.shared.open($0) },
            activateApp: { NSApplication.shared.activate() },
            requestTerminate: { onDidNotTerminate in
                // Run on RunLoop.main (.default) after AppKit detaches a
                // dismissed sheet and outside the main queue; see
                // AppDelegate.applicationShouldTerminate(_:).
                RunLoop.main.perform(inModes: [.default]) {
                    MainActor.assumeIsolated {
                        NSApplication.shared.terminate(nil)
                        onDidNotTerminate()
                    }
                }
            },
            currentVersion: Bundle.main.shortVersion ?? "0")

        func downloadAndStage(
            release: UpdateCheck.Release,
            asset: UpdateCheck.Asset,
            onStage: @escaping @MainActor @Sendable (StageProgress) -> Void
        ) async throws -> UpdateInstaller.StagedUpdate {
            let digest = try await resolveDigest(asset)
            let statement = UpdateSignature.Statement(
                repositoryID: UpdateCheck.repositoryID,
                tag: release.tag,
                version: release.version,
                assetName: asset.name,
                assetSize: asset.size,
                sha256: digest.lowercased())
            try await verifyReleaseSignature(statement, asset.signatureURL)
            try await checkAttestation(statement.sha256, statement.tag, statement.assetName)
            try Task.checkCancellation()

            onStage(.downloadStarted)
            let request = UpdateInstaller.DownloadRequest(
                url: asset.downloadURL,
                expectedSize: statement.assetSize,
                expectedSHA256: statement.sha256)
            let dmg = try await download(request) { progress in
                Task { @MainActor in onStage(.downloadProgress(progress)) }
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: dmg)
                throw CancellationError()
            }

            onStage(.staging)
            let staged = try await stageAndVerify(dmg, statement.version, currentVersion)
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                throw CancellationError()
            }
            return staged
        }

        func preflightRestart(_ staged: UpdateInstaller.StagedUpdate) -> SwapBlocker? {
            do {
                try verifyStaged(staged, currentVersion)
            } catch {
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                Log.updates.error(
                    "the staged update failed verification: \(error, privacy: .private)")
                return .failed(error.localizedDescription)
            }
            if case .cannotReplace(let reason) = installability() {
                return .cannotReplace(reason)
            }
            return nil
        }

        func commitSwap(
            _ staged: UpdateInstaller.StagedUpdate, relaunch: Bool
        ) -> SwapOutcome {
            if let blocker = preflightRestart(staged) {
                return .notStarted(blocker)
            }
            do {
                try launchSwap(staged, relaunch)
                return .started
            } catch {
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                Log.updates.error("the update swap did not run: \(error, privacy: .private)")
                return .notStarted(.failed(error.localizedDescription))
            }
        }
    }

    #if DEBUG
        static func previewRelease() -> UpdateCheck.Release {
            // A literal, so the URL is always valid.
            // swift-format-ignore: NeverForceUnwrap
            let page = URL(string: "https://github.com/miravassor/polycop/releases/tag/v0.5.0")!
            // A literal, so the URL is always valid.
            // swift-format-ignore: NeverForceUnwrap
            let dmg = URL(
                string:
                    "https://github.com/miravassor/polycop/releases/download/v0.5.0/Polycop-0.5.0.dmg"
            )!
            return UpdateCheck.Release(
                tag: "v0.5.0",
                page: page,
                body: "### Added\n\n* Update Polycop from inside the app.",
                asset: UpdateCheck.Asset(
                    name: "Polycop-0.5.0.dmg", size: 12_000_000, sha256: nil, downloadURL: dmg,
                    checksumURL: nil))
        }

        static func previewAvailable() -> Updater {
            let updater = Updater(defaults: MemoryDefaults(), isHostingTests: false)
            updater.showAvailableForPreview()
            return updater
        }
    #endif
}
