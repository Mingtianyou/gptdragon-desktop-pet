import AppKit
import PDFKit

enum WordPDF {
    static func supports(_ url: URL) -> Bool {
        ["docx", "doc", "rtf", "html", "htm", "txt", "md"].contains(url.pathExtension.lowercased())
    }

    /// The result is true when the exported PDF should be reviewed before saving.
    static func export(_ source: URL, to target: URL) throws -> Bool {
        let ext = source.pathExtension.lowercased()
        let docType: NSAttributedString.DocumentType
        switch ext {
        case "docx": docType = .officeOpenXML
        case "doc": docType = .docFormat
        case "rtf": docType = .rtf
        case "html", "htm": docType = .html
        default: docType = .plain
        }
        var attributes: NSDictionary?
        let document: NSAttributedString
        if docType == .plain {
            let text = try String(contentsOf: source, encoding: .utf8)
            document = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5),
                .foregroundColor: NSColor.black
            ])
        } else {
            document = try NSAttributedString(url: source,
                                              options: [.documentType: docType],
                                              documentAttributes: &attributes)
        }
        guard document.length > 0 else { throw ShelfConversionFailure.unreadable(source) }

        let paper = attributes?[NSAttributedString.DocumentAttributeKey.paperSize] as? NSSize
        var page = CGRect(origin: .zero, size: paper.flatMap { candidate in
            (144...2_880).contains(candidate.width) && (144...2_880).contains(candidate.height) ? candidate : nil
        } ?? NSSize(width: 595.28, height: 841.89))
        let available = page.insetBy(dx: 42, dy: 42)
        let rendered = CGContext(target as CFURL, mediaBox: &page, nil)
        guard let context = rendered else { throw CocoaError(.fileWriteUnknown) }
        defer { context.closePDF() }

        var needsReview = ext == "docx" ? hasComplexLayout(in: source) : false
        let string = document.string as NSString
        var offset = 0
        repeat {
            let rest = NSRange(location: offset, length: string.length - offset)
            let pageBreak = string.range(of: "\u{000C}", options: [], range: rest)
            let end = pageBreak.location == NSNotFound ? string.length : pageBreak.location
            let segment = document.attributedSubstring(from: NSRange(location: offset, length: end - offset))
            try draw(segment, in: available, on: context, pageHeight: page.height)
            if end == string.length { break }
            needsReview = true
            offset = end + 1
        } while offset <= string.length
        return needsReview
    }

    private static func draw(_ text: NSAttributedString, in region: CGRect, on context: CGContext,
                             pageHeight: CGFloat) throws {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let count = layout.numberOfGlyphs
        var end = 0
        repeat {
            let next = try autoreleasepool { () -> Int in
                let box = NSTextContainer(size: region.size)
                box.lineFragmentPadding = 0
                layout.addTextContainer(box)
                layout.ensureLayout(for: box)
                let range = layout.glyphRange(for: box)
                guard range.location == end, NSMaxRange(range) > end || count == 0 else {
                    throw ShelfConversionFailure.failedWordExport
                }

                context.beginPDFPage(nil)
                context.saveGState()
                context.translateBy(x: 0, y: pageHeight)
                context.scaleBy(x: 1, y: -1)
                context.clip(to: region)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                layout.drawBackground(forGlyphRange: range, at: region.origin)
                layout.drawGlyphs(forGlyphRange: range, at: region.origin)
                NSGraphicsContext.restoreGraphicsState()
                context.restoreGState()
                context.endPDFPage()
                return NSMaxRange(range)
            }
            end = next
        } while end < count
    }

    private static func hasComplexLayout(in source: URL) -> Bool {
        // Inspect the source XML so elements discarded by the importer still trigger review.
        // macOS's unzip reads only this archive member and never extracts to the filesystem.
        let unzip = Process()
        let output = Pipe()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", source.path, "word/document.xml"]
        unzip.standardOutput = output
        unzip.standardError = FileHandle.nullDevice
        let input = output.fileHandleForReading
        defer { try? input.close() }
        do {
            try unzip.run()
            let budget = 8 * 1024 * 1024
            var xml = Data()
            while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
                xml.append(chunk)
                if xml.count > budget {
                    try? input.close()
                    if unzip.isRunning { unzip.terminate() }
                    return true
                }
            }
            unzip.waitUntilExit()
            guard unzip.terminationStatus == 0 else { return true }
            let layout = WordLayoutElements()
            let parser = XMLParser(data: xml)
            parser.shouldProcessNamespaces = true
            parser.delegate = layout
            return !parser.parse() || layout.needsReview
        } catch {
            if unzip.isRunning { unzip.terminate() }
            return true
        }
    }
}

private final class WordLayoutElements: NSObject, XMLParserDelegate {
    private static let complexElements: Set<String> = [
        "tbl", "drawing", "pict", "object", "txbxContent", "AlternateContent",
        "headerReference", "footerReference", "footnoteReference", "endnoteReference",
        "pageBreakBefore", "ins", "del"
    ]
    private var sections = 0
    private(set) var needsReview = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "sectPr" {
            sections += 1
            needsReview = needsReview || sections > 1
        }
        if Self.complexElements.contains(name) || (name == "cols" && (Int(attributes["w:num"] ?? "") ?? 1) > 1) {
            needsReview = true
        }
        if needsReview { parser.abortParsing() }
    }
}
