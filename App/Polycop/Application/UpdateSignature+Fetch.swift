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

    /// Fails closed unless pinned keys exist, `signatureURL` is present, and
    /// its signature verifies over `statement`. The app passes
    /// `pinnedPublicKeys`, the one list the release signing tool compares with
    /// its record; the parameter has no default so that another list can only
    /// be named at a call site, and tests pass their own. `allowsTestHosts` is
    /// for loopback tests only.
    static func verifyRelease(
        statement: Statement,
        signatureURL: URL?,
        pinnedKeys: [String],
        configuration: URLSessionConfiguration = ModelDownloader.configuration,
        allowsTestHosts: Bool = false
    ) async throws {
        let keys = try parsePublicKeys(pinnedKeys)
        guard let signatureURL else { throw Failure.missingSignature }
        _ = try statement.canonicalData()
        let signatureData = try await fetchSignature(
            from: signatureURL, configuration: configuration, allowsTestHosts: allowsTestHosts)
        try verify(signatureData: signatureData, statement: statement, keys: keys)
    }
}
