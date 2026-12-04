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

    enum RestartPreflight {
        case ready
        case revealInFinder(UpdateInstaller.CannotReplaceReason)
        case failed(String)
    }

    enum SwapOutcome {
        case completed
        case revealInFinder(UpdateInstaller.CannotReplaceReason)
        case failed(String)
    }

    struct Environment: Sendable {
        var fetchLatest: @Sendable () async throws -> UpdateCheck.Release
        var resolveDigest: @Sendable (UpdateCheck.Asset) async throws -> String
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
                // Run on the main run loop outside DispatchQueue.main so
                // NSApplication.terminate(_:) does not deadlock AppDelegate's
                // .terminateLater shutdown Task, and after AppKit detaches a
                // dismissed sheet.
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
            currentVersion: String,
            onStage: @escaping @MainActor @Sendable (StageProgress) -> Void
        ) async throws -> UpdateInstaller.StagedUpdate {
            let digest = try await resolveDigest(asset)
            try await checkAttestation(digest, release.tag, asset.name)
            try Task.checkCancellation()

            onStage(.downloadStarted)
            let request = UpdateInstaller.DownloadRequest(
                url: asset.downloadURL, expectedSize: asset.size, expectedSHA256: digest)
            let dmg = try await download(request) { progress in
                Task { @MainActor in onStage(.downloadProgress(progress)) }
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: dmg)
                throw CancellationError()
            }

            onStage(.staging)
            let staged = try await stageAndVerify(dmg, release.version, currentVersion)
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                throw CancellationError()
            }
            return staged
        }

        func preflightRestart(
            _ staged: UpdateInstaller.StagedUpdate, currentVersion: String
        ) -> RestartPreflight {
            do {
                try verifyStaged(staged, currentVersion)
            } catch {
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                Log.updates.error(
                    "the staged update failed verification: \(error, privacy: .private)")
                return .failed(error.localizedDescription)
            }
            if case .cannotReplace(let reason) = installability() {
                return .revealInFinder(reason)
            }
            return .ready
        }

        func commitSwap(
            _ staged: UpdateInstaller.StagedUpdate,
            currentVersion: String,
            relaunch: Bool
        ) -> SwapOutcome {
            switch preflightRestart(staged, currentVersion: currentVersion) {
            case .ready:
                do {
                    try launchSwap(staged, relaunch)
                    return .completed
                } catch {
                    try? FileManager.default.removeItem(at: staged.stagingDirectory)
                    Log.updates.error("the update swap did not run: \(error, privacy: .private)")
                    return relaunch ? .failed(error.localizedDescription) : .completed
                }
            case .revealInFinder(let reason):
                if relaunch { return .revealInFinder(reason) }
                try? FileManager.default.removeItem(at: staged.stagingDirectory)
                Log.updates.error("the staged update could not replace the running app on quit")
                return .completed
            case .failed(let message):
                return relaunch ? .failed(message) : .completed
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
