import AppKit
import UniformTypeIdentifiers

struct TaskHandoff {
    let title: String
    let progress: String
    let next: String
    let files: [URL]

    enum ExportError: LocalizedError {
        case unavailable(String)
        case noContent
        case archive
        case destinationChanged

        var errorDescription: String? {
            switch self {
            case .unavailable(let name): return "无法复制 \(name)，可取消勾选后重试"
            case .noContent: return "请添加交接说明或选择文件"
            case .archive: return "未能生成交接 ZIP"
            case .destinationChanged: return "保存位置的同名文件已变化，请重新选择位置"
            }
        }
    }

    var hasContent: Bool { !files.isEmpty || !progress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var suggestedName: String { Self.safeName(title, fallback: "Codex 任务") + "-交接包.zip" }

    func export(to destination: URL, replacing: Bool) throws {
        guard hasContent else { throw ExportError.noContent }
        let manager = FileManager.default
        let staging = try ShelfReceiveFolder()
        let contents = staging.url.appendingPathComponent("contents", isDirectory: true)
        let attachments = contents.appendingPathComponent("文件", isDirectory: true)
        try manager.createDirectory(at: contents, withIntermediateDirectories: false)
        if !files.isEmpty { try manager.createDirectory(at: attachments, withIntermediateDirectories: false) }
        var used = Set<String>()
        var names: [String] = []
        for source in files {
            guard FileShelfStorage.isFile(source) else { throw ExportError.unavailable(source.lastPathComponent) }
            let name = Self.safeName(source.lastPathComponent, fallback: "文件")
            let unique = Self.uniqueName(name, used: &used)
            let local = attachments.appendingPathComponent(unique)
            do {
                try manager.copyItem(at: source, to: local)
                guard FileShelfStorage.isFile(local) else { throw ExportError.unavailable(name) }
            } catch { throw ExportError.unavailable(source.lastPathComponent) }
            names.append(unique)
        }
        let manifest = """
        # \(title.components(separatedBy: .newlines).joined(separator: " "))

        ## 当前进度

        \(progress.isEmpty ? "待补充。" : progress)

        ## 下一步

        \(next.isEmpty ? "待补充。" : next)

        ## 随包文件

        \(names.isEmpty ? "没有选择文件。" : names.map { "- 文件/" + $0 }.joined(separator: "\n"))
        """
        try Data(manifest.utf8).write(to: contents.appendingPathComponent("交接说明.md"), options: .atomic)

        try Self.writeZIP(from: contents, items: ["交接说明.md"] + (files.isEmpty ? [] : ["文件"]),
                          to: destination, replacing: replacing)
    }

    static func writeZIP(from contents: URL, items: [String], to destination: URL, replacing: Bool) throws {
        let manager = FileManager.default
        // Stage next to the destination so publication and replacement stay on the same volume.
        let pending = destination.deletingLastPathComponent()
            .appendingPathComponent(".gptdragon-handoff-" + UUID().uuidString + ".zip")
        defer { try? manager.removeItem(at: pending) }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        zip.arguments = ["--format", "zip", "--options", "zip:hdrcharset=UTF-8", "--no-mac-metadata",
                         "-cf", pending.path, "-C", contents.path, "--"] + items
        zip.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "en_US.UTF-8"]) { _, value in value }
        zip.standardOutput = FileHandle.nullDevice
        zip.standardError = FileHandle.nullDevice
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0, FileShelfStorage.isFile(pending) else { throw ExportError.archive }
        if manager.fileExists(atPath: destination.path) {
            guard replacing, FileShelfStorage.isFile(destination) else { throw ExportError.destinationChanged }
            _ = try manager.replaceItemAt(destination, withItemAt: pending)
        } else {
            try manager.moveItem(at: pending, to: destination)
        }
    }

    static func safeName(_ raw: String, fallback: String) -> String {
        let forbidden = CharacterSet(charactersIn: "<>:\"/\\|?*").union(.controlCharacters)
        let edge = CharacterSet(charactersIn: " .").union(.whitespacesAndNewlines)
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: "_").trimmingCharacters(in: edge)
        let suffix = (cleaned as NSString).pathExtension
        let ext = String(suffix.prefix(12))
        let stem = suffix.isEmpty ? cleaned : (cleaned as NSString).deletingPathExtension
        var length = 0
        let name = String(stem.prefix { character in
            length += String(character).utf8.count
            return length <= 126
        }).trimmingCharacters(in: edge)
        let reserved = ["CON", "PRN", "AUX", "NUL"] + (1...9).flatMap { ["COM\($0)", "LPT\($0)"] }
        let firstPart = name.split(separator: ".", maxSplits: 1).first.map { $0.uppercased() } ?? ""
        let base = name.isEmpty ? fallback : (reserved.contains(firstPart) ? "_" + name : name)
        return ext.isEmpty ? base : base + "." + ext
    }

    static func uniqueName(_ candidate: String, used: inout Set<String>) -> String {
        let filename = candidate as NSString
        let ext = filename.pathExtension
        var name = candidate
        var number = 2
        while !used.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted {
            let base = filename.deletingPathExtension + " (\(number))"
            name = ext.isEmpty ? base : base + "." + ext
            number += 1
        }
        return name
    }
}

