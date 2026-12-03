// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

nonisolated enum UpdateError: LocalizedError, Equatable {
    case missingDiskImage
    case noAttestation
    case wrongSize
    case checksumMismatch
    case httpFailure(Int)
    case untrustedRedirect
    case notEnoughSpace(needed: Int64, available: Int64)
    case mountFailed
    case missingAppInDiskImage
    case stagingFailed
    case invalidSignature
    case unexpectedBundleIdentifier
    case notNewerVersion
    case swapHelperFailed

    var errorDescription: String? {
        switch self {
        case .missingDiskImage:
            String(localized: "This release does not include a disk image.")
        case .noAttestation:
            String(localized: "The update has no valid build provenance attestation.")
        case .wrongSize:
            String(localized: "The downloaded update did not match the expected size.")
        case .checksumMismatch:
            String(localized: "The downloaded update did not match its checksum.")
        case .httpFailure(let code):
            String(localized: "The update could not be downloaded (code \(code)).")
        case .untrustedRedirect:
            String(localized: "The update server pointed to an unexpected address.")
        case .notEnoughSpace(let needed, let available):
            Self.notEnoughSpaceMessage(needed: needed, available: available)
        case .mountFailed:
            String(localized: "The update disk image could not be opened.")
        case .missingAppInDiskImage:
            String(localized: "The disk image did not contain Polycop.")
        case .stagingFailed:
            String(localized: "The update could not be copied from the disk image.")
        case .invalidSignature:
            String(localized: "The update's code signature is not valid.")
        case .unexpectedBundleIdentifier:
            String(localized: "The downloaded application does not belong to Polycop.")
        case .notNewerVersion:
            String(localized: "The downloaded version is not newer than the current one.")
        case .swapHelperFailed:
            String(localized: "The update helper could not start.")
        }
    }

    private static func notEnoughSpaceMessage(needed: Int64, available: Int64) -> String {
        let neededText = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
        let availableText = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
        return String(
            localized:
                "Not enough disk space for the update: \(neededText) are needed and \(availableText) are free."
        )
    }
}

