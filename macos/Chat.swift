import AppKit

private final class ChatHistoryRowsView: NSView { override var isFlipped: Bool { true } }

final class ChatHistoryPanel: NSObject {
    let window: FloatingGlassPanel
    private let body = NSView()
    private let titleLabel = NSTextField(labelWithString: "闲聊记录")
    private let metaLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: "清空", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let rowsHost = ChatHistoryRowsView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private var characterID: String
    private var characterName: String
    private var recordLookup: [Int: ChatRecord] = [:]
    var onChanged: (() -> Void)?
    var onWillClear: (() -> Void)?

    init(at origin: NSPoint, clear: Bool, characterID: String, characterName: String) {
        self.characterID = characterID
        self.characterName = characterName
        let rect = NSRect(origin: origin, size: NSSize(width: 356, height: 352))
        window = FloatingGlassPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.onCancel = { [weak self] in self?.close() }
        body.frame = NSRect(origin: .zero, size: rect.size)
        let glass = makeGlass(content: body, radius: 20, clear: clear, textSurface: true, tintStrength: 0, interactiveEffect: false)
        glass.frame = body.frame
        window.contentView = glass

        titleLabel.font = GlassMetrics.heading
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.frame = NSRect(x: 16, y: rect.height - 34, width: 286, height: 20)
        body.addSubview(titleLabel)

        let closeBtn = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")!, target: self, action: #selector(close))
        closeBtn.isBordered = false
        closeBtn.frame = NSRect(x: rect.width - 38, y: rect.height - 38, width: 28, height: 28)
        body.addSubview(closeBtn)

        metaLabel.font = .systemFont(ofSize: 11)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.frame = NSRect(x: 16, y: rect.height - 58, width: 252, height: 16)
        body.addSubview(metaLabel)

        clearButton.bezelStyle = .inline
        clearButton.controlSize = .small
        clearButton.font = .systemFont(ofSize: 11, weight: .medium)
        clearButton.target = self
        clearButton.action = #selector(clearAll)
        clearButton.frame = NSRect(x: rect.width - 66, y: rect.height - 61, width: 50, height: 21)
        body.addSubview(clearButton)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.frame = NSRect(x: 12, y: 12, width: rect.width - 24, height: rect.height - 78)
        scroll.documentView = rowsHost
        body.addSubview(scroll)

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 24, y: 138, width: rect.width - 48, height: 42)
        body.addSubview(emptyLabel)

