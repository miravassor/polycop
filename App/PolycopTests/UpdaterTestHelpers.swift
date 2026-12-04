// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Polycop

func sampleRelease(version: String) throws -> UpdateCheck.Release {
    let tag = "v\(version)"
    let page = try #require(
        URL(string: "https://github.com/miravassor/polycop/releases/tag/\(tag)"))
    let download = try #require(
        URL(
            string:
                "https://github.com/miravassor/polycop/releases/download/\(tag)/Polycop-\(version).dmg"
        ))
    return UpdateCheck.Release(
        tag: tag,
        page: page,
        body: "### Added\n\n* In-app update.",
        asset: UpdateCheck.Asset(
            name: "Polycop-\(version).dmg",
            size: 1024,
            sha256: String(repeating: "a", count: 64),
            downloadURL: download,
            checksumURL: nil))
}

func makeTestEnvironment(
    fetchLatest: @escaping @Sendable () async throws -> UpdateCheck.Release,
    verifyReleaseSignature:
        @escaping @Sendable (UpdateCheck.Release, String, String) async throws -> Void = {
            _, _, _ in
        },
    checkAttestation: @escaping @Sendable (String, String, String) async throws -> Void = {
        _, _, _ in
    },
    download:
        @escaping @Sendable (
            UpdateInstaller.DownloadRequest, @escaping @Sendable (Double) -> Void
        ) async throws -> URL = { _, _ in URL(filePath: "/tmp/test.dmg") },
    staged: UpdateInstaller.StagedUpdate = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
) -> Updater.Environment {
    Updater.Environment(
        fetchLatest: fetchLatest,
        resolveDigest: { $0.sha256 ?? String(repeating: "a", count: 64) },
        verifyReleaseSignature: verifyReleaseSignature,
        checkAttestation: checkAttestation,
        download: download,
        stageAndVerify: { _, _, _ in staged },
        verifyStaged: { _, _ in },
        installability: { .canReplace },
        launchSwap: { _, _ in },
        reveal: { _ in },
        openURL: { _ in },
        activateApp: {},
        requestTerminate: { _ in },
        currentVersion: "0.4.0")
}

@MainActor
func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<100 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("condition was not met before timeout")
}
