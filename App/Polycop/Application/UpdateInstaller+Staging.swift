// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import Security
import os

nonisolated extension UpdateInstaller {
    struct BundleExpectation: Sendable {
        let appName: String
        let bundleIdentifier: String
        let currentVersion: String
        let expectedVersion: String
        let replacingAppURL: URL

        init(
            appName: String = "Polycop.app",
            bundleIdentifier: String = Bundle.main.bundleIdentifier
                ?? "io.github.miravassor.Polycop",
            currentVersion: String = Bundle.main.shortVersion ?? "0",
            expectedVersion: String,
            replacingAppURL: URL = Bundle.main.bundleURL
        ) {
            self.appName = appName
            self.bundleIdentifier = bundleIdentifier
            self.currentVersion = currentVersion
            self.expectedVersion = expectedVersion
            self.replacingAppURL = replacingAppURL
        }
    }

    struct StagedUpdate: Equatable, Sendable {
        let appURL: URL
        let stagingDirectory: URL
        let version: String
    }

    private static let stagingQueue = DispatchQueue(
        label: "io.github.miravassor.Polycop.updateStaging", qos: .userInitiated)

    /// Mounts `dmg` read-only, copies the app bundle into a staging folder on
    /// the destination volume, strips any quarantine attribute, and validates
    /// its deep code signature, bundle identifier, and newer version.
    static func stageAndVerify(dmg: URL, expectation: BundleExpectation) async throws
        -> StagedUpdate
    {
        try await stagingQueue.run {
            try stageAndVerifySync(dmg: dmg, expectation: expectation)
        }
    }

    private static func stageAndVerifySync(
        dmg: URL, expectation: BundleExpectation
    ) throws -> StagedUpdate {
        let fileManager = FileManager.default
        let mountPoint = fileManager.temporaryDirectory.appending(
            path: "polycop-mount-\(UUID().uuidString)")
        try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        var isMounted = false
        defer {
            if isMounted { detach(mountPoint: mountPoint) }
            try? fileManager.removeItem(at: mountPoint)
            try? fileManager.removeItem(at: dmg)
        }
        guard
            runTool(
                "/usr/bin/hdiutil",
                arguments: [
                    "attach", "-nobrowse", "-readonly", "-noverify", "-noautoopen",
                    "-mountpoint", mountPoint.path(percentEncoded: false),
                    dmg.path(percentEncoded: false),
                ]) == 0
        else { throw UpdateError.mountFailed }
        isMounted = true

        let sourceApp = mountPoint.appending(path: expectation.appName)
        guard fileManager.fileExists(atPath: sourceApp.path(percentEncoded: false)) else {
            throw UpdateError.missingAppInDiskImage
        }
        let staging = try makeStagingDirectory(appropriateFor: expectation.replacingAppURL)
        let stagedApp = staging.appending(path: expectation.appName)
        do {
            guard
                runTool(
                    "/usr/bin/ditto",
                    arguments: [
                        sourceApp.path(percentEncoded: false),
                        stagedApp.path(percentEncoded: false),
                    ]) == 0
            else { throw UpdateError.stagingFailed }
            detach(mountPoint: mountPoint)
            isMounted = false

            removeQuarantine(at: stagedApp)
            let staged = StagedUpdate(
                appURL: stagedApp, stagingDirectory: staging, version: expectation.expectedVersion)
            try verifyStaged(staged, expectation: expectation)
            return staged
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    /// Re-verifies code signature, bundle identifier, and version of a
    /// previously staged update before swapping it into place on quit.
    static func verifyStaged(_ staged: StagedUpdate, expectation: BundleExpectation) throws {
        guard FileManager.default.fileExists(atPath: staged.appURL.path(percentEncoded: false))
        else {
            throw UpdateError.invalidSignature
        }
        try verifyCodeSignature(at: staged.appURL, expectedIdentifier: expectation.bundleIdentifier)
        _ = try verifyBundleMetadata(at: staged.appURL, expectation: expectation)
    }

    private static func makeStagingDirectory(appropriateFor targetURL: URL) throws -> URL {
        let fileManager = FileManager.default
        if let replacement = try? fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: targetURL, create: true)
        {
            return replacement
        }
        let fallback = fileManager.temporaryDirectory.appending(
            path: "PolycopUpdate-\(UUID().uuidString)")
        try fileManager.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    private static func detach(mountPoint: URL) {
        let path = mountPoint.path(percentEncoded: false)
        if runTool("/usr/bin/hdiutil", arguments: ["detach", path]) != 0 {
            _ = runTool("/usr/bin/hdiutil", arguments: ["detach", path, "-force"])
        }
    }

    private static func verifyCodeSignature(at bundleURL: URL, expectedIdentifier: String) throws {
        var staticCode: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode)
        guard created == errSecSuccess, let staticCode else {
            throw UpdateError.invalidSignature
        }
        var requirement: SecRequirement?
        let requirementText = "identifier \"\(expectedIdentifier)\"" as CFString
        let built = SecRequirementCreateWithString(requirementText, [], &requirement)
        guard built == errSecSuccess, let requirement else {
            throw UpdateError.invalidSignature
        }
        let flags = SecCSFlags(
            rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        var cfError: Unmanaged<CFError>?
        let valid = SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, &cfError)
        if valid != errSecSuccess {
            if let errorDescription = cfError?.takeRetainedValue() {
                Log.updates.error(
                    "update signature check failed (\(valid)): \(String(describing: errorDescription), privacy: .private)"
                )
            } else {
                Log.updates.error("update signature check failed (\(valid))")
            }
            if valid == errSecCSReqFailed {
                throw UpdateError.unexpectedBundleIdentifier
            }
            throw UpdateError.invalidSignature
        }
    }

    private static func verifyBundleMetadata(
        at bundleURL: URL, expectation: BundleExpectation
    ) throws -> String {
        let plistURL = bundleURL.appending(path: "Contents/Info.plist")
        let data = try Data(contentsOf: plistURL)
        guard
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
            let identifier = plist["CFBundleIdentifier"] as? String,
            identifier == expectation.bundleIdentifier
        else {
            throw UpdateError.unexpectedBundleIdentifier
        }
        guard let version = plist["CFBundleShortVersionString"] as? String,
            version == expectation.expectedVersion,
            UpdateCheck.isNewer(version, than: expectation.currentVersion)
        else {
            throw UpdateError.notNewerVersion
        }
        return version
    }

    /// Strips `com.apple.quarantine` from the bundle and every nested item,
    /// hidden files included. Internal so unit tests can verify hidden files.
    static func removeQuarantine(at root: URL) {
        _ = removexattr(root.path(percentEncoded: false), "com.apple.quarantine", XATTR_NOFOLLOW)
        guard
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil, options: [])
        else { return }
        for case let item as URL in enumerator {
            _ = removexattr(
                item.path(percentEncoded: false), "com.apple.quarantine", XATTR_NOFOLLOW)
        }
    }

    @discardableResult
    private static func runTool(_ executable: String, arguments: [String]) -> Int32 {
        let process = Process()
        let errorPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        do {
            try process.run()
            try? errorPipe.fileHandleForWriting.close()
            // Drain stderr before waiting so a chatty tool cannot block on the
            // 64 kB pipe buffer while we wait for it to exit.
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            try? errorPipe.fileHandleForReading.close()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let stderr = String(decoding: errorData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                Log.updates.error(
                    "\(executable, privacy: .public) exited \(process.terminationStatus): \(stderr, privacy: .private)"
                )
            }
            return process.terminationStatus
        } catch {
            Log.updates.error(
                "\(executable, privacy: .public) could not run: \(error, privacy: .private)")
            return -1
        }
    }
}
