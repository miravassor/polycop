// SPDX-License-Identifier: GPL-3.0-or-later

import UniformTypeIdentifiers

nonisolated extension TranscriptImport {
    /// Lowercase file extensions accepted by `parse(_:extension:)`.
    static let supportedExtensions = ["txt", "docx", "srt", "vtt", "json"]

    /// File types for every extension `parse(_:extension:)` accepts. Every
    /// registered type for an extension is included so installed apps that
    /// declare a custom identifier (such as for `docx`, `srt` or `vtt`) stay
    /// selectable. macOS maps `txt` to `public.plain-text`, so plain-text
    /// subtypes such as Markdown remain selectable in the system picker and
    /// are checked by extension in `parse(_:extension:)`.
    static var readableTypes: [UTType] {
        supportedExtensions.flatMap { ext in
            let registered = UTType.types(
                tag: ext, tagClass: .filenameExtension, conformingTo: .data)
            if !registered.isEmpty { return registered }
            return [UTType(filenameExtension: ext)].compactMap { $0 }
        }
    }
}
