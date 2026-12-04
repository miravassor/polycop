// SPDX-License-Identifier: GPL-3.0-or-later

// swiftlint:disable file_length

import Foundation
import OSLog
import Testing
import os

@testable import Polycop

@MainActor
@Test func automaticCheckShowsQuietNoticeWithoutOpeningSheet() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)

    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease != nil }

    #expect(updater.showsAvailableNotice)
    #expect(!updater.isSheetPresented)
    #expect(updater.availableRelease?.version == "0.5.0")
}

@MainActor
@Test func secondLaunchOffersAutomaticCheckNoticeAndChecksWhenAllowed() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(1, forKey: UpdateSchedule.launchesKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)

    updater.checkOnLaunch()
    #expect(updater.asksToEnableAutomaticChecks)
    #expect(!updater.isSheetPresented)

    updater.allowAutomaticChecks(true)
    #expect(!updater.asksToEnableAutomaticChecks)
    #expect(defaults.bool(forKey: UpdateSchedule.automaticKey))

    try await waitUntil { updater.availableRelease != nil }
    #expect(updater.showsAvailableNotice)
    #expect(!updater.isSheetPresented)
}

@MainActor
@Test func checkForUpdatesOpensSheetAndHandlesUpToDateAndFailure() async throws {
    let currentRelease = try sampleRelease(version: "0.4.0")
    let defaults = MemoryDefaults()
    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { currentRelease }),
        isHostingTests: false)

    updater.checkForUpdates()
    #expect(updater.isSheetPresented)
    try await waitUntil {
        if case .upToDate = updater.phase { true } else { false }
    }
    #expect(updater.phase == .upToDate(version: "0.4.0"))

    let failingUpdater = Updater(
        defaults: MemoryDefaults(),
        environment: makeTestEnvironment(fetchLatest: { throw UpdateCheck.Failure.noRelease }),
        isHostingTests: false)
    failingUpdater.checkForUpdates()
    try await waitUntil {
        if case .failed = failingUpdater.phase { true } else { false }
    }
    #expect(
        failingUpdater.phase
            == .failed(UpdateCheck.Failure.noRelease.localizedDescription))
}

@MainActor
@Test func installRefusesDownloadWhenAttestationFails() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let downloaded = OSAllocatedUnfairLock(initialState: false)
    let env = makeTestEnvironment(
        fetchLatest: { release },
        checkAttestation: { _, _, _ in throw UpdateCheck.Failure.noAttestation },
        download: { _, _ in
            downloaded.withLock { $0 = true }
            return URL(filePath: "/tmp/unused.dmg")
        })
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(defaults: defaults, environment: env, isHostingTests: false)
    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease != nil }

    updater.openAvailableUpdate()
    updater.startInstall()
    try await waitUntil {
        if case .failed = updater.phase { true } else { false }
    }

    #expect(!downloaded.withLock { $0 })
    #expect(updater.phase == .failed(UpdateCheck.Failure.noAttestation.localizedDescription))
}

@MainActor
@Test func installRefusesDownloadWhenReleaseSignatureFailsAndKeepsReleasePageAvailable()
    async throws
{
    let release = try sampleRelease(version: "0.5.0")
    let downloaded = OSAllocatedUnfairLock(initialState: false)
    let attested = OSAllocatedUnfairLock(initialState: false)
    let openedPages = OSAllocatedUnfairLock(initialState: [URL]())
    var env = makeTestEnvironment(
        fetchLatest: { release },
        verifyReleaseSignature: { _, _ in throw UpdateSignature.Failure.invalidSignature },
        checkAttestation: { _, _, _ in attested.withLock { $0 = true } },
        download: { _, _ in
            downloaded.withLock { $0 = true }
            return URL(filePath: "/tmp/unused.dmg")
        })
    env.openURL = { url in openedPages.withLock { $0.append(url) } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease == release }

    updater.startInstall()
    let expectedFailure = Updater.Phase.failed(
        UpdateSignature.Failure.invalidSignature.localizedDescription)
    try await waitUntil { updater.phase == expectedFailure }

    #expect(!attested.withLock { $0 })
    #expect(!downloaded.withLock { $0 })
    #expect(updater.isSheetPresented)
    #expect(updater.availableRelease == release)
    updater.openReleasePage()
    #expect(openedPages.withLock { $0 } == [release.page])
}

