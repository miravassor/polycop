// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

nonisolated extension UpdateSignature {
    /// Downloads a `.dmg.sig` sidecar through `UpdateCheck.fetchSmallAsset`,
    /// mapping HTTP 404 to `.missingSignature` and oversize bodies to
    /// `.invalidSignature`. `allowsTestHosts` is for loopback tests only.
    static func fetchSignature(
        from url: URL,
        configuration: URLSessionConfiguration = ModelDownloader.configuration,
        allowsTestHosts: Bool = false
    ) async throws -> Data {
        do {
            return try await UpdateCheck.fetchSmallAsset(
                from: url, maxBytes: maxFileSize, configuration: configuration,
                allowsTestHosts: allowsTestHosts)
        } catch UpdateCheck.Failure.unavailable(404) {
            throw Failure.missingSignature
        } catch is UpdateCheck.SmallAssetTooLarge {
            throw Failure.invalidSignature
        }
    }

    /// Fails closed unless pinned keys exist, a `.dmg.sig` asset is present,
    /// and its signature verifies over the canonical statement for `release`
    /// and `digest`. `allowsTestHosts` is for loopback tests only.
    static func verifyRelease(
        _ release: UpdateCheck.Release,
        digest: String,
        pinnedKeys: [String] = pinnedPublicKeys,
        configuration: URLSessionConfiguration = ModelDownloader.configuration,
        allowsTestHosts: Bool = false
    ) async throws {
        let keys = try parsePublicKeys(pinnedKeys)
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
        let signatureData = try await fetchSignature(
            from: signatureURL, configuration: configuration, allowsTestHosts: allowsTestHosts)
        try verify(signatureData: signatureData, statement: statement, keys: keys)
    }
}