/// Downloads and verifies update disk images before staging and swap.
nonisolated enum UpdateInstaller {
    enum CannotReplaceReason: Equatable, Sendable {
        case readOnlyVolume
        case translocated
        case noWritePermission
    }

    enum Installability: Equatable, Sendable {
        case canReplace
        case cannotReplace(CannotReplaceReason)
    }

    struct DownloadRequest: Sendable {
        let url: URL
        let expectedSize: Int64
        let expectedSHA256: String
        let configuration: URLSessionConfiguration
        /// Allows `127.0.0.1` and `localhost` redirects during loopback tests only.
        let allowsTestHosts: Bool

        init(
            url: URL,
            expectedSize: Int64,
            expectedSHA256: String,
            configuration: URLSessionConfiguration = ModelDownloader.configuration,
            allowsTestHosts: Bool = false
        ) {
            self.url = url
            self.expectedSize = expectedSize
            self.expectedSHA256 = expectedSHA256
            self.configuration = configuration
            self.allowsTestHosts = allowsTestHosts
        }
    }

    private static let hashingQueue = DispatchQueue(
        label: "io.github.miravassor.Polycop.updateHashing", qos: .userInitiated)

    static func installability(
        for bundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) -> Installability {
        let path = bundleURL.path(percentEncoded: false)
        if path.contains("/AppTranslocation/") { return .cannotReplace(.translocated) }
        if (try? bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        {
            return .cannotReplace(.readOnlyVolume)
        }
        let parent = bundleURL.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: parent.path(percentEncoded: false)),
            fileManager.isWritableFile(atPath: path)
        else {
            return .cannotReplace(.noWritePermission)
        }
        return .canReplace
    }

    /// Allows HTTPS downloads on GitHub release hosts. `allowsTestHosts` permits
    /// loopback URLs for automated tests only.
    static func isTrustedDownloadURL(_ url: URL, allowsTestHosts: Bool = false) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else {
            return false
        }
        if allowsTestHosts, scheme == "http" || scheme == "https",
            host == "127.0.0.1" || host == "localhost"
        {
            return true
        }
        guard scheme == "https" else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    static func download(
        _ plan: DownloadRequest,
        into folder: URL = FileManager.default.temporaryDirectory,
        availableCapacity: @Sendable (URL) -> Int64? = ModelStore.availableCapacity(of:),
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        guard isTrustedDownloadURL(plan.url, allowsTestHosts: plan.allowsTestHosts) else {
            throw UpdateError.untrustedRedirect
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let free = availableCapacity(folder), free < plan.expectedSize {
            throw UpdateError.notEnoughSpace(needed: plan.expectedSize, available: free)
        }
        let destination = folder.appending(path: "Polycop-update-\(UUID().uuidString).dmg")
        let transfer = Transfer(
            expectedSize: plan.expectedSize,
            destination: destination,
            allowsTestHosts: plan.allowsTestHosts,
            onProgress: onProgress)
        let file = try await transfer.run(url: plan.url, configuration: plan.configuration)
        do {
            try await verifyChecksum(file: file, expectedSHA256: plan.expectedSHA256)
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// Removes temporary update downloads and unmounted staging leftovers from
    /// an earlier crashed run. `PolycopUpdate-*` folders may hold a copy shown
    /// in Finder, so only stale ones are swept.
    static func sweep(
        in folder: URL = FileManager.default.temporaryDirectory,
        olderThan cutoff: Date = Date.now.addingTimeInterval(-24 * 60 * 60)
    ) {
        let manager = FileManager.default
        guard
            let entries = try? manager.contentsOfDirectory(
                atPath: folder.path(percentEncoded: false))
        else { return }
        for name in entries {
            let item = folder.appending(path: name)
            if name.hasPrefix("Polycop-update-"), name.hasSuffix(".dmg") {
                try? manager.removeItem(at: item)
            } else if name.hasPrefix("polycop-mount-") {
                let isVolume = (try? item.resourceValues(forKeys: [.isVolumeKey]).isVolume) ?? false
                if !isVolume { try? manager.removeItem(at: item) }
            } else if name.hasPrefix("PolycopUpdate-") {
                let modified =
                    (try? item.resourceValues(forKeys: [.contentModificationDateKey])
                        .contentModificationDate) ?? .distantFuture
                if modified < cutoff { try? manager.removeItem(at: item) }
            }
        }
    }

    private static func verifyChecksum(file: URL, expectedSHA256: String) async throws {
        try Task.checkCancellation()
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let digest = try await withTaskCancellationHandler {
            try await hashingQueue.run { try FileDigest.sha256(of: file, until: cancelled) }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
        try Task.checkCancellation()
        guard digest.lowercased() == expectedSHA256.lowercased() else {
            throw UpdateError.checksumMismatch
        }
    }

    /// Drives one disk image download through an ephemeral delegate session
    /// so progress, fixed headers on redirect, and size bounds are enforced.
    private final class Transfer: NSObject, URLSessionDownloadDelegate, Sendable {
        private let expectedSize: Int64
        private let destination: URL
        private let allowsTestHosts: Bool
        private let onProgress: @Sendable (Double) -> Void
        // OSAllocatedUnfairLock serializes URLSession delegate callbacks and task cancellation.
        private let reported = OSAllocatedUnfairLock(initialState: -1)
        private let waiting = OSAllocatedUnfairLock(
            initialState: CheckedContinuation<URL, any Error>?.none)
        private let running = OSAllocatedUnfairLock(initialState: RunState())

        private struct RunState {
            var cancelled = false
            var task: URLSessionDownloadTask?
        }

        init(
            expectedSize: Int64,
            destination: URL,
            allowsTestHosts: Bool,
            onProgress: @escaping @Sendable (Double) -> Void
        ) {
            self.expectedSize = expectedSize
            self.destination = destination
            self.allowsTestHosts = allowsTestHosts
            self.onProgress = onProgress
        }

        func run(url: URL, configuration: URLSessionConfiguration) async throws -> URL {
            let session = URLSession(
                configuration: configuration, delegate: self, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }

            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiting.withLock { $0 = continuation }
                    let task = session.downloadTask(with: ModelDownloader.request(for: url))
                    let started = running.withLock { state -> Bool in
                        guard !state.cancelled else { return false }
                        state.task = task
                        return true
                    }
                    if started {
                        task.resume()
                    } else {
                        task.cancel()
                        finish(.failure(CancellationError()))
                    }
                }
            } onCancel: {
                running.withLock {
                    $0.cancelled = true
                    $0.task?.cancel()
                }
            }
        }

        private func finish(_ result: Result<URL, any Error>) {
            let continuation = waiting.withLock { state -> CheckedContinuation<URL, any Error>? in
                defer { state = nil }
                return state
            }
            if let continuation {
                continuation.resume(with: result)
            } else if case .success(let file) = result {
                try? FileManager.default.removeItem(at: file)
            }
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let target = request.url,
                UpdateInstaller.isTrustedDownloadURL(target, allowsTestHosts: allowsTestHosts)
            else {
                task.cancel()
                finish(.failure(UpdateError.untrustedRedirect))
                completionHandler(nil)
                return
            }
            completionHandler(ModelDownloader.request(for: target))
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            guard totalBytesWritten <= expectedSize else {
                downloadTask.cancel()
                finish(.failure(UpdateError.wrongSize))
                return
            }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
            guard total > 0 else { return }
            let progress = min(1.0, Double(totalBytesWritten) / Double(total))
            let percent = Int(progress * 100)
            let isNew = reported.withLock { last in
                defer { last = percent }
                return percent != last
            }
            if isNew { onProgress(progress) }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            guard let http = downloadTask.response as? HTTPURLResponse else {
                finish(.failure(UpdateError.httpFailure(-1)))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                finish(.failure(UpdateError.httpFailure(http.statusCode)))
                return
            }
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                let size =
                    (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                guard Int64(size) == expectedSize else {
                    try? FileManager.default.removeItem(at: destination)
                    finish(.failure(UpdateError.wrongSize))
                    return
                }
                finish(.success(destination))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                finish(.failure(error))
            }
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: (any Error)?
        ) {
            guard let error else { return }
            finish(.failure(error))
        }
    }
}
