// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

nonisolated extension UpdateSignature {
    struct FetchPolicy: Sendable {
        let configuration: URLSessionConfiguration
        /// Allows loopback URLs during automated tests only.
        let allowsTestHosts: Bool

        static let live = FetchPolicy(
            configuration: ModelDownloader.configuration, allowsTestHosts: false)
    }

    /// Downloads a `.dmg.sig` sidecar over an ephemeral session with fixed
    /// headers, enforcing GitHub hosts on redirects and stopping before reading
    /// more than `maxFileSize` bytes.
    static func fetchSignature(
        from url: URL,
        policy: FetchPolicy = .live
    ) async throws -> Data {
        guard UpdateInstaller.isTrustedDownloadURL(url, allowsTestHosts: policy.allowsTestHosts)
        else {
            throw Failure.untrustedRedirect
        }
        let delegate = UpdateCheck.GitHubAssetRedirectDelegate(
            allowsTestHosts: policy.allowsTestHosts)
        let session = URLSession(configuration: policy.configuration)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(
            for: ModelDownloader.request(for: url), delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if (300..<400).contains(http.statusCode) { throw Failure.untrustedRedirect }
        if http.statusCode == 404 { throw Failure.missingSignature }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.unavailable(http.statusCode)
        }
        if http.expectedContentLength > Int64(maxFileSize) {
            throw Failure.invalidSignature
        }
        var data = Data()
        data.reserveCapacity(maxFileSize)
        for try await byte in bytes {
            if data.count >= maxFileSize { throw Failure.invalidSignature }
            data.append(byte)
        }
        return data
    }

    /// Fails closed unless pinned keys exist, `release` is strictly newer than
    /// `currentVersion`, a `.dmg.sig` asset is present, and its signature
    /// verifies over the canonical statement for `release` and `digest`.
    static func verifyRelease(
        _ release: UpdateCheck.Release,
        digest: String,
        currentVersion: String,
        pinnedKeys: [String] = pinnedPublicKeys,
        policy: FetchPolicy = .live
    ) async throws {
        let keys = try parsePublicKeys(pinnedKeys)
        guard UpdateCheck.isNewer(release.version, than: currentVersion) else {
            throw Failure.notNewerVersion
        }
        guard let asset = release.asset, let signatureURL = asset.signatureURL else {
            throw Failure.missingSignature
        }
        let statement = Statement(
            repositoryID: UpdateCheck.repositoryID,
            tag: release.tag,
            version: release.version,
            assetName: asset.name,
            assetSize: asset.size,
            sha256: digest.lowercased())
        _ = try statement.canonicalData()
        let signatureData = try await fetchSignature(from: signatureURL, policy: policy)
        try verify(signatureData: signatureData, statement: statement, keys: keys)
    }
}
