// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// Verifies detached P-256 release signatures against public keys pinned in the
/// app, over a canonical statement naming the repository, tag, version, disk
/// image name, exact size, and SHA-256 digest.
///
/// Compiled into both Polycop and `Tools/release-signer.swift` so signing and
/// verification share one canonical statement and signature parser.
nonisolated enum UpdateSignature {
    static let maxFileSize = 512
    static let statementHeader = "polycop-release-v1"
    static let signatureHeader = "polycop-sig-v1"
    static let algorithmName = "p256"
    static let rawSignatureByteCount = 64
    static let base64SignatureLength = 88

    /// Base64-encoded DER SubjectPublicKeyInfo P-256 public keys: the primary
    /// Secure Enclave key, then the offline backup key. With none, every update
    /// is refused.
    static let pinnedPublicKeys: [String] = [
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEQhMcbOtlFp62FNFvHNvEyIR1quu9jR2vH7tMtY1Iq7sKqEQP5pL3CduAi1XVKnHS+Rlm1SmetnJeI+2yabWnAw==",
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEOPCWvl4xpTxFJMVjEnM1pbLpqpsafJq1rnlHtm63JrNrLQGZp16miI6kKrEQi17lOtQEcxPrw4k09LCM5nZU+A==",
    ]

    struct Statement: Equatable, Sendable {
        let repositoryID: Int
        let tag: String
        let version: String
        let assetName: String
        let assetSize: Int64
        let sha256: String

        func canonicalData() throws -> Data {
            guard repositoryID > 0, assetSize > 0,
                UpdateSignature.isSafeFieldValue(tag),
                UpdateSignature.isSafeFieldValue(version),
                UpdateSignature.isSafeFieldValue(assetName),
                tag == "v\(version)",
                assetName == "Polycop-\(version).dmg",
                UpdateSignature.isCanonicalSHA256(sha256)
            else {
                throw Failure.invalidSignature
            }
            let text =
                "\(UpdateSignature.statementHeader)\n"
                + "repository_id=\(repositoryID)\n"
                + "tag=\(tag)\n"
                + "version=\(version)\n"
                + "asset=\(assetName)\n"
                + "size=\(assetSize)\n"
                + "sha256=\(sha256)\n"
            return Data(text.utf8)
        }
    }

    enum Failure: LocalizedError, Equatable {
        case noPinnedKeys
        case missingSignature
        case invalidSignature

        var errorDescription: String? {
            switch self {
            case .noPinnedKeys:
                String(
                    localized:
                        "The update could not be verified because no release signing keys are configured."
                )
            case .missingSignature, .invalidSignature:
                String(localized: "The update has no valid release signature.")
            }
        }
    }

    static func formatSignature(_ signature: P256.Signing.ECDSASignature) -> String {
        "\(signatureHeader) \(algorithmName) \(signature.rawRepresentation.base64EncodedString())\n"
    }

    /// Parses `polycop-sig-v1 p256` signature lines within `maxFileSize` bytes.
    /// Lines whose first two words are not `polycop-sig-v1 p256` are skipped so
    /// the format can grow with new versions or algorithms without a new asset;
    /// any blank line, leading space, carriage return, or malformed
    /// `polycop-sig-v1 p256` line refuses the whole file, and at least one
    /// `polycop-sig-v1 p256` line must be present.
    static func parseSignatures(_ data: Data) throws -> [P256.Signing.ECDSASignature] {
        guard !data.isEmpty, data.count <= maxFileSize,
            let text = String(data: data, encoding: .utf8),
            !text.contains("\r")
        else {
            throw Failure.invalidSignature
        }
        let body = text.hasSuffix("\n") ? String(text.dropLast()) : text
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { throw Failure.invalidSignature }
        let signatures = try lines.compactMap(parseSignatureLine)
        guard !signatures.isEmpty else { throw Failure.invalidSignature }
        return signatures
    }

    private static func parseSignatureLine(_ line: Substring) throws -> P256.Signing.ECDSASignature?
    {
        guard !line.isEmpty else { throw Failure.invalidSignature }
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        guard !parts[0].isEmpty else { throw Failure.invalidSignature }
        guard parts.count >= 2,
            parts[0] == Substring(signatureHeader),
            parts[1] == Substring(algorithmName)
        else {
            return nil
        }
        guard parts.count == 3 else { throw Failure.invalidSignature }
        let encoded = String(parts[2])
        guard encoded.count == base64SignatureLength,
            let raw = Data(base64Encoded: encoded),
            raw.count == rawSignatureByteCount,
            raw.base64EncodedString() == encoded,
            let signature = try? P256.Signing.ECDSASignature(rawRepresentation: raw)
        else {
            throw Failure.invalidSignature
        }
        return signature
    }

    static func parsePublicKeys(_ encoded: [String]) throws -> [P256.Signing.PublicKey] {
        guard !encoded.isEmpty else { throw Failure.noPinnedKeys }
        return try encoded.map { value in
            guard !value.isEmpty,
                let der = Data(base64Encoded: value),
                der.base64EncodedString() == value,
                let key = try? P256.Signing.PublicKey(derRepresentation: der)
            else {
                throw Failure.invalidSignature
            }
            return key
        }
    }

    static func verify(
        signatureData: Data,
        statement: Statement,
        pinnedKeys: [String]
    ) throws {
        let keys = try parsePublicKeys(pinnedKeys)
        try verify(signatureData: signatureData, statement: statement, keys: keys)
    }

    static func verify(
        signatureData: Data,
        statement: Statement,
        keys: [P256.Signing.PublicKey]
    ) throws {
        guard !keys.isEmpty else { throw Failure.noPinnedKeys }
        let payload = try statement.canonicalData()
        let signatures = try parseSignatures(signatureData)
        let verified = signatures.contains { signature in
            keys.contains { $0.isValidSignature(signature, for: payload) }
        }
        guard verified else { throw Failure.invalidSignature }
    }

    static func fingerprint(of publicKey: P256.Signing.PublicKey) -> String {
        let digest = SHA256.hash(data: publicKey.derRepresentation)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func isSafeFieldValue(_ value: String) -> Bool {
        !value.isEmpty
            && value.unicodeScalars.allSatisfy { scalar in
                scalar.isASCII && scalar.value >= 0x21 && scalar.value <= 0x7E
            }
    }

    private static func isCanonicalSHA256(_ value: String) -> Bool {
        value.count == 64
            && value.unicodeScalars.allSatisfy { scalar in
                (scalar.value >= 0x30 && scalar.value <= 0x39)
                    || (scalar.value >= 0x61 && scalar.value <= 0x66)
            }
    }
}
