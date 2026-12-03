import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

struct ShelfConversionInput {
    let folder: ShelfReceiveFolder
    let files: [URL]
    let missed: Int
}

private final class ShelfPromiseCollection {
    private let lock = NSLock()
    private var received = 0
    private var files: [URL] = []
    private var expected: Int?
    private var completion: ((ShelfConversionInput) -> Void)?
    let folder: ShelfReceiveFolder

    init(folder: ShelfReceiveFolder, completion: @escaping (ShelfConversionInput) -> Void) {
        self.folder = folder
        self.completion = completion
    }

    func record(_ url: URL?) {
        lock.lock()
        received += 1
        if let url { files.append(url) }
        finishWhenReady()
        lock.unlock()
    }

    func seal(expected: Int) {
        lock.lock()
        self.expected = expected
        finishWhenReady()
        lock.unlock()
    }

    func expire() {
        lock.lock()
        finishWhenReady(expired: true)
        lock.unlock()
    }

    private func finishWhenReady(expired: Bool = false) {
        guard let expected, expired || received >= expected, let completion else { return }
        self.completion = nil
        let input = ShelfConversionInput(folder: folder, files: files, missed: max(0, expected - files.count))
        DispatchQueue.main.async { completion(input) }
    }
}

enum ShelfConversionReceiver {
    private static let queue = DispatchQueue(label: "local.codex.gptdragon.convert-input", qos: .utility)
    private static let promises: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    static func receive(_ pasteboard: NSPasteboard, completion: @escaping (ShelfConversionInput) -> Void) -> Bool {
        guard let folder = try? ShelfReceiveFolder() else { return false }
        let urls = FileShelfStorage.droppedURLs(pasteboard)
        if !urls.isEmpty {
            queue.async {
                let files = urls.enumerated().compactMap { index, url -> URL? in
                    guard FileShelfStorage.isFile(url) else { return nil }
                    return try? {
                        let item = folder.url.appendingPathComponent(String(index), isDirectory: true)
                        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: false)
                        let target = item.appendingPathComponent(url.lastPathComponent)
                        try FileManager.default.copyItem(at: url, to: target)
                        return target
                    }()
                }
                DispatchQueue.main.async { completion(.init(folder: folder, files: files, missed: urls.count - files.count)) }
            }
            return true
        }
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        if !receivers.isEmpty {
            let collection = ShelfPromiseCollection(folder: folder, completion: completion)
            var expected = 0
            for receiver in receivers {
                receiver.receivePromisedFiles(atDestination: folder.url, options: [:], operationQueue: promises) { url, error in
                    let valid = error == nil && url.deletingLastPathComponent().standardizedFileURL == folder.url.standardizedFileURL
                        && FileShelfStorage.isFile(url)
                    collection.record(valid ? url : nil)
                }
                expected += max(1, receiver.fileNames.isEmpty ? receiver.fileTypes.count : receiver.fileNames.count)
            }
            collection.seal(expected: expected)
            queue.asyncAfter(deadline: .now() + 45) { [weak collection] in collection?.expire() }
            return true
        }
        let images: [(NSPasteboard.PasteboardType, String)] = [(.png, "png"), (.tiff, "tiff")]
        guard let (type, ext) = images.first(where: { pasteboard.types?.contains($0.0) == true }),
              let data = pasteboard.data(forType: type), !data.isEmpty else { return false }
        queue.async {
            let file = folder.url.appendingPathComponent("拖入图片.\(ext)")
            let files = (try? data.write(to: file, options: .atomic)) != nil ? [file] : []
            DispatchQueue.main.async { completion(.init(folder: folder, files: files, missed: files.isEmpty ? 1 : 0)) }
        }
        return true
    }
}

enum ShelfConversionFormat: String, CaseIterable {
    case mergedPDF = "合并为一个 PDF"
    case pdf = "PDF"
    case png = "PNG"
    case jpeg = "JPEG"
    case original = "暂存原件"

    private var fileExtension: String { self == .jpeg ? "jpg" : (self == .mergedPDF ? "pdf" : rawValue.lowercased()) }