@MainActor
@Test func liveSignatureCheckFailsClosedWithoutPinnedKeysAndDownloadsNothing() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let downloaded = OSAllocatedUnfairLock(initialState: false)
    let env = makeTestEnvironment(
        fetchLatest: { release },
        verifyReleaseSignature: Updater.Environment.live.verifyReleaseSignature,
        download: { _, _ in
            downloaded.withLock { $0 = true }
            return URL(filePath: "/tmp/unused.dmg")
        })
    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease == release }

    updater.startInstall()
    let expectedFailure = Updater.Phase.failed(
        UpdateSignature.Failure.noPinnedKeys.localizedDescription)
    try await waitUntil { updater.phase == expectedFailure }

    #expect(!downloaded.withLock { $0 })
    #expect(updater.isSheetPresented)
    #expect(updater.availableRelease == release)
}

@MainActor
@Test func downloadAndStageUsesOneStatementForSignatureAttestationDownloadAndStaging() async throws
{
    let release = try sampleRelease(version: "0.5.0")
    let downloadURL = try #require(release.asset?.downloadURL)
    let sigURL = try #require(URL(string: "\(downloadURL.absoluteString).sig"))
    let digest = String(repeating: "f", count: 64)
    let explicitAsset = UpdateCheck.Asset(
        name: "Polycop-0.5.0.dmg", size: 4096, sha256: digest.uppercased(),
        downloadURL: downloadURL, checksumURL: nil, signatureURL: sigURL)

    let signed = OSAllocatedUnfairLock<(UpdateSignature.Statement, URL?)?>(initialState: nil)
    let attested = OSAllocatedUnfairLock<(String, String, String)?>(initialState: nil)
    let downloadRequest = OSAllocatedUnfairLock<UpdateInstaller.DownloadRequest?>(initialState: nil)
    let stagedVersion = OSAllocatedUnfairLock<String?>(initialState: nil)

    var env = makeTestEnvironment(
        fetchLatest: { release },
        verifyReleaseSignature: { statement, url in signed.withLock { $0 = (statement, url) } },
        checkAttestation: { sha, tag, name in attested.withLock { $0 = (sha, tag, name) } },
        download: { request, _ in
            downloadRequest.withLock { $0 = request }
            return URL(filePath: "/tmp/test.dmg")
        })
    env.stageAndVerify = { _, expectedVersion, _ in
        stagedVersion.withLock { $0 = expectedVersion }
        return UpdateInstaller.StagedUpdate(
            appURL: URL(filePath: "/tmp/staged/Polycop.app"),
            stagingDirectory: URL(filePath: "/tmp/staged"), version: expectedVersion)
    }

    _ = try await env.downloadAndStage(release: release, asset: explicitAsset) { _ in }
    let (statement, url) = try #require(signed.withLock { $0 })
    let request = try #require(downloadRequest.withLock { $0 })
    let att = try #require(attested.withLock { $0 })
    #expect(url == sigURL)
    #expect(statement.assetSize == 4096 && statement.sha256 == digest)
    #expect(request.expectedSize == statement.assetSize)
    #expect(request.expectedSHA256 == statement.sha256)
    #expect(att == (statement.sha256, statement.tag, statement.assetName))
    #expect(stagedVersion.withLock { $0 } == statement.version)
}

@MainActor
@Test func installCanBeCancelledDuringDownload() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let started = AsyncStream<Void>.makeStream()
    let env = makeTestEnvironment(
        fetchLatest: { release },
        download: { _, _ in
            started.continuation.yield()
            try await Task.sleep(for: .seconds(60))
            return URL(filePath: "/tmp/unused.dmg")
        })
    let updater = Updater(
        defaults: MemoryDefaults(), environment: env, isHostingTests: false)

    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    for await _ in started.stream { break }
    #expect(updater.isInstalling)

    updater.cancelInstall()
    #expect(!updater.isInstalling)
    #expect(updater.phase == .updateAvailable(release))
}

