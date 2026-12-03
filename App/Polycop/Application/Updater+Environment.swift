// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin
import Foundation

extension Updater {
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
        var launchSwap: @Sendable (UpdateInstaller.StagedUpdate, _ relaunch: Bool) throws -> Int32
        var isSwapRunning: @Sendable (Int32) -> Bool
        var cancelSwap: @Sendable (Int32) -> Void
        var reveal: @MainActor @Sendable (UpdateInstaller.StagedUpdate) -> Void
        var openURL: @MainActor @Sendable (URL) -> Void
        var activateApp: @MainActor @Sendable () -> Void
        var requestTerminate: @MainActor @Sendable () -> Void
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
                try UpdateInstaller.launchSwapHelper(
                    plan: UpdateInstaller.SwapPlan(staged: staged, relaunch: relaunch))
            },
            isSwapRunning: { pid in
                var status: Int32 = 0
                return waitpid(pid, &status, WNOHANG) == 0
            },
            cancelSwap: { pid in
                _ = kill(pid, SIGKILL)
                var status: Int32 = 0
                _ = waitpid(pid, &status, 0)
            },
            reveal: { UpdateInstaller.reveal($0) },
            openURL: { NSWorkspace.shared.open($0) },
            activateApp: { NSApplication.shared.activate() },
            requestTerminate: { NSApplication.shared.terminate(nil) },
            currentVersion: Bundle.main.shortVersion ?? "0")
    }
}
