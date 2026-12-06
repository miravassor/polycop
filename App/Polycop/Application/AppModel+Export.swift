// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

// MARK: Export

extension AppModel {
    /// The file the last export wrote, while it is still there. An export is
    /// a copy to share or keep, made anew each time and never updated: the
    /// corrections live in the library.
    func lastExport(of entry: Entry) -> URL? {
        entry.saved.first.flatMap {
            FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) ? $0 : nil
        }
    }

    /// The files exported from it that are still where they were written.
    func existingExports(of entry: Entry) -> [URL] {
        entry.saved.filter {
            FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
        }
    }

    /// Writes the transcript where the user chose. The save panel is what
    /// asks before replacing a file, so what it returns is written as it is.
    func export(_ id: Entry.ID, to destination: URL) {
        guard !isShuttingDown, let entry = entry(id), !entry.paragraphs.isEmpty else { return }
        failure = nil
        if entryFailure?.id == id { entryFailure = nil }
        let output: (suffix: String, contents: Data)
        do {
            output = try exportContent(of: entry)
        } catch {
            Log.persistence.error("an export could not be built: \(error, privacy: .private)")
            entryFailure = EntryFailure(id: id, message: error.localizedDescription)
            return
        }
        // Earlier versions update an export they find unchanged, by digest.
        let digest = Transcript.digest(output.contents)
        do {
            let file = try Transcript.write(output.contents, suffix: output.suffix, as: destination)
            updateEntry(id) {
                $0.saved = [file]
                $0.savedDigests = [digest]
                $0.isSaved = true
            }
            // Written again where an earlier one was, it leaves the record's
            // exports as they were: the page looks for them again.
            fileChanges.note()
        } catch {
            Log.persistence.error("an export could not be written: \(error, privacy: .private)")
            entryFailure = EntryFailure(id: id, message: error.localizedDescription)
        }
    }

    /// Makes this format the transcript's export, then writes it.
    func export(
        _ id: Entry.ID, as format: Transcript.Format, times: Bool, to destination: URL
    ) {
        if let entry = entry(id), entry.exportFormat != format || entry.exportsTimes != times {
            setExport(format, times: times, for: id)
        }
        export(id, to: destination)
    }

    private func exportContent(of entry: Entry) throws -> (suffix: String, contents: Data) {
        let format = entry.exportFormat
        let contents: Data
        switch format {
        case .subtitles:
            // The model's own words and timings, which corrections do not change.
            contents = Data(Transcript.subRip(entry.shown).utf8)
        case .plainText:
            contents = Data(
                Transcript.plainText(exportParagraphs(of: entry), times: entry.exportsTimes).utf8)
        case .markdown:
            let title = Transcript.suggestedName(
                for: entry.name, of: entry.recording, partial: entry.isPartial)
            contents = Data(
                Transcript.markdown(
                    exportParagraphs(of: entry), title: title, times: entry.exportsTimes
                ).utf8)
        case .word:
            let title = Transcript.suggestedName(
                for: entry.name, of: entry.recording, partial: entry.isPartial)
            contents = try WordDocument.data(
                exportParagraphs(of: entry), title: title, times: entry.exportsTimes,
                font: defaults.string(forKey: WordDocument.fontKey) ?? WordDocument.defaultFont,
                size: defaults.object(forKey: WordDocument.sizeKey) as? Double
                    ?? WordDocument.defaultSize)
        }
        return (suffix: format.suffix, contents: contents)
    }

    private func exportParagraphs(of entry: Entry) -> [Transcript.Paragraph] {
        var paragraphs = entry.paragraphs
        guard entry.removesHesitations == true, Hesitations.cover(entry) else { return paragraphs }
        for index in paragraphs.indices {
            paragraphs[index].text = Hesitations.removed(from: paragraphs[index].text)
        }
        // A paragraph that was only "Euh." would export as a bare time.
        paragraphs.removeAll { $0.text.isEmpty }
        return paragraphs
    }
}