        reload(scrollToBottom: true)
    }

    func present() {
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup {
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
            window.animator().alphaValue = 1
        }
    }

    @objc func close() { window.orderOut(nil) }

    func updateCharacter(id: String, name: String) {
        characterID = id
        characterName = name
        reload(scrollToBottom: true)
    }

    func reload(scrollToBottom: Bool = false) {
        titleLabel.stringValue = "和\(characterName)的闲聊记录"
        let records = ChatHistoryStore.load(for: characterID)
        metaLabel.stringValue = records.isEmpty
            ? "最多保留 \(ChatHistoryStore.maxRecords) 条 · 7 天后自动清理"
            : "共 \(records.count) 条 · 满 \(ChatHistoryStore.maxRecords) 条或 7 天自动清理"
        clearButton.isEnabled = !records.isEmpty
        emptyLabel.stringValue = "还没有和\(characterName)的闲聊记录\n在下方输入框发句话开始吧~"
        emptyLabel.isHidden = !records.isEmpty
        scroll.isHidden = records.isEmpty

        rowsHost.subviews.forEach { $0.removeFromSuperview() }
        recordLookup.removeAll()
        let contentW = scroll.frame.width - 6
        let bubbleMaxW = contentW - 38
        var y: CGFloat = 6
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "MM-dd HH:mm"
        let todayFmt = DateFormatter()
        todayFmt.dateFormat = "HH:mm"
        let calendar = Calendar.current

        for (index, record) in records.enumerated() {
            recordLookup[index] = record
            let isUser = record.role == "user"
            let timeStr = calendar.isDateInToday(record.timestamp) ? todayFmt.string(from: record.timestamp) : timeFmt.string(from: record.timestamp)
            let headerText = (isUser ? "我" : characterName) + " · " + timeStr

            let textFont = NSFont.systemFont(ofSize: 12.5)
            let measured = (record.content as NSString).boundingRect(
                with: NSSize(width: bubbleMaxW - 20, height: 1200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: textFont]
            )
            let textH = max(17, ceil(measured.height))
            let cardH = textH + 34
            let cardW = bubbleMaxW
            let cardX: CGFloat = isUser ? (contentW - cardW - 2) : 2

            let card = NSView(frame: NSRect(x: cardX, y: y, width: cardW, height: cardH))
            card.wantsLayer = true
            card.layer?.cornerRadius = 12
            card.layer?.cornerCurve = .continuous
            card.layer?.backgroundColor = (isUser
                ? NSColor.controlAccentColor.withAlphaComponent(0.14)
                : NSColor.labelColor.withAlphaComponent(0.06)).cgColor
            card.layer?.borderWidth = 0.5
            card.layer?.borderColor = (isUser
                ? NSColor.controlAccentColor.withAlphaComponent(0.24)
                : NSColor.labelColor.withAlphaComponent(0.09)).cgColor

            let head = NSTextField(labelWithString: headerText)
            head.font = .systemFont(ofSize: 10, weight: .medium)
            head.textColor = .secondaryLabelColor
            head.frame = NSRect(x: 10, y: 6, width: cardW - 62, height: 13)
            card.addSubview(head)

            let copyBtn = NSButton(image: GlassMetrics.symbol("doc.on.doc", label: "复制", size: 10.5) ?? NSImage(),
                                   target: self, action: #selector(copyRecord(_:)))
            copyBtn.isBordered = false
            copyBtn.tag = index
            copyBtn.toolTip = "复制这条内容"
            copyBtn.frame = NSRect(x: cardW - 46, y: 3, width: 20, height: 19)
            card.addSubview(copyBtn)

            let delBtn = NSButton(image: GlassMetrics.symbol("trash", label: "删除", size: 10.5) ?? NSImage(),
                                  target: self, action: #selector(deleteRecord(_:)))
            delBtn.isBordered = false
            delBtn.tag = index
            delBtn.toolTip = "删除这条记录"
            delBtn.frame = NSRect(x: cardW - 25, y: 3, width: 20, height: 19)
            card.addSubview(delBtn)

            let msg = NSTextField(wrappingLabelWithString: record.content)
            msg.font = textFont
            msg.textColor = .labelColor
            msg.isSelectable = true
            msg.frame = NSRect(x: 10, y: 22, width: cardW - 20, height: textH + 2)
            card.addSubview(msg)

            rowsHost.addSubview(card)
            y += cardH + 8
        }
        rowsHost.frame = NSRect(x: 0, y: 0, width: contentW, height: max(scroll.frame.height, y + 4))
        if scrollToBottom && !records.isEmpty {
            let maxY = max(0, rowsHost.frame.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: maxY))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    @objc private func copyRecord(_ sender: NSButton) {
        guard let record = recordLookup[sender.tag] else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.content, forType: .string)
        metaLabel.stringValue = "已复制到剪贴板"
    }

    @objc private func deleteRecord(_ sender: NSButton) {
        guard let record = recordLookup[sender.tag] else { return }
        ChatHistoryStore.delete(id: record.id, for: characterID)
        reload(scrollToBottom: false)
        onChanged?()
    }

    @objc private func clearAll() {
        let alert = NSAlert()
        alert.messageText = "清空和\(characterName)的所有闲聊记录？"
        alert.informativeText = "这会同时重置当前对话上下文，不会删除已保存的闲聊记忆本。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清空")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        onWillClear?()
        ChatHistoryStore.clear(for: characterID)
        reload(scrollToBottom: false)
        onChanged?()
    }
}
