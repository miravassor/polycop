// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation
import os

/// Computes the SHA-256 of a file, read in blocks because models and other
/// files can be too large to hold in memory.
nonisolated enum FileDigest {
    static func sha256(
        of file: URL, until cancelled: OSAllocatedUnfairLock<Bool>? = nil
    ) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
            if cancelled?.withLock({ $0 }) == true { throw CancellationError() }
            hasher.update(data: block)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Parses a `shasum -a 256` sidecar (`<64-hex>  [*]<filename>`) and returns
    /// the lowercased digest when the filename matches `expectedName`.
    static func parseChecksumFile(_ data: Data, expectedName: String) -> String? {
        guard data.count <= 4096, let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        let tokens = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard tokens.count == 2 else { return nil }
        let hex = tokens[0].lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            return nil
        }
        let filename = tokens[1].hasPrefix("*") ? String(tokens[1].dropFirst()) : tokens[1]
        return filename == expectedName ? hex : nil
    }
}