@MainActor
@Test func cannotReplaceRevealsInFinderWithoutTerminating() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
    let revealed = OSAllocatedUnfairLock(initialState: false)
    let terminated = OSAllocatedUnfairLock(initialState: false)
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.installability = { .cannotReplace(.readOnlyVolume) }
    env.reveal = { _ in revealed.withLock { $0 = true } }
    env.requestTerminate = { _ in terminated.withLock { $0 = true } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    try await waitUntil {
        if case .stagedInFinder = updater.phase { true } else { false }
    }

    #expect(updater.phase == .stagedInFinder(staged, reason: .readOnlyVolume))
    #expect(revealed.withLock { $0 })
    #expect(!terminated.withLock { $0 })
}

@MainActor
@Test func cancellingTerminationPreservesStagedUpdateUntilConfirmedQuit() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
    let terminateCount = OSAllocatedUnfairLock(initialState: 0)
    let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.requestTerminate = { _ in terminateCount.withLock { $0 += 1 } }
    env.launchSwap = { _, relaunch in
        relaunches.withLock { $0.append(relaunch) }
    }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }

    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) && !updater.isSheetPresented }
    #expect(terminateCount.withLock { $0 } == 0)
    #expect(relaunches.withLock { $0 }.isEmpty)

    updater.sheetDidDismiss()
    #expect(terminateCount.withLock { $0 } == 1)
    #expect(relaunches.withLock { $0 }.isEmpty)

    updater.handleTerminationCancelled()
    #expect(updater.phase == .readyToRestart(staged))
    #expect(updater.showsAvailableNotice)
    #expect(relaunches.withLock { $0 }.isEmpty)

    updater.startInstall()
    #expect(terminateCount.withLock { $0 } == 2)
    #expect(relaunches.withLock { $0 }.isEmpty)
    #expect(updater.commitPendingInstallForTermination())
    #expect(relaunches.withLock { $0 } == [true])
    #expect(updater.phase == .idle)
}

@MainActor
@Test func stagedUpdateInstallsOnNormalQuitWithoutRelaunching() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged"),
        version: "0.5.0")
    let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.launchSwap = { _, relaunch in
        relaunches.withLock { $0.append(relaunch) }
    }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }
    updater.isSheetPresented = false

    updater.startInstall()
    try await waitUntil {
        if case .readyToRestart = updater.phase { true } else { false }
    }

    #expect(updater.commitPendingInstallForTermination())
    #expect(relaunches.withLock { $0 } == [false])
}

@MainActor
@Test func plainQuitStillQuitsAndRemovesStagedCopyWhenHelperCannotStart() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let stagingDir = URL.temporaryDirectory.appending(
        path: "polycop-staged-plain-quit-\(UUID().uuidString)")
    let appURL = stagingDir.appending(path: "Polycop.app")
    try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: stagingDir) }

    let staged = UpdateInstaller.StagedUpdate(
        appURL: appURL, stagingDirectory: stagingDir, version: "0.5.0")
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.launchSwap = { _, _ in throw UpdateError.swapHelperFailed }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }
    updater.isSheetPresented = false

    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) }

    let beforeLog = Date.now.addingTimeInterval(-0.5)
    #expect(updater.commitPendingInstallForTermination())
    #expect(updater.phase == .idle)
    #expect(!updater.isSheetPresented)
    #expect(!FileManager.default.fileExists(atPath: stagingDir.path(percentEncoded: false)))

    let loggedFailure = try await DispatchQueue.global(qos: .utility).run {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let predicate = NSPredicate(
            format: "subsystem == %@ AND category == %@",
            "io.github.miravassor.Polycop", "updates")
        let entries = try store.getEntries(
            at: store.position(date: beforeLog), matching: predicate)
        return entries.compactMap { $0 as? OSLogEntryLog }.contains { entry in
            entry.level == .error
                && entry.composedMessage.hasPrefix("the update swap did not run:")
        }
    }
    #expect(loggedFailure)
}

