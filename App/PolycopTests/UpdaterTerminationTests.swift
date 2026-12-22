// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import SwiftUI
import Testing
import os

@testable import Polycop

@Suite(.serialized)
@MainActor
struct UpdaterTerminationTests {
    @Test func restartToUpdateFromOpenSheetReachesRealApplicationShouldTerminate() async throws {
        let release = try sampleRelease(version: "0.5.0")
        let staged = UpdateInstaller.StagedUpdate(
            appURL: URL(filePath: "/tmp/staged-real-sheet/Polycop.app"),
            stagingDirectory: URL(filePath: "/tmp/staged-real-sheet"),
            version: "0.5.0")
        let relaunches = OSAllocatedUnfairLock(initialState: [Bool]())

        var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
        env.launchSwap = { _, relaunch in relaunches.withLock { $0.append(relaunch) } }
        env.requestTerminate = Updater.Environment.live.requestTerminate

        let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
        let window = hostUpdateSheet(for: updater)
        let previousDelegate = NSApp.delegate
        let delegate = InterceptingAppDelegate()
        NSApp.delegate = delegate
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            NSApp.delegate = previousDelegate
        }

        updater.checkForUpdates()
        try await waitUntil { updater.availableRelease != nil }
        updater.isSheetPresented = false
        try await waitUntil { window.attachedSheet == nil }

        updater.startInstall()
        try await waitUntil { updater.phase == .readyToRestart(staged) }

        updater.openAvailableUpdate()
        try await waitUntil { window.attachedSheet != nil }
        let attached = try #require(window.attachedSheet)
        #expect(attached.preventsApplicationTerminationWhenModal)

        // Confirm an open SwiftUI sheet blocks NSApplication.terminate(nil)
        // before it ever reaches applicationShouldTerminate(_:).
        NSApplication.shared.terminate(nil)
        #expect(delegate.shouldTerminateCalls == 0)

        try await waitUntil {
            NSApp.windows.allSatisfy { $0 === window || $0.attachedSheet == nil }
        }

        var attachedDuringTermination: Bool?
        var committed = false
        delegate.onShouldTerminate = {
            attachedDuringTermination = window.attachedSheet != nil
            committed = updater.commitPendingInstallForTermination()
            // Cancel so the test host itself keeps running after verifying the
            // delegate was reached and committed the swap.
            return .terminateCancel
        }

        updater.startInstall()
        try await waitUntil { delegate.shouldTerminateCalls == 1 }

        #expect(attachedDuringTermination == false)
        #expect(committed)
        #expect(relaunches.withLock { $0 } == [true])
        #expect(updater.phase == .idle)
    }

    @Test func updateAndRestartWithOpenSheetRunsRealAppDelegateAndReopensSheetWhenHelperFails()
        async throws
    {
        let folder = URL.temporaryDirectory.appending(path: "polycop-term-\(UUID().uuidString)")
        let model = AppModel(
            history: folder.appending(path: "History"),
            glossaries: folder.appending(path: "Glossaries"),
            playbackCopies: folder.appending(path: "Copies"),
            defaults: MemoryDefaults())
        let release = try sampleRelease(version: "0.5.0")
        let staged = UpdateInstaller.StagedUpdate(
            appURL: URL(filePath: "/tmp/staged-real-fail/Polycop.app"),
            stagingDirectory: URL(filePath: "/tmp/staged-real-fail"),
            version: "0.5.0")
        let launchAttempts = OSAllocatedUnfairLock(initialState: 0)

        var env = makeTestEnvironment(fetchLatest: { release }, staged: staged)
        env.launchSwap = { _, _ in
            launchAttempts.withLock { $0 += 1 }
            throw UpdateError.swapHelperFailed
        }
        env.requestTerminate = Updater.Environment.live.requestTerminate

        let updater = Updater(defaults: MemoryDefaults(), environment: env, isHostingTests: false)
        let window = hostUpdateSheet(for: updater)
        let previousDelegate = NSApp.delegate
        let appDelegate = AppDelegate()
        appDelegate.model = model
        appDelegate.updater = updater
        NSApp.delegate = appDelegate
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            NSApp.delegate = previousDelegate
            try? FileManager.default.removeItem(at: folder)
        }

        updater.checkForUpdates()
        try await waitUntil { updater.availableRelease != nil && window.attachedSheet != nil }
        let initialSheet = try #require(window.attachedSheet)

        try await waitUntil {
            NSApp.windows.allSatisfy { $0 === window || $0.attachedSheet == nil }
        }

        updater.startInstall()
        try await waitUntil {
            launchAttempts.withLock { $0 } == 1
                && !model.isShuttingDown
                && window.attachedSheet != nil
                && window.attachedSheet !== initialSheet
        }

        #expect(launchAttempts.withLock { $0 } == 1)
        #expect(!model.isShuttingDown)
        #expect(updater.isSheetPresented)
        #expect(updater.phase == .failed(UpdateError.swapHelperFailed.localizedDescription))
        await model.shutDown()
    }
}

@MainActor
private func hostUpdateSheet(for updater: Updater) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.contentView = NSHostingView(
        rootView: Color.clear
            .frame(width: 320, height: 220)
            .modifier(UpdateSheetPresenter())
            .environment(updater))
    window.orderFront(nil)
    return window
}

@MainActor
private final class InterceptingAppDelegate: NSObject, NSApplicationDelegate {
    var shouldTerminateCalls = 0
    var onShouldTerminate: (() -> NSApplication.TerminateReply)?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        shouldTerminateCalls += 1
        return onShouldTerminate?() ?? .terminateCancel
    }
}
