import AppKit
import AVFoundation
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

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
    case cutoutPNG = "智能抠图（透明 PNG）"
    case ocrText = "提取文字（OCR）"
    case compressImage = "图片瘦身（去元数据）"
    case stitchVertical = "竖拼长图"
    case stitchHorizontal = "横拼对比图"
    case mergedPDF = "合并为一个 PDF"
    case mergePDFs = "合并多个 PDF"
    case pdfToImages = "导出逐页图片（PNG）"
    case pdfToText = "提取纯文本"
    case videoKeyframes = "提取首尾帧（PNG）"
    case videoExtractAudio = "提取纯音频（M4A）"
    case videoCompress = "视频压缩瘦身（MP4）"
    case pdf = "PDF"
    case pages = "Pages"
    case docx = "Word（DOCX）"
    case key = "Keynote"
    case pptx = "PowerPoint（PPTX）"
    case png = "PNG"
    case jpeg = "JPEG"
    case original = "暂存原件"

    var isMultiOrdered: Bool {
        switch self {
        case .mergedPDF, .mergePDFs, .stitchVertical, .stitchHorizontal: return true
        default: return false
        }
    }

    var actionLabel: String {
        switch self {
        case .cutoutPNG: return "开始抠图"
        case .ocrText, .pdfToText: return "提取文字"
        case .compressImage: return "开始瘦身"
        case .stitchVertical: return "竖拼长图"
        case .stitchHorizontal: return "横拼对比"
        case .mergedPDF, .mergePDFs: return "合并 PDF"
        case .pdfToImages: return "导出图片"
        case .videoKeyframes: return "提取首尾帧"
        case .videoExtractAudio: return "提取音频"
        case .videoCompress: return "压缩视频"
        case .original: return "暂存原件"
        default: return "转换"
        }
    }

    private var fileExtension: String {
        switch self {
        case .jpeg, .compressImage: return "jpg"
        case .mergedPDF, .mergePDFs, .pdf: return "pdf"
        case .pages: return "pages"
        case .docx: return "docx"
        case .key: return "key"
        case .pptx: return "pptx"
        case .cutoutPNG, .stitchVertical, .stitchHorizontal, .pdfToImages, .videoKeyframes, .png: return "png"
        case .ocrText, .pdfToText: return "txt"
        case .videoExtractAudio: return "m4a"
        case .videoCompress: return "mp4"
        default: return rawValue.lowercased()
        }
    }

    static func isImage(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    static func isPDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    static func isVideo(_ url: URL) -> Bool {
        ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased())
    }

    func supports(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let image = Self.isImage(url)
        let pdfFile = Self.isPDF(url)
        let video = Self.isVideo(url)
        switch self {
        case .cutoutPNG, .ocrText, .compressImage, .stitchVertical, .stitchHorizontal, .mergedPDF:
            return image
        case .mergePDFs, .pdfToImages, .pdfToText:
            return pdfFile
        case .videoKeyframes, .videoExtractAudio, .videoCompress:
            return video
        case .pdf:
            return image || ["doc", "docx", "rtf", "html", "htm", "txt", "md", "pages", "key", "ppt", "pptx"].contains(ext)
        case .pages:
            return ["doc", "docx"].contains(ext)
        case .docx:
            return ext == "pages"
        case .key:
            return ["ppt", "pptx"].contains(ext)
        case .pptx:
            return ext == "key"
        case .png:
            return image && ext != "png"
        case .jpeg:
            return image && !["jpg", "jpeg"].contains(ext)
        case .original:
            return true
        }
    }

    func title(batch: Bool) -> String {
        if self == .pdf && batch { return "各自转为 PDF" }
        return rawValue
    }

    func output(for input: URL, in directory: URL) -> URL {
        let base = input.deletingPathExtension().lastPathComponent
        switch self {
        case .cutoutPNG: return directory.appendingPathComponent("\(base)-抠图.png")
        case .ocrText: return directory.appendingPathComponent("\(base)-文字.txt")
        case .compressImage: return directory.appendingPathComponent("\(base)-瘦身.jpg")
        case .pdfToText: return directory.appendingPathComponent("\(base)-纯文本.txt")
        case .videoExtractAudio: return directory.appendingPathComponent("\(base)-音频.m4a")
        case .videoCompress: return directory.appendingPathComponent("\(base)-压缩.mp4")
        default: return directory.appendingPathComponent(base).appendingPathExtension(fileExtension)
        }
    }
}

