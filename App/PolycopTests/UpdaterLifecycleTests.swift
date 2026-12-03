// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import os

@testable import Polycop

@MainActor
@Test func restartToUpdateShowsFailureWithoutQuittingWhenStagedBundleIsDamaged() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-damaged/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-damaged"),
        version: "0.5.0")
    let shouldFailVerification = OSAllocatedUnfairLock(initialState: false)
    let terminated = OSAllocatedUnfairLock(initialState: false)
    let launched = OSAllocatedUnfairLock(initialState: false)

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.verifyStaged = { _, _ in
        if shouldFailVerification.withLock({ $0 }) {
            throw UpdateError.invalidSignature
        }
    }
    env.launchSwap = { _, _ in
        launched.withLock { $0 = true }
        return 101
    }
    env.requestTerminate = { terminated.withLock { $0 = true } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }
    updater.isSheetPresented = false

    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) }

    shouldFailVerification.withLock { $0 = true }
    updater.startInstall()

    #expect(!terminated.withLock { $0 })
    #expect(!launched.withLock { $0 })
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .failed(UpdateError.invalidSignature.localizedDescription))

    updater.isSheetPresented = false
    #expect(updater.phase == .updateAvailable(release))
}

@MainActor
@Test func restartToUpdateShowsFailureWithoutQuittingWhenHelperCannotStart() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-helper-fail/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-helper-fail"),
        version: "0.5.0")
    let terminated = OSAllocatedUnfairLock(initialState: false)

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.launchSwap = { _, _ in throw UpdateError.swapHelperFailed }
    env.requestTerminate = { terminated.withLock { $0 = true } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates()
    try await waitUntil { updater.availableRelease != nil }
    updater.isSheetPresented = false

    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) }

    updater.startInstall()

    #expect(!terminated.withLock { $0 })
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .failed(UpdateError.swapHelperFailed.localizedDescription))
}

@MainActor
@Test func checkForUpdatesOpensAndActivatesMainWindowEvenWhileStaged() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let staged = UpdateInstaller.StagedUpdate(
        appURL: URL(filePath: "/tmp/staged-open/Polycop.app"),
        stagingDirectory: URL(filePath: "/tmp/staged-open"),
        version: "0.5.0")
    let events = OSAllocatedUnfairLock(initialState: [String]())

    var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
    env.activateApp = { events.withLock { $0.append("activate") } }

    let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
    updater.checkForUpdates { events.withLock { $0.append("open") } }
    #expect(events.withLock { $0 } == ["open", "activate"])
    #expect(updater.isSheetPresented)
    try await waitUntil { updater.availableRelease == release }

    updater.isSheetPresented = false
    updater.startInstall()
    try await waitUntil { updater.phase == .readyToRestart(staged) }

    updater.checkForUpdates { events.withLock { $0.append("open") } }
    #expect(events.withLock { $0 } == ["open", "activate", "open", "activate"])
    #expect(updater.isSheetPresented)
    #expect(updater.phase == .readyToRestart(staged))
}

@MainActor
@Test func quietCheckDoesNotOverwriteFailureShownInOpenSheet() async throws {
    let release = try sampleRelease(version: "0.5.0")
    let defaults = MemoryDefaults()
    defaults.set(true, forKey: UpdateSchedule.automaticKey)
    let fetchCount = OSAllocatedUnfairLock(initialState: 0)

    let env = makeTestEnvironment(
        fetchLatest: {
            fetchCount.withLock { $0 += 1 }
            return release
        },
        checkAttestation: { _, _, _ in throw UpdateCheck.Failure.noAttestation }
    )
    let updater = Updater(defaults: defaults, environment: env, isHostingTests: false)

    updater.checkOnLaunch()
    try await waitUntil { updater.availableRelease == release }

    updater.openAvailableUpdate()
    updater.startInstall()
    let expectedFailure = Updater.Phase.failed(
        UpdateCheck.Failure.noAttestation.localizedDescription)
    try await waitUntil { updater.phase == expectedFailure }
    #expect(updater.isSheetPresented)

    try await waitUntil {
        if fetchCount.withLock({ $0 >= 3 }) { return true }
        defaults.removeObject(forKey: UpdateSchedule.nextCheckKey)
        updater.checkIfDueOnActivate()
        return fetchCount.withLock { $0 >= 3 }
    }
    #expect(updater.phase == expectedFailure)

    updater.isSheetPresented = false
    #expect(updater.phase == .updateAvailable(release))
}