@MainActor
@Test func stagedUpdateIsReverifiedBeforeSwapAndRefusedIfDamaged() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-bad/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-bad"),
        version: "0.5.0")
    let swapped = OSAllocatedUnfairLock(initialState: false)
    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.verifyStaged = { _, _ in throw UpdateError.invalidSignature }
    env.launchSwap = { _, _ in
        swapped.withLock { $0 = true }
    }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }
    updater.isSheetPresented = false

    updater.startInstall()
    try await waitUntil {
        if case .readyToRestart = updater.phase { true } else { false }
    }

    #expect(updater.commitPendingInstallForTermination())
    #expect(!swapped.withLock { $0 })
    #expect(updater.phase == .idle)
}

@MainActor
@Test func quietUpdateAfterUpToDateOrFailedCheckOffersInstallInSheet() async throws {
    let currentRelease = try sampleRelease(version: "0.4.0")
    let newerRelease = try sampleRelease(version: "0.5.0")
    let nextRelease = OSAllocatedUnfairLock(initialState: currentRelease)
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { nextRelease.withLock { $0 } }),
        isHostingTests: false)

    updater.checkForUpdates()
    try await waitUntil { updater.phase == .upToDate(version: "0.4.0") }
    updater.isSheetPresented = false

    nextRelease.withLock { $0 = newerRelease }
    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    updater.checkOnLaunch()
    updater.checkIfDueOnActivate()
    try await waitUntil { updater.availableRelease == newerRelease }

    updater.openAvailableUpdate()
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .updateAvailable(newerRelease))

    let shouldFail = OSAllocatedUnfairLock(initialState: true)
    let afterFailureUpdater = Updater(
        defaults: MemoryDefaults(),
        environment: makeTestEnvironment(fetchLatest: {
            if shouldFail.withLock({ $0 }) { throw UpdateCheck.Failure.noRelease }
            return newerRelease
        }),
        isHostingTests: false)
    afterFailureUpdater.checkForUpdates()
    try await waitUntil {
        if case .failed = afterFailureUpdater.phase { true } else { false }
    }
    afterFailureUpdater.isSheetPresented = false
    shouldFail.withLock { $0 = false }
    afterFailureUpdater.allowAutomaticChecks(true)
    try await waitUntil { afterFailureUpdater.availableRelease == newerRelease }

    afterFailureUpdater.openAvailableUpdate()
    #expect(afterFailureUpdater.phase == .updateAvailable(newerRelease))
}

@MainActor
@Test func skippedVersionIsNotOfferedAgainQuietly() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)

    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)
    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease != nil }

    updater.skipAvailableUpdate()
    #expect(defaults.string(forKey: UpdateSchedule.skippedKey) == "0.5.0")
    #expect(!updater.showsAvailableNotice)

    defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
    let fetchCount = OSAllocatedUnfairLock(initialState: 0)
    let relaunched = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: {
            fetchCount.withLock { $0 += 1 }
            return release
        }),
        isHostingTests: false)
    relaunched.checkOnLaunch()
    try await waitUntil {
        if fetchCount.withLock({ $0 >= 2 }) { return true }
        defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
        relaunched.checkIfDueOnActivate()
        return fetchCount.withLock { $0 >= 2 }
    }
    #expect(relaunched.availableRelease == nil)
    #expect(!relaunched.showsAvailableNotice)
}

@MainActor
@Test func checkOnLaunchCountsOnlyOncePerSession() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)

    updater.checkOnLaunch()
    updater.checkOnLaunch()

    #expect(defaults.integer(forKey: UpdateSchedule.launchesKey) == 1)
    #expect(!updater.asksToEnableAutomaticChecks)
}

@MainActor
@Test func enablingAutomaticChecksFromSettingsDismissesOptInNotice() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(1, forKey: UpdateSchedule.launchesKey)
    let updater = Updater(
        defaults: defaults,
        environment: makeTestEnvironment(fetchLatest: { release }),
        isHostingTests: false)

    updater.checkOnLaunch()
    #expect(updater.asksToEnableAutomaticChecks)
    #expect(!updater.checksAutomatically)

    updater.checksAutomatically = true
    #expect(!updater.asksToEnableAutomaticChecks)
    #expect(updater.checksAutomatically)
    #expect(defaults.bool(forKey: UpdateSchedule.automaticKey))
    try await waitUntil { updater.availableRelease == release }
}