enum ShelfConversionFailure: LocalizedError {
    case unreadable(URL)
    case office(String)
    case failedWordExport

    var errorDescription: String? {
        switch self {
        case .unreadable(let url): return "无法读取 \(url.lastPathComponent)"
        case .office(let message): return message
        case .failedWordExport: return "Word 文档未成功导出，请检查文件"
        }
    }
}

enum HeadlessOffice {
    /// Convert documents to PDF without opening Pages/Keynote whenever possible.
    /// Preserve the review decision even when rendering succeeded.
    enum Result { case ready, review, unavailable }
    static func convertToPDF(_ source: URL, to target: URL) -> Result {
        let ext = source.pathExtension.lowercased()
        if ["pages", "key"].contains(ext), extractEmbeddedPreviewPDF(from: source, to: target) {
            return .ready
        }
        if WordPDF.supports(source) {
            if let review = try? WordPDF.export(source, to: target),
               (PDFDocument(url: target)?.pageCount ?? 0) > 0 {
                return review || ext == "doc" ? .review : .ready
            }
            // This is the isolated output slot created for this conversion.
            try? FileManager.default.removeItem(at: target)
        }
        if ["doc", "docx", "ppt", "pptx", "rtf"].contains(ext),
           convertWithLibreOffice(source, to: target) {
            return .review
        }
        return .unavailable
    }

    private static func extractEmbeddedPreviewPDF(from source: URL, to target: URL) -> Bool {
        let embedded = source.appendingPathComponent("QuickLook/Preview.pdf")
        if FileManager.default.isReadableFile(atPath: embedded.path) {
            try? FileManager.default.removeItem(at: target)
            if (try? FileManager.default.copyItem(at: embedded, to: target)) != nil,
               (PDFDocument(url: target)?.pageCount ?? 0) > 0 {
                return true
            }
            try? FileManager.default.removeItem(at: target)
        }
        let unzip = Process()
        let out = Pipe()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", source.path, "QuickLook/Preview.pdf"]
        unzip.standardOutput = out
        unzip.standardError = FileHandle.nullDevice
        do {
            try unzip.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            unzip.waitUntilExit()
            guard unzip.terminationStatus == 0, data.count > 128 else { return false }
            try data.write(to: target, options: .atomic)
            if (PDFDocument(url: target)?.pageCount ?? 0) > 0 { return true }
            try? FileManager.default.removeItem(at: target)
        } catch {}
        return false
    }

    private static func convertWithLibreOffice(_ source: URL, to target: URL) -> Bool {
        let candidates = [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice"
        ]
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return false
        }
        let outDir = target.deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--headless", "--convert-to", "pdf", "--outdir", outDir.path, source.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return false }
            let generated = outDir.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
                .appendingPathExtension("pdf")
            if generated != target, FileManager.default.fileExists(atPath: generated.path) {
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: generated, to: target)
            }
            return (PDFDocument(url: target)?.pageCount ?? 0) > 0
        } catch {
            return false
        }
    }
}