    static func isImage(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    func supports(_ url: URL) -> Bool {
        let image = Self.isImage(url)
        switch self {
        case .mergedPDF: return image
        case .pdf: return image || url.pathExtension.lowercased() == "docx"
        case .png: return image && url.pathExtension.lowercased() != "png"
        case .jpeg: return image && !["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        case .original: return true
        }
    }

    func title(batch: Bool) -> String { self == .pdf && batch ? "各自转为 PDF" : rawValue }

    func output(for input: URL, in directory: URL) -> URL {
        directory.appendingPathComponent(input.deletingPathExtension().lastPathComponent).appendingPathExtension(fileExtension)
    }
}

enum ShelfConversionFailure: LocalizedError {
    case unreadable(URL)
    case failedWordExport

    var errorDescription: String? {
        switch self {
        case .unreadable(let url): return "无法读取 \(url.lastPathComponent)"
        case .failedWordExport: return "Word 文档未成功导出，请检查文件"
        }
    }
}

enum ShelfConverter {
    static func imagePDF(_ files: [URL], to target: URL, progress: (Int) -> Void) throws {
        guard !files.isEmpty, let pdf = CGContext(target as CFURL, mediaBox: nil, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { pdf.closePDF() }
        for (index, file) in files.enumerated() {
            try autoreleasepool {
                let image = try decodedImage(file, maxPixels: 6000)
                var page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
                if image.width > image.height { page.size = CGSize(width: 841.89, height: 595.28) }
                let mediaBox = Data(bytes: &page, count: MemoryLayout<CGRect>.size)
                pdf.beginPDFPage([kCGPDFContextMediaBox: mediaBox] as CFDictionary)
                pdf.setFillColor(CGColor(gray: 1, alpha: 1))
                pdf.fill(page)
                let area = page.insetBy(dx: 24, dy: 24)
                let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
                let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
                pdf.interpolationQuality = .high
                pdf.draw(image, in: CGRect(x: page.midX - width / 2, y: page.midY - height / 2, width: width, height: height))
                pdf.endPDFPage()
            }
            progress(index + 1)
        }
    }

    static func writeImage(_ file: URL, to target: URL, format: ShelfConversionFormat) throws {
        let image = try decodedImage(file)
        let type: UTType = format == .png ? .png : .jpeg
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let options = format == .jpeg
            ? [kCGImageDestinationLossyCompressionQuality: 0.92,
               kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1)] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func decodedImage(_ file: URL, maxPixels: Int? = nil) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = info[kCGImagePropertyPixelWidth as String] as? Int,
              let height = info[kCGImagePropertyPixelHeight as String] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(maxPixels ?? max(width, height), max(width, height))
              ] as CFDictionary) else { throw ShelfConversionFailure.unreadable(file) }
        return image
    }

}