final class TaskHandoffForm: NSStackView {
    private final class FileRows: NSView { override var isFlipped: Bool { true } }
    private final class EditorSurface: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
            NSColor.labelColor.withAlphaComponent(0.04).setFill()
            border.fill()
            NSColor.labelColor.withAlphaComponent(0.09).setStroke()
            border.stroke()
        }
    }
    private static let exportQueue = DispatchQueue(label: "local.codex.gptdragon.handoff", qos: .utility)
    let request = UUID()
    private let taskTitle: String
    private let progress = NSTextView()
    private let next = NSTextView()
    private let fileSection = NSTextField(labelWithString: "随包文件")
    private let fileRows = FileRows()
    private let scroll = NSScrollView()
    private let status = NSTextField(labelWithString: "正在查找任务文件…")
    private let saveButton = NSButton(title: "导出 ZIP", target: nil, action: nil)
    private let revealButton = NSButton(title: "在访达显示", target: nil, action: nil)
    private var fileHeight: NSLayoutConstraint!
    private var files: [URL] = []
    private var checked = Set<URL>()
    private var lastExport: URL?
    private var exporting = false
    private(set) var showingSavePanel = false
    var dismiss: (() -> Void)?
    var sizeChanged: (() -> Void)?

    init(title: String, initialProgress: String, files: [URL]) {
        self.taskTitle = title
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        let back = NSButton(image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "返回") ?? NSImage(),
                            target: self, action: #selector(goBack))
        back.isBordered = false
        back.toolTip = "返回 Codex 活动"
        let heading = NSTextField(labelWithString: "生成交接包")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let header = NSStackView(views: [back, heading, NSView()])
        header.spacing = 7
        buildRow(header)
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = title
        buildRow(name)
        buildEditor(progress, "当前进度", value: initialProgress)
        buildEditor(next, "下一步 / 待办", value: "")
        buildRow(fileSection)
        fileSection.font = .systemFont(ofSize: 11, weight: .medium)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = fileRows
        fileRows.autoresizingMask = [.width]
        buildRow(scroll)
        fileHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        fileHeight.isActive = true
        status.font = .systemFont(ofSize: 10, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        buildRow(status)
        saveButton.bezelStyle = .inline
        saveButton.target = self
        saveButton.action = #selector(chooseDestination)
        revealButton.bezelStyle = .inline
        revealButton.target = self
        revealButton.action = #selector(revealArchive)
        revealButton.isHidden = true
        let controls = NSStackView(views: [revealButton, NSView(), saveButton])
        buildRow(controls)
        setFiles(files, loading: true)
    }

    required init?(coder: NSCoder) { nil }

    private func buildRow(_ view: NSView) {
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    private func buildEditor(_ editor: NSTextView, _ label: String, value: String) {
        let name = NSTextField(labelWithString: label)
        name.font = .systemFont(ofSize: 11, weight: .medium)
        buildRow(name)
        let box = NSScrollView()
        box.borderType = .noBorder
        box.drawsBackground = false
        box.hasVerticalScroller = true
        box.autohidesScrollers = true
        editor.font = .systemFont(ofSize: 12)
        editor.isRichText = false
        editor.drawsBackground = false
        editor.textColor = .labelColor
        editor.insertionPointColor = .labelColor
        editor.textContainerInset = NSSize(width: 2, height: 4)
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.string = value
        editor.setAccessibilityLabel(label)
        box.documentView = editor
        let surface = EditorSurface()
        box.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(box)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 5),
            box.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -5),
            box.topAnchor.constraint(equalTo: surface.topAnchor, constant: 1),
            box.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -1),
            surface.heightAnchor.constraint(equalToConstant: 40)
        ])
        buildRow(surface)
    }

    func setFiles(_ newFiles: [URL], loading: Bool = false) {
        var seen = Set<URL>()
        files = (files + newFiles).filter { FileShelfStorage.isFile($0) && seen.insert($0).inserted }
        for row in fileRows.subviews { row.removeFromSuperview() }
        fileRows.frame = NSRect(x: 0, y: 0, width: max(1, scroll.bounds.width),
                                height: CGFloat(files.count) * 25)
        for (index, url) in files.enumerated() {
            let row = NSButton(checkboxWithTitle: url.lastPathComponent, target: self, action: #selector(toggleFile(_:)))
            row.font = .systemFont(ofSize: 11)
            row.lineBreakMode = .byTruncatingMiddle
            row.toolTip = url.path
            row.tag = index
            row.state = checked.contains(url) ? .on : .off
            row.frame = NSRect(x: 1, y: CGFloat(index) * 25, width: max(1, fileRows.bounds.width - 10), height: 24)
            row.autoresizingMask = [.width]
            fileRows.addSubview(row)
        }
        fileHeight.constant = CGFloat(min(4, files.count)) * 25
        scroll.isHidden = files.isEmpty
        if !exporting && lastExport == nil {
            setStatus(loading ? "正在查找任务文件…" :
                      (files.isEmpty ? "暂无可用成果，可以只导出交接说明" : "勾选要放进交接包的文件"))
        }
        sizeChanged?()
    }

    private func setStatus(_ message: String) {
        status.stringValue = message
        status.toolTip = message
    }

    @objc private func toggleFile(_ sender: NSButton) {
        guard files.indices.contains(sender.tag) else { return }
        if sender.state == .on { checked.insert(files[sender.tag]) }
        else { checked.remove(files[sender.tag]) }
        setStatus(checked.isEmpty ? "勾选要放进交接包的文件" : "已选 \(checked.count) 项")
    }

    @objc private func goBack() { dismiss?() }
    @objc private func revealArchive() {
        if let lastExport { NSWorkspace.shared.activateFileViewerSelecting([lastExport]) }
    }

    @objc private func chooseDestination() {
        guard let host = window, !exporting, !showingSavePanel else { return }
        let handoff = TaskHandoff(title: taskTitle,
                                  progress: progress.string.trimmingCharacters(in: .whitespacesAndNewlines),
                                  next: next.string.trimmingCharacters(in: .whitespacesAndNewlines),
                                  files: files.filter(checked.contains))
        guard handoff.hasContent else { setStatus("请添加交接说明或选择文件"); return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.zip]
        dialog.nameFieldStringValue = handoff.suggestedName
        dialog.canCreateDirectories = true
        dialog.prompt = "导出"
        showingSavePanel = true
        dialog.beginSheetModal(for: host) { [weak self] response in
            guard let self else { return }
            self.showingSavePanel = false
            guard response == .OK, let target = dialog.url else { return }
            let replacing = FileManager.default.fileExists(atPath: target.path)
            self.exporting = true
            self.saveButton.isEnabled = false
            self.setStatus("正在生成交接包…")
            Self.exportQueue.async { [weak self] in
                let result = Result { try handoff.export(to: target, replacing: replacing) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.exporting = false
                    self.saveButton.isEnabled = true
                    switch result {
                    case .success:
                        self.lastExport = target
                        self.revealButton.isHidden = false
                        self.setStatus("已保存交接包")
                    case .failure(let error):
                        self.setStatus(error.localizedDescription)
                    }
                }
            }
        }
    }
}