enum HiddenOffice {
    static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
    static func convert(_ input:URL, to output:URL, slides:Bool) throws {
        let id = slides ? "com.apple.Keynote" : "com.apple.Pages"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { throw ShelfConversionFailure.office("未安装所需的办公应用") }
        let old = Set(NSRunningApplication.runningApplications(withBundleIdentifier:id).map(\.processIdentifier))
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.hides = true
        options.addsToRecentItems = false
        options.createsNewApplicationInstance = true
        // Pass the document at launch. A separate open event can unhide iWork.
        final class Launch: @unchecked Sendable {
            let ready = DispatchSemaphore(value: 0)
            let lock = NSLock()
            var instance: NSRunningApplication?
            var expired = false
        }
        let state = Launch()
        NSWorkspace.shared.open([input],withApplicationAt:url,configuration:options) { app,_ in
            state.lock.lock()
            defer { state.lock.unlock() }
            if state.expired {
                if let app, !old.contains(app.processIdentifier), app.isHidden { app.terminate() }
                return
            }
            state.instance = app
            state.ready.signal()
        }
        _ = state.ready.wait(timeout:.now()+15)
        state.lock.lock()
        state.expired = true
        let launched = state.instance
        state.lock.unlock()
        guard let app = launched, !old.contains(app.processIdentifier) else {
            throw ShelfConversionFailure.office("无法启动独立后台转换")
        }
        defer { if app.isHidden { app.terminate() } }
        typealias D = NSAppleEventDescriptor
        func send(_ group:String,_ action:String,_ direct:D, _ fields:[String:D] = [:]) throws -> D? {
            let e = D(eventClass:code(group),eventID:code(action),targetDescriptor:D(processIdentifier:app.processIdentifier),returnID:-1,transactionID:0)
            e.setParam(direct, forKeyword:code("----"))
            for (k,v) in fields { e.setParam(v, forKeyword:code(k)) }
            let reply: D
            do {
                reply = try e.sendEvent(options:[.waitForReply,.neverInteract,.dontRecord],timeout:90)
            } catch {
                switch (error as NSError).code {
                case -1743: throw ShelfConversionFailure.office("请在系统设置的「自动化」中允许桌宠控制" + (slides ? "Keynote" : "Pages"))
                case -1712: throw ShelfConversionFailure.office("后台转换超时，请稍后重试")
                default: throw ShelfConversionFailure.office("后台转换失败（\((error as NSError).code)）")
                }
            }
            if let n = reply.paramDescriptor(forKeyword:code("errn"))?.int32Value, n != 0 {
                if action == "getd" && [-1728,-1719,-1708].contains(n) { return nil }
                throw ShelfConversionFailure.office("后台转换未完成（\(n)）")
            }
            return reply.paramDescriptor(forKeyword:code("----"))
        }
        for _ in 0..<100 {
            if app.isFinishedLaunching && app.isHidden { break }
            if !app.isHidden { app.hide() }
            Thread.sleep(forTimeInterval:0.05)
        }
        guard app.isHidden else { throw ShelfConversionFailure.office("无法隐藏转换窗口") }
        // A Word import has no saved Pages document ID. Resolve the document
        // of this isolated worker's first window instead of asking Pages for document 1.
        let wordImport = output.pathExtension.lowercased() == "pages"
        let spec = D.record()
        spec.setDescriptor(D(typeCode:code(wordImport ? "cwin" : "docu")),forKeyword:code("want"))
        spec.setDescriptor(D.null(),forKeyword:code("from"))
        spec.setDescriptor(D(enumCode:code("indx")),forKeyword:code("form"))
        spec.setDescriptor(D(int32:1),forKeyword:code("seld"))
        guard var ref = spec.coerce(toDescriptorType:code("obj ")) else {
            throw ShelfConversionFailure.office("无法定位后台文档")
        }
        if wordImport {
            let property = D.record()
            property.setDescriptor(D(typeCode:code("prop")),forKeyword:code("want"))
            property.setDescriptor(ref,forKeyword:code("from"))
            property.setDescriptor(D(enumCode:code("prop")),forKeyword:code("form"))
            property.setDescriptor(D(typeCode:code("docu")),forKeyword:code("seld"))
            guard let field = property.coerce(toDescriptorType:code("obj ")) else {
                throw ShelfConversionFailure.office("无法定位导入的文档")
            }
            ref = field
        }
        var opened: D?
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        while app.isHidden && !app.isTerminated && ProcessInfo.processInfo.systemUptime < deadline {
            if let result = try send("core","getd",ref), result.descriptorType == code("obj ") {
                opened = wordImport ? result : ref
                break
            }
            Thread.sleep(forTimeInterval:0.15)
        }
        guard let doc = opened, app.isHidden else {
            throw ShelfConversionFailure.office("未能静默载入文档，已停止转换")
        }
        defer { _ = try? send("core","clos",doc,["savo":D(enumCode:code("no  "))]) }
        let ext = output.pathExtension.lowercased()
        if ext == "pages" || ext == "key" {
            _ = try send("core","save",doc,["kfil":D(fileURL:output)])
        } else {
            let format = ext == "pdf" ? (slides ? "Kpdf":"Ppdf") : (slides ? "Kppt":"Pwrd")
            _ = try send(slides ? "Knst":"Pgst","expo",doc,[slides ? "kfil":"pfil":D(fileURL:output),"exft":D(enumCode:code(format))])
        }
    }
}

enum NativeOffice {
    static func convert(_ source: URL, to target: URL) throws {
        let slides = ["key","ppt","pptx"].contains(source.pathExtension.lowercased())
        let app = slides ? "Keynote" : "Pages"
        let ext = target.pathExtension.lowercased()
        guard ext == "pdf" || (slides ? ["key","pptx"] : ["pages","docx"]).contains(ext)
        else { throw ShelfConversionFailure.office("不支持这种组合") }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw ShelfConversionFailure.office("目标已存在") }