final class ShelfConversionView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private struct WordReview {
        let source: URL
        let pdf: URL
    }

    private static let queue = DispatchQueue(label: "local.codex.gptdragon.convert", qos: .utility)
    private static let rowType = NSPasteboard.PasteboardType("local.codex.gptdragon.pdf-page")
    private let input: ShelfConversionInput
    private var files: [URL]
    private var formats: [ShelfConversionFormat] = []
    private var failures: [URL: String] = [:]
    private var running = false
    private var reviews: [WordReview] = []
    private var reviewOutput: ShelfReceiveFolder?
    private var preview: PDFView?
    private var reviewSaveFailed = false
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let title = NSTextField(labelWithString: "转换格式")
    private let status = NSTextField(labelWithString: "")
    private let options = NSPopUpButton(frame: .zero, pullsDown: false)
    private let submit = ShelfConvertButton(title: "转换", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let skipButton = NSButton(title: "跳过", target: nil, action: nil)
    var close: (() -> Void)?
    var sizeChanged: (() -> Void)?
    var importFiles: (([URL], @escaping (Set<URL>) -> Void) -> Void)?
    var finished: ((Int) -> Void)?
    private var showsStatus: Bool { running || format == .mergedPDF || !failures.isEmpty || input.missed != 0 }

    var preferredSize: NSSize {
        NSSize(width: 258, height: reviews.isEmpty ? (showsStatus ? 83 : 68) + CGFloat(min(4, files.count)) * table.rowHeight : 352)
    }
    private var format: ShelfConversionFormat? {
        let index = options.indexOfSelectedItem
        return formats.indices.contains(index) ? formats[index] : nil
    }

    init(_ input: ShelfConversionInput) {
        self.input = input
        files = input.files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        super.init(frame: .zero)
        title.font = GlassMetrics.heading
        status.font = .systemFont(ofSize: 10, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        options.target = self
        options.action = #selector(changeFormat)
        options.controlSize = .small
        options.font = .systemFont(ofSize: 11, weight: .medium)
        options.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(cancel)
        submit.target = self
        submit.action = #selector(beginConversion)
        submit.controlSize = .small
        submit.isBordered = false
        submit.font = .systemFont(ofSize: 11, weight: .semibold)
        skipButton.isBordered = false
        skipButton.font = .systemFont(ofSize: 11)
        skipButton.target = self
        skipButton.action = #selector(skipReview)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("conversion-file"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.rowHeight = 30
        table.intercellSpacing = .zero
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([Self.rowType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = table
        for view in [title, options, status, scroll, submit, closeButton, skipButton] { addSubview(view) }
        reloadFormats()
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 13, y: bounds.height - 25, width: max(0, bounds.width - 45), height: 17)
        closeButton.frame = NSRect(x: bounds.width - 31, y: bounds.height - 29, width: 23, height: 22)
        let reviewing = !reviews.isEmpty
        let inset = GlassMetrics.inset
        options.frame = NSRect(x: inset, y: 8, width: max(0, bounds.width - 120), height: 24)
        let rowOrigin: CGFloat = showsStatus ? 52 : 37
        scroll.frame = NSRect(x: 8, y: rowOrigin, width: max(0, bounds.width - 16), height: max(0, bounds.height - rowOrigin - 31))
        status.frame = reviewing
            ? NSRect(x: 13, y: bounds.height - 43, width: max(0, bounds.width - 26), height: 13)
            : NSRect(x: 13, y: 34, width: max(0, bounds.width - 26), height: 15)
        submit.frame = NSRect(x: bounds.width - 105, y: 8, width: 93, height: 24)
        skipButton.frame = NSRect(x: inset, y: 8, width: 46, height: 24)
        preview?.frame = NSRect(x: 9, y: 39, width: max(0, bounds.width - 18), height: max(0, bounds.height - 89))
    }

    private func reloadFormats(preferred: ShelfConversionFormat? = nil) {
        formats = ShelfConversionFormat.allCases.filter { candidate in
            if candidate == .mergedPDF { return files.count > 1 && files.allSatisfy(candidate.supports) }
            return files.contains(where: candidate.supports)
        }
        options.removeAllItems()
        let source = files.count == 1
            ? (files[0].pathExtension.lowercased() == "docx" ? "Word" : files[0].pathExtension.uppercased()) : ""
        for format in formats {
            let target = format.title(batch: files.count > 1)
            options.addItem(withTitle: source.isEmpty || format == .original ? target : "\(source) → \(target)")
        }
        if let preferred, let index = formats.firstIndex(of: preferred) { options.selectItem(at: index) }
        refresh()
    }

    private func refresh() {
        let reviewing = !reviews.isEmpty
        scroll.isHidden = reviewing
        skipButton.isHidden = !reviewing
        options.isHidden = reviewing || running
        status.isHidden = !reviewing && !showsStatus
        if reviewing {
            refreshReview()
            return
        }
        title.stringValue = "转换格式"
        preview?.removeFromSuperview()
        preview = nil
        options.isEnabled = !running && !formats.isEmpty
        // Keep format selection available if a pass failed, including the option to save the originals.
        submit.isEnabled = !running && !formats.isEmpty
        submit.title = format == .mergedPDF ? "合并为 PDF" : (format == .original ? "暂存原件" : "转换")
        if failures.isEmpty {
            let count = format == .mergedPDF ? "\(files.count) 页 · 拖动可排序" : "\(files.count) 个文件"
            status.stringValue = input.missed == 0 ? count : count + " · \(input.missed) 项未收到"
        } else {
            status.stringValue = files.compactMap { failures[$0] }.first ?? "请检查文件"
        }
        status.toolTip = status.stringValue
        // Put the feedback line below the file list only when there is feedback to show.
        needsLayout = true
        table.reloadData()
    }

    private func refreshReview() {
        guard let review = reviews.first else { return }
        title.stringValue = review.pdf.lastPathComponent
        title.lineBreakMode = .byTruncatingMiddle
        title.toolTip = review.pdf.lastPathComponent
        status.stringValue = reviewSaveFailed ? "未能存入，可重试" : "请核对图表和分页后再存入"
        status.toolTip = status.stringValue
        submit.title = running ? "正在存入…" : "存入中转站"
        submit.isEnabled = !running
        submit.action = #selector(saveReview)
        skipButton.isEnabled = !running
        if preview == nil {
            let view = PDFView()
            view.autoScales = true
            view.displayMode = .singlePageContinuous
            view.displayDirection = .vertical
            view.backgroundColor = .clear
            view.wantsLayer = true
            view.layer?.cornerRadius = 6
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            addSubview(view, positioned: .below, relativeTo: title)
            preview = view
        }
        if preview?.document?.documentURL != review.pdf {
            preview?.document = PDFDocument(url: review.pdf)
            preview?.goToFirstPage(nil)
        }
        needsLayout = true
    }

    @objc private func saveReview() {
        guard !running, let review = reviews.first, let importFiles, let output = reviewOutput else { return }
        running = true
        reviewSaveFailed = false
        refreshReview()
        importFiles([review.pdf]) { [weak self, output] saved in
            _ = output.url
            guard let self else { return }
            self.running = false
            if saved.contains(review.pdf) {
                self.files.removeAll { $0 == review.source }
                self.advanceReview()
            } else {
                self.reviewSaveFailed = true
                self.refreshReview()
            }
        }
    }

    @objc private func skipReview() {
        guard !running, !reviews.isEmpty else { return }
        advanceReview()
    }

    private func advanceReview() {
        reviews.removeFirst()
        reviewSaveFailed = false
        if reviews.isEmpty {
            reviewOutput = nil
            submit.action = #selector(beginConversion)
            if files.isEmpty { finished?(1); return }
            reloadFormats(preferred: .pdf)
        } else { refreshReview() }
        sizeChanged?()
    }

    @objc private func changeFormat() {
        failures.removeAll()
        refresh()
        sizeChanged?()
    }
    @objc private func cancel() { close?() }
    @objc private func removePage(_ sender: NSButton) {
        guard !running, files.indices.contains(sender.tag) else { return }
        let preferred = format
        failures.removeValue(forKey: files.remove(at: sender.tag))
        reloadFormats(preferred: preferred)
        sizeChanged?()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let file = files[row]
        let cell = NSView(frame: NSRect(x: 0, y: 0, width: column?.width ?? 253, height: table.rowHeight))
        let page = NSTextField(labelWithString: format == .mergedPDF ? String(row + 1) : "")
        page.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        page.alignment = .center
        page.textColor = .secondaryLabelColor
        page.frame = NSRect(x: 2, y: 8, width: 21, height: 14)
        let numbered = format == .mergedPDF
        let icon = NSImageView(frame: NSRect(x: numbered ? 25 : 5, y: 5, width: 20, height: 20))
        icon.image = NSWorkspace.shared.icon(forFile: file.path)
        if ShelfConversionFormat.isImage(file) {
            Self.thumbnailQueue.addOperation { [weak icon] in
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 48
                      ] as CFDictionary) else { return }
                DispatchQueue.main.async { [weak icon] in icon?.image = NSImage(cgImage: thumbnail, size: .zero) }
            }
        }
        let name = NSTextField(labelWithString: file.lastPathComponent)
        name.font = .systemFont(ofSize: 11)
        name.lineBreakMode = .byTruncatingMiddle
        name.textColor = failures[file] != nil ? .systemOrange : .labelColor
        name.toolTip = failures[file] ?? file.lastPathComponent
        let labelX: CGFloat = numbered ? 51 : 31
        name.frame = NSRect(x: labelX, y: 7, width: max(0, cell.bounds.width - labelX - (files.count > 1 ? 29 : 8)), height: 16)
        name.autoresizingMask = [.width]
        let remove = NSButton(title: "", target: self, action: #selector(removePage(_:)))
        remove.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "移除 \(file.lastPathComponent)")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        remove.isBordered = false
        remove.tag = row
        remove.isEnabled = !running
        remove.isHidden = files.count < 2
        remove.frame = NSRect(x: cell.bounds.width - 25, y: 4, width: 23, height: 22)
        remove.autoresizingMask = [.minXMargin]
        for view in [page, icon, name, remove] { cell.addSubview(view) }
        return cell
    }

    private static let thumbnailQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard !running, format == .mergedPDF else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard !running, format == .mergedPDF, info.draggingSource as? NSTableView === table else { return [] }
        table.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let from = info.draggingPasteboard.string(forType: Self.rowType).flatMap(Int.init),
              files.indices.contains(from), (0...files.count).contains(row) else { return false }
        let to = row > from ? row - 1 : row
        if from != to {
            let file = files.remove(at: from)
            files.insert(file, at: to)
            table.moveRow(at: from, to: to)
            table.reloadData(forRowIndexes: IndexSet(integersIn: min(from, to)...max(from, to)),
                             columnIndexes: IndexSet(integer: 0))
        }
        return true
    }

    @objc private func beginConversion() {
        guard !running, reviews.isEmpty, let format, let importFiles, let output = try? ShelfReceiveFolder() else { return }
        running = true
        failures.removeAll()
        refresh()
        sizeChanged?()
        submit.title = "处理中…"
        status.stringValue = "正在处理 0/\(files.count)"
        let files = self.files
        Self.queue.async { [self] in
            // Holding the view here retains the staged input until the export finishes.
            var entries: [(sources: [URL], output: URL)] = []
            var review: [WordReview] = []
            var issues: [URL: String] = [:]
            let progress: (Int) -> Void = { [weak self] page in
                DispatchQueue.main.async { self?.status.stringValue = "正在处理 \(page)/\(files.count)" }
            }
            if format == .mergedPDF {
                let target = output.url.appendingPathComponent("合并图片.pdf")
                do {
                    try ShelfConverter.imagePDF(files, to: target, progress: progress)
                    entries = [(files, target)]
                } catch let ShelfConversionFailure.unreadable(file) {
                    issues[file] = ShelfConversionFailure.unreadable(file).localizedDescription
                } catch {
                    if let file = files.first { issues[file] = "未能生成 PDF，可重试" }
                }
            } else {
                for (index, file) in files.enumerated() {
                    let directory = output.url.appendingPathComponent(String(index), isDirectory: true)
                    let target = format.output(for: file, in: directory)
                    do {
                        guard format.supports(file) else {
                            issues[file] = "\(file.lastPathComponent) 不支持此格式，可暂存原件"
                            continue
                        }
                        if format == .original {
                            entries.append(([file], file))
                        } else {
                            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                            if format == .pdf, !ShelfConversionFormat.isImage(file) {
                                if try WordPDF.export(file, to: target) {
                                    review.append(WordReview(source: file, pdf: target))
                                    progress(index + 1)
                                    continue
                                }
                            } else if format == .pdf {
                                try ShelfConverter.imagePDF([file], to: target, progress: { _ in })
                            } else {
                                try ShelfConverter.writeImage(file, to: target, format: format)
                            }
                            entries.append(([file], target))
                        }
                    } catch {
                        issues[file] = (error as? ShelfConversionFailure)?.localizedDescription ?? "未能转换 \(file.lastPathComponent)"
                    }
                    progress(index + 1)
                }
            }
            let results = entries, failed = issues, pendingReviews = review
            DispatchQueue.main.async { [self] in
                let finish: (Set<URL>) -> Void = { [self, output] saved in
                    _ = output.url
                    var completed = Set<URL>()
                    failures = failed
                    for entry in results {
                        if saved.contains(entry.output) { completed.formUnion(entry.sources) }
                        else if let first = entry.sources.first { failures[first] = "未能存入中转站，可重试" }
                    }
                    running = false
                    self.files.removeAll { completed.contains($0) }
                    if !pendingReviews.isEmpty {
                        reviews = pendingReviews
                        reviewOutput = output
                        refresh()
                        sizeChanged?()
                    } else if self.files.isEmpty {
                        finished?(saved.count)
                    } else {
                        reloadFormats(preferred: format)
                        sizeChanged?()
                    }
                }
                if results.isEmpty { finish([]) }
                else { importFiles(results.map(\.output), finish) }
            }
        }
    }
}

private final class ShelfConvertButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 0.5, dy: 1)
        let path = NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2)
        NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.16 : (isEnabled ? 0.085 : 0.035)).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(isEnabled ? 0.14 : 0.065).setStroke()
        path.stroke()
        super.draw(dirtyRect)
    }
}
