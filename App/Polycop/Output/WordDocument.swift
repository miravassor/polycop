// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// The transcript as a Word document, laid out as the Markdown export is: the
/// title as a heading, then each paragraph after its time in bold. macOS
/// writes the file, the same way the transcript import reads one.
enum WordDocument {
    /// Settings keys, shared with the Settings window.
    static let fontKey = "wordExportFont"
    static let sizeKey = "wordExportSize"
    /// Fonts macOS ships and every word processor knows, rather than the
    /// system font, which Word would replace with whatever it finds.
    static let fonts = ["Helvetica", "Arial", "Times New Roman", "Georgia", "Verdana"]
    /// The sizes of Word's own menu, from 8 to 18 points.
    static let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18]
    static let defaultFont = "Helvetica"
    static let defaultSize: Double = 12

    static func data(
        _ paragraphs: [Transcript.Paragraph], title: String, times: Bool = true,
        font: String = defaultFont, size: Double = defaultSize
    ) throws -> Data {
        let body = NSFont(name: font, size: size) ?? .systemFont(ofSize: size)
        let bold = NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)
        let heading = NSFontManager.shared.convert(bold, toSize: size * 1.5)
        let spaced = NSMutableParagraphStyle()
        spaced.paragraphSpacing = 10

        let document = NSMutableAttributedString(
            string: title + "\n", attributes: [.font: heading, .paragraphStyle: spaced])
        for paragraph in paragraphs {
            if times {
                document.append(
                    NSAttributedString(
                        string: paragraph.time + "  ",
                        attributes: [.font: bold, .paragraphStyle: spaced]))
            }
            document.append(
                NSAttributedString(
                    string: paragraph.text + "\n",
                    attributes: [.font: body, .paragraphStyle: spaced]))
        }
        return try document.data(
            from: NSRange(location: 0, length: document.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    }
}