        // Never open an original that might already be open in the user's editor.
        let scratch = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let input = scratch.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: input)
        try HiddenOffice.convert(input, to: target, slides: slides)
        guard FileShelfStorage.isFile(target),
              (ext != "pdf" || (PDFDocument(url: target)?.pageCount ?? 0) > 0) else {
            throw ShelfConversionFailure.office(app + " 未能在后台导出文档")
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

    static func cutoutForeground(_ file: URL, to target: URL) throws {
        guard #available(macOS 14.0, *) else {
            throw ShelfConversionFailure.office("智能抠图需要 macOS 14 或更高版本")
        }
        let cgImage = try decodedImage(file, maxPixels: 3200)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        guard let result = request.results?.first else {
            throw ShelfConversionFailure.office("未识别到前景主体")
        }
        let maskBuffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        let inputCI = CIImage(cgImage: cgImage)
        let maskCI = CIImage(cvPixelBuffer: maskBuffer)
        let transparent = CIImage(color: .clear).cropped(to: inputCI.extent)
        guard let filter = CIFilter(name: "CIBlendWithMask") else { throw CocoaError(.fileWriteUnknown) }
        filter.setValue(inputCI, forKey: kCIInputImageKey)
        filter.setValue(transparent, forKey: kCIInputBackgroundImageKey)
        filter.setValue(maskCI, forKey: kCIInputMaskImageKey)
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let outputCI = filter.outputImage,
              let outCG = context.createCGImage(outputCI, from: inputCI.extent) else {
            throw ShelfConversionFailure.office("抠图渲染失败")
        }
        try writePNG(outCG, to: target)
    }

    static func recognizeText(_ file: URL, to target: URL) throws -> String {
        let cgImage = try decodedImage(file, maxPixels: 4000)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ShelfConversionFailure.office("未识别到文字") }
        try Data(text.utf8).write(to: target, options: .atomic)
        return text
    }

    static func compressImage(_ file: URL, to target: URL) throws -> URL {
        let image = try decodedImage(file, maxPixels: 2200)
        let hasAlpha = imageHasTransparency(image)
        if hasAlpha {
            let pngTarget = target.deletingPathExtension().appendingPathExtension("png")
            try writePNG(image, to: pngTarget)
            return pngTarget
        }
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.78,
            kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),
            kCGImagePropertyExifDictionary: kCFNull as Any,
            kCGImagePropertyGPSDictionary: kCFNull as Any,
            kCGImagePropertyTIFFDictionary: kCFNull as Any
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return target
    }

    static func stitchImages(_ files: [URL], vertical: Bool, to target: URL, progress: (Int) -> Void) throws {
        guard files.count >= 2 else { throw ShelfConversionFailure.office("至少需要 2 张图片") }
        let images = try files.enumerated().map { idx, url -> CGImage in
            progress(idx + 1)
            return try decodedImage(url, maxPixels: 2400)
        }
        let targetSpan: Int = vertical
            ? min(1600, images.map(\.width).max() ?? 1200)
            : min(1200, images.map(\.height).max() ?? 900)
        let scaledSizes = images.map { img -> CGSize in
            if vertical {
                let s = CGFloat(targetSpan) / max(1, CGFloat(img.width))
                return CGSize(width: CGFloat(targetSpan), height: max(1, (CGFloat(img.height) * s).rounded()))
            } else {
                let s = CGFloat(targetSpan) / max(1, CGFloat(img.height))
                return CGSize(width: max(1, (CGFloat(img.width) * s).rounded()), height: CGFloat(targetSpan))
            }
        }
        let totalW = vertical ? targetSpan : min(12_000, Int(scaledSizes.reduce(0) { $0 + $1.width }))
        let totalH = vertical ? min(16_000, Int(scaledSizes.reduce(0) { $0 + $1.height })) : targetSpan
        guard totalW > 0, totalH > 0,
              let ctx = CGContext(data: nil, width: totalW, height: totalH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ShelfConversionFailure.office("拼图尺寸过大，请减少张数")
        }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
        if vertical {
            var y = CGFloat(totalH)
            for (img, sz) in zip(images, scaledSizes) {
                y -= sz.height
                ctx.draw(img, in: CGRect(x: 0, y: y, width: sz.width, height: sz.height))
            }
        } else {
            var x: CGFloat = 0
            for (img, sz) in zip(images, scaledSizes) {
                ctx.draw(img, in: CGRect(x: x, y: 0, width: sz.width, height: sz.height))
                x += sz.width
            }
        }
        guard let result = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        try writePNG(result, to: target)
    }

    static func mergePDFs(_ files: [URL], to target: URL, progress: (Int) -> Void) throws {
        let merged = PDFDocument()
        var cursor = 0
        for (index, file) in files.enumerated() {
            guard let doc = PDFDocument(url: file), doc.pageCount > 0 else {
                throw ShelfConversionFailure.unreadable(file)
            }
            for pageIndex in 0..<doc.pageCount {
                if let page = doc.page(at: pageIndex) {
                    merged.insert(page, at: cursor)
                    cursor += 1
                }
            }
            progress(index + 1)
        }
        guard cursor > 0, merged.write(to: target) else {
            throw ShelfConversionFailure.office("未能合并 PDF")
        }
    }

    static func pdfToImages(_ file: URL, in directory: URL, maxPages: Int = 40) throws -> [URL] {
        guard let doc = PDFDocument(url: file), doc.pageCount > 0 else {
            throw ShelfConversionFailure.unreadable(file)
        }
        let count = min(doc.pageCount, maxPages)
        let base = file.deletingPathExtension().lastPathComponent
        var outputs: [URL] = []
        for i in 0..<count {
            guard let page = doc.page(at: i) else { continue }
            try autoreleasepool {
                let bounds = page.bounds(for: .mediaBox)
                let scale: CGFloat = min(2.0, 2200.0 / max(1, max(bounds.width, bounds.height)))
                let w = max(1, Int((bounds.width * scale).rounded()))
                let h = max(1, Int((bounds.height * scale).rounded()))
                guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
                page.draw(with: .mediaBox, to: ctx)
                guard let cg = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
                let name = count > 1 ? String(format: "%@-第%02d页.png", base, i + 1) : "\(base).png"
                let outURL = directory.appendingPathComponent(name)
                try writePNG(cg, to: outURL)
                outputs.append(outURL)
            }
        }
        return outputs
    }

    static func pdfToText(_ file: URL, to target: URL) throws -> String {
        guard let doc = PDFDocument(url: file), doc.pageCount > 0 else {
            throw ShelfConversionFailure.unreadable(file)
        }
        let text = (doc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ShelfConversionFailure.office("该 PDF 未包含可提取文字（若是扫描件请先导出图片再 OCR）") }
        try Data(text.utf8).write(to: target, options: .atomic)
        return text
    }

    static func extractVideoKeyframes(_ file: URL, in directory: URL) throws -> [URL] {
        let asset = AVURLAsset(url: file)
        let durationSeconds = try loadDurationSeconds(asset)
        guard durationSeconds > 0 else { throw ShelfConversionFailure.unreadable(file) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        let base = file.deletingPathExtension().lastPathComponent
        let firstURL = directory.appendingPathComponent("\(base)-首帧.png")
        let lastURL = directory.appendingPathComponent("\(base)-尾帧.png")
        let firstImage = try generateFrame(generator, at: CMTime(seconds: 0.0, preferredTimescale: 600))
        try writePNG(firstImage, to: firstURL)
        let tailTime = CMTime(seconds: max(0.0, durationSeconds - 0.08), preferredTimescale: 600)
        if let lastImage = try? generateFrame(generator, at: tailTime) {
            try writePNG(lastImage, to: lastURL)
            return [firstURL, lastURL]
        }
        return [firstURL]
    }

    static func exportVideo(_ file: URL, to target: URL, audioOnly: Bool) throws {
        let asset = AVURLAsset(url: file)
        let preset = audioOnly ? AVAssetExportPresetAppleM4A : AVAssetExportPresetMediumQuality
        let fileType: AVFileType = audioOnly ? .m4a : .mp4
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ShelfConversionFailure.office(audioOnly ? "无法提取该视频的音频轨" : "无法初始化视频压缩会话")
        }
        try? FileManager.default.removeItem(at: target)
        let semaphore = DispatchSemaphore(value: 0)
        var exportError: Error?
        Task {
            do {
                if #available(macOS 15.0, *) {
                    session.shouldOptimizeForNetworkUse = !audioOnly
                    try await session.export(to: target, as: fileType)
                } else {
                    session.outputURL = target
                    session.outputFileType = fileType
                    session.shouldOptimizeForNetworkUse = !audioOnly
                    await session.export()
                    if session.status != .completed {
                        exportError = session.error ?? ShelfConversionFailure.office("视频导出失败")
                    }
                }
            } catch {
                exportError = error
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let exportError { throw exportError }
        guard FileShelfStorage.isFile(target) else {
            throw ShelfConversionFailure.office(audioOnly ? "未检测到音频轨" : "视频导出未生成文件")
        }
    }

    private static func loadDurationSeconds(_ asset: AVURLAsset) throws -> Double {
        let semaphore = DispatchSemaphore(value: 0)
        var duration: CMTime = .zero
        var loadError: Error?
        Task {
            do { duration = try await asset.load(.duration) }
            catch { loadError = error }
            semaphore.signal()
        }
        semaphore.wait()
        if let loadError { throw loadError }
        return duration.seconds.isFinite ? duration.seconds : 0
    }

    private static func generateFrame(_ generator: AVAssetImageGenerator, at time: CMTime) throws -> CGImage {
        let semaphore = DispatchSemaphore(value: 0)
        var image: CGImage?
        var genError: Error?
        generator.generateCGImageAsynchronously(for: time) { cg, _, error in
            image = cg
            genError = error
            semaphore.signal()
        }
        semaphore.wait()
        if let image { return image }
        throw genError ?? ShelfConversionFailure.office("无法提取视频帧")
    }

    private static func writePNG(_ image: CGImage, to target: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func imageHasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default:
            let w = min(image.width, 64), h = min(image.height, 64)
            guard w > 0, h > 0,
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let ptr = ctx.data else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = ptr.bindMemory(to: UInt8.self, capacity: w * h * 4)
            for i in stride(from: 3, to: w * h * 4, by: 4) {
                if bytes[i] < 250 { return true }
            }
            return false
        }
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
    var localAction:(([URL])->Void)?
    private let localButton=NSButton(title:"本地 AI",target:nil,action:nil)
    @objc private func localTools() {
        guard !running, reviews.isEmpty, localButton.isEnabled else {return}
        localButton.isEnabled=false
        LocalAI.shared.available { [weak self] ready in
            guard let self else {return}
            self.localButton.isEnabled=true
            guard self.window?.isVisible == true, !self.running, self.reviews.isEmpty else {return}
            guard ready else {
                self.localButton.title="模型未连接"
                self.localButton.toolTip="仅本地 AI 需要 Ollama。格式转换可以照常使用，连接后点此重试。"
                return
            }
            self.localAction?(self.files)
        }
    }
    private let title = NSTextField(labelWithString: "文件百宝箱")
    private let status = NSTextField(labelWithString: "")
    private let options = NSPopUpButton(frame: .zero, pullsDown: false)
    private let submit = ShelfConvertButton(title: "开始处理", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let skipButton = NSButton(title: "跳过", target: nil, action: nil)
    var close: (() -> Void)?
    var sizeChanged: (() -> Void)?
    var importFiles: (([URL], @escaping (Set<URL>) -> Void) -> Void)?
    var finished: ((Int, String?) -> Void)?
    private var showsStatus: Bool { running || (format?.isMultiOrdered == true) || !failures.isEmpty || input.missed != 0 }

    var preferredSize: NSSize {
        NSSize(width: 280, height: reviews.isEmpty ? (showsStatus ? 83 : 68) + CGFloat(min(4, files.count)) * table.rowHeight : 352)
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
        localButton.target=self;localButton.action = #selector(localTools)
        localButton.bezelStyle = .rounded;localButton.controlSize = .small
        localButton.toolTip="总结、翻译、整理或智能命名"
        for view in [localButton,title, options, status, scroll, submit, closeButton, skipButton] { addSubview(view) }
        reloadFormats()
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        localButton.frame=NSRect(x:bounds.width-110,y:bounds.height-30,width:78,height:25)
        localButton.isHidden=running || !reviews.isEmpty
        title.frame = NSRect(x: 13, y: bounds.height - 25, width: max(0, bounds.width - 125), height: 17)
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
            if candidate.isMultiOrdered { return files.count > 1 && files.allSatisfy(candidate.supports) }
            return files.contains(where: candidate.supports)
        }
        options.removeAllItems()
        let singleDoc = files.count == 1
            ? ["key":"Keynote","pages":"Pages","docx":"Word","doc":"Word","ppt":"PowerPoint","pptx":"PowerPoint","rtf":"RTF"][files[0].pathExtension.lowercased()] : nil
        for format in formats {
            let target = format.title(batch: files.count > 1)
            let isDocConvert = [.pdf, .pages, .docx, .key, .pptx].contains(format)
            options.addItem(withTitle: (singleDoc != nil && isDocConvert) ? "\(singleDoc!) → \(target)" : target)
        }
        if let preferred, let index = formats.firstIndex(of: preferred) {
            options.selectItem(at: index)
        } else if files.count > 1, let idx = formats.firstIndex(of:.mergedPDF) {
            options.selectItem(at:idx)
        } else if files.count > 1, let idx = formats.firstIndex(where: { $0 == .mergePDFs || $0 == .stitchVertical }) {
            options.selectItem(at: idx)
        } else if files.count == 1, ShelfConversionFormat.isImage(files[0]),
                  let idx = formats.firstIndex(of: files[0].lastPathComponent.lowercased().contains("screenshot") || files[0].lastPathComponent.contains("截") ? .ocrText:.cutoutPNG) {
            options.selectItem(at: idx)
        }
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
        title.stringValue = "文件百宝箱"
        preview?.removeFromSuperview()
        preview = nil
        options.isEnabled = !running && !formats.isEmpty
        // Keep format selection available if a pass failed, including the option to save the originals.
        submit.isEnabled = !running && !formats.isEmpty
        submit.title = format?.actionLabel ?? "处理"
        if failures.isEmpty {
            let count = (format?.isMultiOrdered == true) ? "\(files.count) 项 · 拖动可排序" : "\(files.count) 个文件"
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
            if files.isEmpty { finished?(1, nil); return }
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
        let numbered = format?.isMultiOrdered == true
        let page = NSTextField(labelWithString: numbered ? String(row + 1) : "")
        page.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        page.alignment = .center
        page.textColor = .secondaryLabelColor
        page.frame = NSRect(x: 2, y: 8, width: 21, height: 14)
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
        guard !running, format?.isMultiOrdered == true else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard !running, format?.isMultiOrdered == true, info.draggingSource as? NSTableView === table else { return [] }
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
            var entries: [(sources: [URL], outputs: [URL])] = []
            var review: [WordReview] = []
            var issues: [URL: String] = [:]
            var clipboardTexts: [String] = []
            var completionNote: String?
            let progress: (Int) -> Void = { [weak self] page in
                DispatchQueue.main.async { self?.status.stringValue = "正在处理 \(page)/\(files.count)" }
            }
            switch format {
            case .mergedPDF:
                let target = output.url.appendingPathComponent("合并图片.pdf")
                do {
                    try ShelfConverter.imagePDF(files, to: target, progress: progress)
                    entries = [(files, [target])]
                    completionNote = "已合并为 PDF 并存入中转站"
                } catch let ShelfConversionFailure.unreadable(file) {
                    issues[file] = ShelfConversionFailure.unreadable(file).localizedDescription
                } catch {
                    if let file = files.first { issues[file] = "未能生成 PDF，可重试" }
                }
            case .mergePDFs:
                let target = output.url.appendingPathComponent("合并文档.pdf")
                do {
                    try ShelfConverter.mergePDFs(files, to: target, progress: progress)
                    entries = [(files, [target])]
                    completionNote = "已合并 \(files.count) 份 PDF 并存入中转站"
                } catch let ShelfConversionFailure.unreadable(file) {
                    issues[file] = ShelfConversionFailure.unreadable(file).localizedDescription
                } catch {
                    if let file = files.first { issues[file] = (error as? ShelfConversionFailure)?.localizedDescription ?? "未能合并 PDF" }
                }
            case .stitchVertical, .stitchHorizontal:
                let target = output.url.appendingPathComponent(format == .stitchVertical ? "竖拼长图.png" : "横拼对比图.png")
                do {
                    try ShelfConverter.stitchImages(files, vertical: format == .stitchVertical, to: target, progress: progress)
                    entries = [(files, [target])]
                    completionNote = format == .stitchVertical ? "已生成竖拼长图" : "已生成横拼对比图"
                } catch let ShelfConversionFailure.unreadable(file) {
                    issues[file] = ShelfConversionFailure.unreadable(file).localizedDescription
                } catch {
                    if let file = files.first { issues[file] = (error as? ShelfConversionFailure)?.localizedDescription ?? "拼图失败，可重试" }
                }
            default:
                for (index, file) in files.enumerated() {
                    let directory = output.url.appendingPathComponent(String(index), isDirectory: true)
                    let target = format.output(for: file, in: directory)
                    do {
                        guard format.supports(file) else {
                            issues[file] = "\(file.lastPathComponent) 不支持此处理，可暂存原件"
                            continue
                        }
                        if format == .original {
                            entries.append(([file], [file]))
                        } else {
                            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                            switch format {
                            case .cutoutPNG:
                                try ShelfConverter.cutoutForeground(file, to: target)
                                entries.append(([file], [target]))
                                completionNote = "智能抠图完成，已存入中转站"
                            case .ocrText:
                                let text = try ShelfConverter.recognizeText(file, to: target)
                                clipboardTexts.append(text)
                                entries.append(([file], [target]))
                                completionNote = "已提取文字并复制到剪贴板"
                            case .compressImage:
                                let actual = try ShelfConverter.compressImage(file, to: target)
                                entries.append(([file], [actual]))
                                completionNote = "图片瘦身完成，已去除元数据"
                            case .pdfToImages:
                                let pages = try ShelfConverter.pdfToImages(file, in: directory)
                                entries.append(([file], pages))
                                completionNote = "已导出 \(pages.count) 页图片到中转站"
                            case .pdfToText:
                                let text = try ShelfConverter.pdfToText(file, to: target)
                                clipboardTexts.append(text)
                                entries.append(([file], [target]))
                                completionNote = "已提取 PDF 纯文本并复制到剪贴板"
                            case .videoKeyframes:
                                let frames = try ShelfConverter.extractVideoKeyframes(file, in: directory)
                                entries.append(([file], frames))
                                completionNote = "已提取首尾帧并存入中转站"
                            case .videoExtractAudio:
                                try ShelfConverter.exportVideo(file, to: target, audioOnly: true)
                                entries.append(([file], [target]))
                                completionNote = "已提取音频 M4A 到中转站"
                            case .videoCompress:
                                try ShelfConverter.exportVideo(file, to: target, audioOnly: false)
                                entries.append(([file], [target]))
                                completionNote = "视频压缩完成，已存入中转站"
                            case .pdf:
                                if ShelfConversionFormat.isImage(file) {
                                    try ShelfConverter.imagePDF([file], to: target, progress: { _ in })
                                    entries.append(([file], [target]))
                                } else {
                                    switch HeadlessOffice.convertToPDF(file, to: target) {
                                    case .ready:
                                        entries.append(([file], [target]))
                                    case .review:
                                        review.append(WordReview(source: file, pdf: target))
                                    case .unavailable:
                                        try NativeOffice.convert(file, to: target)
                                        review.append(WordReview(source: file, pdf: target))
                                    }
                                }
                            case .pages, .docx, .key, .pptx:
                                try NativeOffice.convert(file, to: target)
                                entries.append(([file], [target]))
                            case .png, .jpeg:
                                try ShelfConverter.writeImage(file, to: target, format: format)
                                entries.append(([file], [target]))
                            default:
                                break
                            }
                        }
                    } catch {
                        issues[file] = (error as? ShelfConversionFailure)?.localizedDescription ?? "未能处理 \(file.lastPathComponent)"
                    }
                    progress(index + 1)
                }
            }
            let results = entries, failed = issues, pendingReviews = review
            let copied = clipboardTexts.joined(separator: "\n\n")
            let toast = completionNote
            DispatchQueue.main.async { [self] in
                if !copied.isEmpty {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(copied, forType: .string)
                }
                let finish: (Set<URL>) -> Void = { [self, output] saved in
                    _ = output.url
                    var completed = Set<URL>()
                    failures = failed
                    for entry in results {
                        if entry.outputs.contains(where: saved.contains) { completed.formUnion(entry.sources) }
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
                        finished?(saved.count, toast)
                    } else {
                        reloadFormats(preferred: format)
                        sizeChanged?()
                    }
                }
                let allOutputs = results.flatMap(\.outputs)
                if allOutputs.isEmpty { finish([]) }
                else { importFiles(allOutputs, finish) }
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
