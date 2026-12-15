import AppKit

private func caption(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular,
                     color: NSColor = .secondaryLabelColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    return field
}

enum ProviderIcon {
    static let codex: NSImage? = {
        let apps = [URL(fileURLWithPath: "/Applications/ChatGPT.app"),
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")].compactMap { $0 }
        for app in apps where Bundle(url: app)?.bundleIdentifier == "com.openai.codex" {
            if let url = Bundle(url: app)?.url(forResource: "chatgptTemplate", withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = true
                return image
            }
        }
        return NSImage(systemSymbolName: "terminal", accessibilityDescription: "Codex")
    }()
}

final class ActivityPanel: NSViewController {
    enum Page { case activity, native }
    private final class InboxDocument: NSView { override var isFlipped: Bool { true } }
    let page: Page
    private let outer = NSStackView()
    private let body = NSStackView()
    private let fileBody = NSStackView()
    private let approvalNotice = caption("")
    private let inboxButton = NSButton()
    private let inboxBody = NSStackView()
    private let inboxTabs = NSSegmentedControl(labels: ["待处理", "刚完成"], trackingMode: .selectOne, target: nil, action: nil)
    private let inboxScroll = NSScrollView()
    private let inboxDocument = InboxDocument()
    private var inboxHeight: NSLayoutConstraint?
    private var pendingReminders: [PendingTaskReminder] = []
    private var finishedReminders: [FinishedTaskReminder] = []
    private var inboxExpanded = false
    private let width: CGFloat = 328
    private var naturalSize: NSSize { NSSize(width: width, height: ceil(outer.fittingSize.height) + 28) }
    private var files: [URL] = []
    private var fileGroups: [RecentChatFiles] = []
    private var openFileGroups = Set<String>()
    private var filesRequest: UUID?
    private var currentChats: [ChatActivity] = []
    private var handoffForm: TaskHandoffForm?
    private var handoffReturnsToFiles = false
    var handoffSavePanelOpen: Bool { handoffForm?.showingSavePanel == true }
    var didChooseChat: ((String) -> Void)?
    var didOpenCodex: (() -> Void)?
    var didSwitchToDraft: (() -> Void)?
    var didOpenApprovals: ((NSView) -> Void)?
    var didChoosePending: ((PendingTaskReminder.ID) -> Void)?
    var didSnoozePending: ((PendingTaskReminder.ID) -> Void)?
    var taskActions: ((String) -> NSMenu?)?
    var didRequestFiles: ((UUID) -> Void)?
    var didRequestHandoffFiles: ((String, UUID) -> Void)?
    var didSaveFileToShelf: ((URL) -> Void)?
    var didResize: ((Bool) -> Void)?

    init(_ page: Page) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView()
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 9
        outer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            outer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            outer.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            outer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
            view.widthAnchor.constraint(equalToConstant: width)
        ])

        let title: String
        switch page {
        case .activity: title = "任务活动"
        case .native: title = "在原版 Mini 中继续"
        }
        let heading = caption(title, size: 15, weight: .semibold, color: .labelColor)
        if page == .activity {
            let review = NSButton(image: NSImage(systemSymbolName: "checkmark.shield", accessibilityDescription: "审批与提问") ?? NSImage(),
                                  target: self, action: #selector(openApprovals(_:)))
            review.isBordered = false
            review.toolTip = "审批与提问"
            review.setAccessibilityLabel("审批与提问")
            let documents = NSButton(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil) ?? NSImage(),
                                     target: self, action: #selector(toggleFiles(_:)))
            documents.isBordered = false
            documents.toolTip = "最近文件"
            documents.setAccessibilityLabel("最近文件")
            let handoff = NSButton(image: NSImage(systemSymbolName: "archivebox", accessibilityDescription: "生成交接包") ?? NSImage(),
                                   target: self, action: #selector(chooseHandoffChat(_:)))
            handoff.isBordered = false
            handoff.toolTip = "生成交接包"
            handoff.setAccessibilityLabel("生成交接包")
            let header = NSStackView(views: [heading, NSView(), documents, handoff, review])
            header.spacing = 6
            add(header)
            approvalNotice.isHidden = true
            add(approvalNotice)
            configureInbox()
        } else { add(heading) }
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 5
        add(body)
        switch page {
        case .activity:
            fileBody.orientation = .vertical
            fileBody.alignment = .leading
            fileBody.spacing = 6
            fileBody.isHidden = true
            add(fileBody)
            update([], note: "正在读取本机活动…")
        case .native:
            addLine("语音、审批和 Appshots 在 Codex 内完成。")
            addLine("默认按 ⌥ 空格可打开原版 Mini。")
            add(NSButton(title: "打开 Codex", target: self, action: #selector(openCodex)))
        }
        preferredContentSize = naturalSize
    }

    private func add(_ child: NSView, to stack: NSStackView? = nil) {
        let container = stack ?? outer
        container.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
    }

    private func addLine(_ title: String, to stack: NSStackView? = nil) { add(caption(title), to: stack) }

    @discardableResult
    func setApprovalNotice(_ message: String?) -> Bool {
        let value = message ?? ""
        guard page == .activity, approvalNotice.stringValue != value else { return false }
        approvalNotice.stringValue = value
        approvalNotice.isHidden = value.isEmpty || body.isHidden
        preferredContentSize = naturalSize
        return true
    }

    func update(_ chats: [ChatActivity], note: String, companionTasks: [CompanionTask] = [],
                recentCompanions: [CompanionTask] = []) {
        guard page == .activity else { return }
        _ = view
        currentChats = Array(chats.prefix(7))
        for child in body.arrangedSubviews { body.removeArrangedSubview(child); child.removeFromSuperview() }
        addLine(note, to: body)
        let activeIDs = Set(companionTasks.map(\.id))
        let historyCompanions = recentCompanions.filter { !activeIDs.contains($0.id) }
        let hasMultipleSources = !companionTasks.isEmpty || !historyCompanions.isEmpty
        var remaining = 8
        // 1. Active companion tasks (Antigravity / Gemini / DSH)
        for task in companionTasks.prefix(4) where remaining > 0 {
            let row = ProcessCapsule(frame: .zero)
            row.pillBackground = true
            row.set(title: task.title, phase: task.phase, symbol: task.agent.symbol, extra: 0)
            row.setProviderIcon(task.agent.icon)
            row.setSourceAccent(task.agent.accentColor)
            row.onOpen = { [weak self] in self?.didChooseChat?(task.id) }
            row.heightAnchor.constraint(equalToConstant: 38).isActive = true
            add(row, to: body)
            remaining -= 1
        }
        // 2. Active Codex chats
        let activeCodex = currentChats.filter { $0.turn?.status == .inProgress }
        for chat in activeCodex where remaining > 0 {
            let phase = chat.stage?.label ?? "思考中"
            let row = ProcessCapsule(frame: .zero)
            row.pillBackground = true
            row.set(title: chat.title, phase: phase, symbol: chat.turn?.status.symbol ?? "waveform.path", extra: 0)
            if hasMultipleSources {
                row.setProviderIcon(ProviderIcon.codex)
                row.setSourceAccent(.secondaryLabelColor)
            }
            row.onOpen = { [weak self] in self?.didChooseChat?(chat.id) }
            row.contextMenu = { [weak self] in self?.taskActions?(chat.id) }
            row.heightAnchor.constraint(equalToConstant: 38).isActive = true
            add(row, to: body)
            remaining -= 1
        }
        // 3. Unified recent records (Codex + Antigravity + Gemini interleaved cleanly in one shared list)
        enum RecentEntry { case codex(ChatActivity), companion(CompanionTask) }
        let idleCodex = currentChats.filter { $0.turn?.status != .inProgress }
        var merged: [RecentEntry] = []
        let maxPairs = max(idleCodex.count, historyCompanions.count)
        for idx in 0..<maxPairs {
            if idx < idleCodex.count { merged.append(.codex(idleCodex[idx])) }
            if idx < historyCompanions.count { merged.append(.companion(historyCompanions[idx])) }
        }
        for entry in merged.prefix(remaining) {
            let row = ProcessCapsule(frame: .zero)
            row.pillBackground = true
            switch entry {
            case .codex(let chat):
                let status = chat.turn?.status
                let phase = status?.label ?? "最近对话"
                row.set(title: chat.title, phase: phase, symbol: status?.symbol ?? "bubble.left", extra: 0)
                if hasMultipleSources {
                    row.setProviderIcon(ProviderIcon.codex)
                    row.setSourceAccent(.secondaryLabelColor)
                }
                row.onOpen = { [weak self] in self?.didChooseChat?(chat.id) }
            case .companion(let task):
                let timeText = task.completedAt.map { " · " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
                row.set(title: task.title, phase: task.agent.title + " · 最近记录" + timeText,
                        symbol: task.agent.symbol, extra: 0)
                row.setProviderIcon(task.agent.icon)
                row.setSourceAccent(task.agent.accentColor)
                row.onOpen = { [weak self] in self?.didChooseChat?(task.id) }
            }
            row.heightAnchor.constraint(equalToConstant: 38).isActive = true
            add(row, to: body)
        }
        preferredContentSize = naturalSize
    }

    private func configureInbox() {
        inboxButton.target = self
        inboxButton.action = #selector(toggleInbox)
        inboxButton.isBordered = false
        inboxButton.imagePosition = .imageLeading
        inboxButton.alignment = .left
        inboxButton.font = GlassMetrics.control
        add(inboxButton)
        inboxBody.orientation = .vertical
        inboxBody.alignment = .leading
        inboxBody.spacing = 6
        inboxTabs.selectedSegment = 0
        inboxTabs.controlSize = .small
        inboxTabs.target = self
        inboxTabs.action = #selector(changeInboxTab)
        add(inboxTabs, to: inboxBody)
        inboxScroll.drawsBackground = false
        inboxScroll.hasVerticalScroller = true
        inboxScroll.autohidesScrollers = true
        inboxScroll.scrollerStyle = .overlay
        inboxScroll.documentView = inboxDocument
        add(inboxScroll, to: inboxBody)
        let height = inboxScroll.heightAnchor.constraint(equalToConstant: 31)
        height.isActive = true
        inboxHeight = height
        syncInboxVisibility()
        updateInboxButton()
    }

    func updateInbox(pending: [PendingTaskReminder], finished: [FinishedTaskReminder]) {
        guard page == .activity, pending != pendingReminders || finished != finishedReminders else { return }
        pendingReminders = pending
        finishedReminders = finished
        updateInboxButton()
        if inboxExpanded { renderInbox(resetScroll: false) }
    }

    private func updateInboxButton() {
        let count = pendingReminders.count
        let label = count == 0 ? "任务提醒" : "任务提醒 · \(count) 项待处理"
        inboxButton.title = label
        inboxButton.image = GlassMetrics.symbol(inboxExpanded ? "chevron.down" : "chevron.right", size: 9)
        inboxButton.setAccessibilityLabel(label + (inboxExpanded ? "，已展开" : "，已收起"))
    }

    private func syncInboxVisibility() {
        inboxButton.isHidden = body.isHidden
        let attached = outer.arrangedSubviews.contains(inboxBody)
        if inboxExpanded && !body.isHidden {
            guard !attached, let index = outer.arrangedSubviews.firstIndex(of: inboxButton) else { return }
            outer.insertArrangedSubview(inboxBody, at: index + 1)
            inboxBody.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        } else if attached {
            outer.removeArrangedSubview(inboxBody)
            inboxBody.removeFromSuperview()
        }
    }

    @objc private func toggleInbox() {
        inboxExpanded.toggle()
        if inboxExpanded {
            inboxTabs.selectedSegment = pendingReminders.isEmpty ? 1 : 0
            renderInbox(resetScroll: true)
        }
        updateInboxButton()
        syncInboxVisibility()
        if inboxExpanded && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            inboxBody.wantsLayer = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.2
            fade.toValue = 1
            fade.duration = 0.17
            inboxBody.layer?.add(fade, forKey: "inboxReveal")
        }
        resizeActivity(animated: true)
    }

    @objc private func snoozeInboxItem(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? PendingTaskReminder.ID { didSnoozePending?(id) }
    }

    @objc private func changeInboxTab() { renderInbox(resetScroll: true) }

    private func renderInbox(resetScroll: Bool) {
        let pending = inboxTabs.selectedSegment == 0
        let size = pending ? pendingReminders.count : finishedReminders.count
        let rowHeight: CGFloat = 42
        let contentHeight = size == 0 ? 31 : rowHeight * CGFloat(size)
        let viewportHeight = min(contentHeight, 3 * rowHeight)
        let scrollChanged = inboxHeight?.constant != viewportHeight
        let offset = resetScroll ? 0 : inboxScroll.contentView.bounds.minY
        inboxDocument.subviews.forEach { $0.removeFromSuperview() }
        inboxDocument.frame = NSRect(x: 0, y: 0, width: width - 28, height: contentHeight)
        inboxHeight?.constant = viewportHeight
        if size == 0 {
            let note = caption(pending ? "没有待处理的审批或提问" : "暂无刚完成的任务", size: 11)
            note.frame = NSRect(x: 7, y: 7, width: width - 42, height: 17)
            inboxDocument.addSubview(note)
        }
        for index in 0..<size {
            let row = ProcessCapsule(frame: NSRect(x: 0, y: CGFloat(index) * rowHeight,
                                                   width: width - 31, height: 38))
            row.autoresizingMask = [.width]
            row.pillBackground = true
            if pending {
                let reminder = pendingReminders[index]
                let agent = CompanionAgent.allCases.first { reminder.id.chatID.hasPrefix($0.rawValue + ":") }
                let sourceTitle = agent?.title ?? "Codex"
                let phase = reminder.remindAt.map { "稍后提醒 · " + $0.formatted(date: .omitted, time: .shortened) }
                    ?? (reminder.unconfirmed ? "待确认 · 打开 \(sourceTitle)" : reminder.reason)
                row.set(title: reminder.title, phase: phase,
                        symbol: reminder.id.question ? "questionmark.circle" : "checkmark.shield", extra: 0)
                if let agent {
                    row.setProviderIcon(agent.icon)
                    row.setSourceAccent(agent.accentColor)
                }
                row.onOpen = { [weak self] in self?.didChoosePending?(reminder.id) }
                if !reminder.unconfirmed {
                    row.contextMenu = { [weak self] in
                        let menu = NSMenu()
                        let snooze = menu.addItem(withTitle: "10 分钟后提醒", action: #selector(ActivityPanel.snoozeInboxItem(_:)), keyEquivalent: "")
                        snooze.target = self
                        snooze.representedObject = reminder.id
                        return menu
                    }
                }
            } else {
                let reminder = finishedReminders[index]
                let agent = reminder.agent.flatMap(CompanionAgent.init(rawValue:))
                let prefix = agent.map { $0.title + " · 已完成 · " } ?? "已完成 · "
                row.set(title: reminder.title, phase: prefix + reminder.finishedAt.formatted(date: .omitted, time: .shortened),
                        symbol: "checkmark.circle", extra: 0)
                if let agent {
                    row.setProviderIcon(agent.icon)
                    row.setSourceAccent(agent.accentColor)
                }
                row.setResultFiles(reminder.files)
                row.onOpen = { [weak self] in self?.didChooseChat?(reminder.chatID) }
            }
            inboxDocument.addSubview(row)
        }
        inboxScroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, offset), max(0, contentHeight - viewportHeight))))
        inboxScroll.reflectScrolledClipView(inboxScroll.contentView)
        if scrollChanged && outer.arrangedSubviews.contains(inboxBody) { resizeActivity(animated: true) }
    }

    @objc private func openCodex() { didOpenCodex?() }
    @objc private func newDraft() { didSwitchToDraft?() }
    @objc private func openApprovals(_ sender: NSButton) { didOpenApprovals?(sender) }

    @objc private func chooseHandoffChat(_ sender: NSButton) {
        let menu = NSMenu()
        for chat in currentChats {
            let item = menu.addItem(withTitle: chat.title, action: #selector(startChatHandoff(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = chat.id
        }
        if currentChats.isEmpty { menu.addItem(withTitle: "暂无最近对话", action: nil, keyEquivalent: "") }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY - 2), in: sender)
    }

    @objc private func startChatHandoff(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let chat = currentChats.first(where: { $0.id == id }) else { return }
        startHandoff(id: id, title: chat.title, files: [])
    }

    @objc private func startGroupHandoff(_ sender: NSButton) {
        guard fileGroups.indices.contains(sender.tag) else { return }
        let group = fileGroups[sender.tag]
        startHandoff(id: group.id, title: group.title, files: group.files)
    }

    private func startHandoff(id: String, title: String, files: [URL]) {
        endHandoff()
        handoffReturnsToFiles = !fileBody.isHidden
        let chat = currentChats.first { $0.id == id }
        let progress: String
        if let chat, let turn = chat.turn {
            progress = turn.status == .inProgress ? chat.activePhase : turn.status.label
        } else { progress = "" }
        let form = TaskHandoffForm(title: title, initialProgress: progress, files: files)
        body.isHidden = true
        syncInboxVisibility()
        fileBody.isHidden = true
        approvalNotice.isHidden = true
        handoffForm = form
        add(form)
        form.dismiss = { [weak self] in self?.endHandoff() }
        form.sizeChanged = { [weak self] in self?.resizeActivity() }
        resizeActivity()
        didRequestHandoffFiles?(id, form.request)
    }

    func receiveHandoffFiles(_ files: [URL], request: UUID) {
        guard let handoffForm, handoffForm.request == request else { return }
        handoffForm.setFiles(files)
    }

    private func endHandoff() {
        guard let form = handoffForm else { return }
        outer.removeArrangedSubview(form)
        form.removeFromSuperview()
        handoffForm = nil
        body.isHidden = handoffReturnsToFiles
        syncInboxVisibility()
        fileBody.isHidden = !handoffReturnsToFiles
        approvalNotice.isHidden = body.isHidden || approvalNotice.stringValue.isEmpty
        resizeActivity()
    }

    private func resizeActivity(animated: Bool = false) {
        preferredContentSize = naturalSize
        didResize?(animated)
    }

    @objc private func toggleFiles(_ sender: NSButton) {
        endHandoff()
        fileBody.isHidden.toggle()
        body.isHidden = !fileBody.isHidden
        syncInboxVisibility()
        approvalNotice.isHidden = body.isHidden || approvalNotice.stringValue.isEmpty
        let showingFiles = !fileBody.isHidden
        let label = showingFiles ? "返回活动列表" : "最近文件"
        sender.image = NSImage(systemSymbolName: showingFiles ? "folder.fill" : "folder", accessibilityDescription: label)
        sender.setAccessibilityLabel(label)
        sender.toolTip = label
        filesRequest = showingFiles ? UUID() : nil
        if let filesRequest {
            openFileGroups.removeAll()
            renderFiles(nil)
            didRequestFiles?(filesRequest)
        } else {
            preferredContentSize = naturalSize
            didResize?(false)
        }
    }

    func receiveFiles(_ urls: [RecentChatFiles], request: UUID) {
        guard filesRequest == request else { return }
        renderFiles(urls)
    }

    @objc private func toggleFileGroup(_ sender: NSButton) {
        guard fileGroups.indices.contains(sender.tag) else { return }
        let id = fileGroups[sender.tag].id
        if !openFileGroups.insert(id).inserted { openFileGroups.remove(id) }
        renderFiles(fileGroups)
    }

    private func renderFiles(_ groups: [RecentChatFiles]?) {
        fileGroups = groups ?? []
        files = []

        for row in fileBody.arrangedSubviews { fileBody.removeArrangedSubview(row); row.removeFromSuperview() }
        addLine("最近文件", to: fileBody)
        if fileGroups.isEmpty { addLine(groups == nil ? "正在读取…" : "暂无可查看的本机文件", to: fileBody) }
        for (groupIndex, group) in fileGroups.enumerated() {
            let isOpen = openFileGroups.contains(group.id)
            let button = NSButton(title: group.title, target: self, action: #selector(toggleFileGroup(_:)))
            button.bezelStyle = .inline
            button.alignment = .left
            button.tag = groupIndex
            button.lineBreakMode = .byTruncatingTail
            button.font = .systemFont(ofSize: 12, weight: .semibold)
            let companionAgent = group.agent.flatMap(CompanionAgent.init(rawValue:))
            let sourceName = companionAgent?.title ?? "Codex"
            button.setAccessibilityLabel((isOpen ? "收起 " : "展开 ") + group.title + "，" + sourceName)
            let disclosure = NSImageView(image: NSImage(systemSymbolName: isOpen ? "chevron.down" : "chevron.right", accessibilityDescription: nil) ?? NSImage())
            let appIcon = NSImageView(image: companionAgent?.icon ?? ProviderIcon.codex ?? NSImage())
            appIcon.imageScaling = .scaleProportionallyUpOrDown
            if companionAgent == nil { appIcon.contentTintColor = .labelColor }
            appIcon.widthAnchor.constraint(equalToConstant: 15).isActive = true
            appIcon.heightAnchor.constraint(equalToConstant: 15).isActive = true
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let groupRow = NSStackView(views: [disclosure, appIcon, button])
            if isOpen {
                let openLabel = "打开 " + group.title
                let openChat = NSButton(image: NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: openLabel) ?? NSImage(),
                                        target: self, action: #selector(openFileGroupChat(_:)))
                openChat.isBordered = false
                openChat.toolTip = "打开对应对话"
                openChat.setAccessibilityLabel(openLabel)
                openChat.tag = groupIndex
                groupRow.addArrangedSubview(openChat)
            }
            if isOpen && companionAgent == nil {
                let label = "打包 " + group.title
                let pack = NSButton(image: NSImage(systemSymbolName: "archivebox", accessibilityDescription: label) ?? NSImage(),
                                    target: self, action: #selector(startGroupHandoff(_:)))
                pack.isBordered = false
                pack.toolTip = "生成交接包"
                pack.tag = groupIndex
                groupRow.addArrangedSubview(pack)
            }
            add(groupRow, to: fileBody)
            guard isOpen else { continue }
            for url in group.files {
                let index = files.count
                files.append(url)
                let canOpen = DeliveryFiles.canOpen(url)
                let file = NSButton(title: url.lastPathComponent, target: self,
                                    action: canOpen ? #selector(openFile(_:)) : #selector(revealFile(_:)))
                file.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
                file.imagePosition = .imageLeading
                file.bezelStyle = .inline
                file.lineBreakMode = .byTruncatingMiddle
                file.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                file.tag = index
                file.toolTip = (canOpen ? "打开 " : "在访达中显示 ") + url.lastPathComponent
                let row = NSStackView(views: [file, NSView()])
                let shelfLabel = "收入文件中转站 " + url.lastPathComponent
                let shelf = NSButton(image: NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: shelfLabel) ?? NSImage(),
                                     target: self, action: #selector(saveFileToShelf(_:)))
                shelf.isBordered = false
                shelf.toolTip = "收入文件中转站"
                shelf.setAccessibilityLabel(shelfLabel)
                shelf.tag = index
                row.addArrangedSubview(shelf)
                if canOpen {
                    let label = "在访达中显示 " + url.lastPathComponent
                    let reveal = NSButton(image: NSImage(systemSymbolName: "folder", accessibilityDescription: label) ?? NSImage(),
                                          target: self, action: #selector(revealFile(_:)))
                    reveal.isBordered = false
                    reveal.toolTip = label
                    reveal.setAccessibilityLabel(label)
                    reveal.tag = index
                    row.addArrangedSubview(reveal)
                }
                let indent = NSView()
                indent.widthAnchor.constraint(equalToConstant: 19).isActive = true
                add(NSStackView(views: [indent, row]), to: fileBody)
            }
        }
        preferredContentSize = naturalSize
        didResize?(false)
    }

    @objc private func openFile(_ sender: NSButton) {
        guard files.indices.contains(sender.tag) else { return }
        let url = files[sender.tag]
        if DeliveryFiles.canOpen(url), NSWorkspace.shared.open(url) { return }
        revealFile(sender)
    }

    @objc private func revealFile(_ sender: NSButton) {
        guard files.indices.contains(sender.tag) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([files[sender.tag]])
    }

    @objc private func saveFileToShelf(_ sender: NSButton) {
        guard files.indices.contains(sender.tag) else { return }
        didSaveFileToShelf?(files[sender.tag])
    }

    @objc private func openFileGroupChat(_ sender: NSButton) {
        guard fileGroups.indices.contains(sender.tag) else { return }
        didChooseChat?(fileGroups[sender.tag].id)
    }
}

private final class PlaceholderEditor: NSTextView {
    var placeholder = "说点什么…" { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            (placeholder as NSString).draw(at: NSPoint(x: 5, y: 6), withAttributes: [
                .font: font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.placeholderTextColor
            ])
        }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}

final class RailButtons: NSView {
    var acceptsClicks = false
    override func hitTest(_ point: NSPoint) -> NSView? { acceptsClicks ? super.hitTest(point) : nil }
}

final class InlineComposer: NSView, NSTextViewDelegate {
    enum Mode { case chat }
    private(set) var mode: Mode = .chat
    private var characterName = "桌宠"
    private var chatBusy = false
    var acceptsClicks = false
    override func hitTest(_ point: NSPoint) -> NSView? { acceptsClicks ? super.hitTest(point) : nil }

    func restoreDraft(_ text: String, selection: NSRange? = nil) {
        if editor.string != text {
            editor.string = text
            editor.needsDisplay = true
            sync()
        }
        if let selection {
            let length = text.utf16.count
            let start = min(length, selection.location)
            let range = NSRange(location: start, length: min(selection.length, length - start))
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(range)
        }
    }

    let editor: NSTextView = PlaceholderEditor()
    private let scroll = NSScrollView()
    private let back = NSButton()
    private let history = NSButton()
    private let send = NSButton()
    var didChange: ((String) -> Void)?
    var didSubmit: ((String) -> Void)?
    var didCancel: (() -> Void)?
    var didToggleHistory: (() -> Void)?
    var didStopChat: (() -> Void)?

    init(draft: String, characterName: String = "桌宠") {
        self.characterName = characterName
        super.init(frame: .zero)
        for (button, icon, name, action) in [
            (back, "chevron.left", "收起闲聊输入", #selector(cancel)),
            (history, "clock.arrow.circlepath", "查看闲聊记录", #selector(toggleHistory)),
            (send, "arrow.up.circle.fill", "发送闲聊（回车）", #selector(submit))
        ] {
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: name)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.target = self
            button.action = action
            button.toolTip = name
            button.setAccessibilityLabel(name)
            addSubview(button)
        }
        history.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        send.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 23, weight: .medium)
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        editor.isRichText = false
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: 0, height: 6)
        editor.textContainer?.widthTracksTextView = true
        editor.font = .systemFont(ofSize: 13)
        editor.allowsUndo = true
        editor.string = draft
        editor.delegate = self
        editor.setAccessibilityLabel("闲聊输入")
        scroll.documentView = editor
        addSubview(scroll)
        setCharacterName(characterName)
        sync()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        back.frame = NSRect(x: 5, y: 5, width: 24, height: 27)
        history.frame = NSRect(x: 29, y: 5, width: 24, height: 27)
        send.frame = NSRect(x: bounds.width - 35, y: 4, width: 30, height: 30)
        scroll.frame = NSRect(x: 56, y: 3, width: max(40, bounds.width - 94), height: bounds.height - 6)
        editor.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(scroll.contentSize.height, editor.frame.height)))
    }

    var preferredHeight: CGFloat {
        let lines = editor.string.split(separator: "\n", omittingEmptySubsequences: false)
        let estimate = lines.reduce(0) { $0 + max(1, ($1.count + 34) / 35) }
        return CGFloat(max(38, min(86, 38 + (estimate - 1) * 16)))
    }

    func textDidChange(_ notification: Notification) {
        sync()
        didChange?(editor.string)
    }

    private var canSubmit: Bool {
        !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && editor.string.utf8.count <= 4000
    }
    private func sync() {
        send.isEnabled = canSubmit || chatBusy
        send.image = NSImage(systemSymbolName: chatBusy ? "stop.circle.fill" : "arrow.up.circle.fill", accessibilityDescription: nil)
        send.contentTintColor = send.isEnabled ? .controlAccentColor : .tertiaryLabelColor
        send.toolTip = chatBusy ? "停止闲聊" : "发送闲聊（回车）"
        send.setAccessibilityLabel(send.toolTip)
    }
    func setCharacterName(_ name: String) {
        characterName = name
        let display = name.isEmpty ? "桌宠" : name
        (editor as? PlaceholderEditor)?.placeholder = "和\(display)说点什么…"
        editor.setAccessibilityLabel("和\(display)闲聊")
    }
    func setChatBusy(_ value: Bool) { chatBusy = value; sync() }
    @objc func submit() {
        if chatBusy { didStopChat?(); return }
        if canSubmit { didSubmit?(editor.string) }
    }
    @objc private func cancel() { didCancel?() }
    @objc private func toggleHistory() { didToggleHistory?() }
}

// The visible rim behind the main capsule remains clickable.
final class TaskStackBack: NSView {
    var onClick: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

final class ProcessCapsule: NSView {
    private final class SurfaceButton: NSButton {
        var contextMenu: (() -> NSMenu?)?
        var allowsReordering = false {
            didSet { if oldValue != allowsReordering { window?.invalidateCursorRects(for: self) } }
        }
        var onDrag: ((NSPoint, NSPoint) -> Void)?
        var onDrop: ((NSPoint) -> Void)?
        private var dragOrigin: NSPoint?
        private var didDrag = false

        override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() ?? super.menu(for: event) }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            allowsReordering || super.acceptsFirstMouse(for: event)
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            if allowsReordering { addCursorRect(bounds, cursor: .openHand) }
        }

        override func mouseDown(with event: NSEvent) {
            guard allowsReordering, let window else { super.mouseDown(with: event); return }
            dragOrigin = window.convertPoint(toScreen: event.locationInWindow)
            didDrag = false
            highlight(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragOrigin, let window else { super.mouseDragged(with: event); return }
            let point = window.convertPoint(toScreen: event.locationInWindow)
            guard didDrag || hypot(point.x - dragOrigin.x, point.y - dragOrigin.y) >= 5 else { return }
            didDrag = true
            highlight(false)
            onDrag?(dragOrigin, point)
        }

        override func mouseUp(with event: NSEvent) {
            guard dragOrigin != nil else { super.mouseUp(with: event); return }
            dragOrigin = nil
            highlight(false)
            if didDrag, let window {
                onDrop?(window.convertPoint(toScreen: event.locationInWindow))
            } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
                sendAction(action, to: target)
            }
            didDrag = false
        }
    }
    private let completionLight = NSView()
    private let sourceAccent = NSView()
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let completionQuota = NSTextField(labelWithString: "")
    let checklist: TaskChecklistButton = {
        let btn = TaskChecklistButton("展开任务进度", symbol: "chevron.up", pointSize: 10, weight: .semibold)
        btn.rotatesWhenExpanded = true
        return btn
    }()
    func showChecklist(_ visible: Bool) {
        guard checklist.isHidden == visible else { return }
        checklist.isHidden = !visible
        needsLayout = true
    }
    private let fileButton = NSButton()
    private let count = NSButton()
    private let button = SurfaceButton()
    var onOpen: (() -> Void)?
    var onShowTasks: (() -> Void)?
    var contextMenu: (() -> NSMenu?)?
    var allowsTaskReordering: Bool {
        get { button.allowsReordering }
        set { button.allowsReordering = newValue }
    }
    func configureTaskReordering(drag: @escaping (NSPoint, NSPoint) -> Void, drop: @escaping (NSPoint) -> Void) {
        button.onDrag = drag
        button.onDrop = drop
    }
    var pillBackground = false
    private var current: [String] = []
    private var completed = false
    private var completionFiles: [URL] = []
    var onResultFiles: ((NSRect, [URL]) -> Void)?
    var hasResultFiles: Bool { !fileButton.isHidden }
    var resultAnchor: NSRect { window?.convertToScreen(fileButton.convert(fileButton.bounds, to: nil)) ?? .zero }

    override init(frame: NSRect) {
        super.init(frame: frame)
        completionLight.wantsLayer = true
        completionLight.layer?.cornerRadius = 15
        completionLight.layer?.cornerCurve = .continuous
        completionLight.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.18).cgColor
        completionLight.layer?.opacity = 0
        addSubview(completionLight)
        sourceAccent.wantsLayer = true
        sourceAccent.layer?.cornerRadius = 1.25
        sourceAccent.layer?.cornerCurve = .continuous
        sourceAccent.isHidden = true
        sourceAccent.setAccessibilityElement(false)
        addSubview(sourceAccent)
        button.isBordered = false
        button.title = ""
        button.target = self
        button.action = #selector(open)
        button.contextMenu = { [weak self] in self?.contextMenu?() }
        addSubview(button)
        for item in [icon, name, detail, completionQuota, count, fileButton] { addSubview(item) }
        checklist.isHidden = true
        addSubview(checklist)
        fileButton.isBordered = false
        fileButton.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        fileButton.target = self
        fileButton.action = #selector(showCompletionFiles)
        fileButton.setAccessibilityLabel("本次任务文件")
        fileButton.toolTip = "本次任务文件"
        fileButton.isHidden = true
        completionQuota.font = .systemFont(ofSize: 10, weight: .medium)
        completionQuota.textColor = .secondaryLabelColor
        completionQuota.lineBreakMode = .byTruncatingTail
        completionQuota.isHidden = true
        completionQuota.setAccessibilityElement(false)
        count.isBordered = false
        count.target = self
        count.action = #selector(showTasks)
        name.font = .systemFont(ofSize: 12, weight: .semibold)
        detail.font = .systemFont(ofSize: 10, weight: .medium)
        detail.textColor = .secondaryLabelColor
        count.font = .systemFont(ofSize: 10, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        detail.lineBreakMode = .byTruncatingTail
        name.setAccessibilityElement(false)
        detail.setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }

    func set(title: String, phase: String, symbol: String, extra: Int) {
        let next = [title, phase, symbol, String(extra)]
        guard next != current else { return }
        current = next
        name.stringValue = title
        detail.stringValue = phase
        count.title = extra > 0 ? "\(extra + 1)" : ""
        count.isHidden = extra <= 0
        count.setAccessibilityLabel("切换任务，共 \(extra + 1) 个")
        count.toolTip = "切换任务"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
        button.setAccessibilityLabel(title + "，" + phase)
        button.toolTip = title + " · " + phase
        needsLayout = true
    }
    func setProviderIcon(_ image: NSImage?, includingCompletion: Bool = false) {
        guard !completed || includingCompletion else { return }
        guard let image else { return }
        if icon.image !== image { icon.image = image }
        icon.contentTintColor = .labelColor
    }
    func setSourceAccent(_ color: NSColor?) {
        if let color, !completed {
            sourceAccent.layer?.backgroundColor = color.withAlphaComponent(0.78).cgColor
            sourceAccent.isHidden = false
        } else {
            sourceAccent.isHidden = true
        }
    }
    func setCompletion(_ value: Bool, quota: String?, files: [URL] = []) {
        completed = value
        setResultFiles(value ? files : [])
        completionQuota.stringValue = quota ?? ""
        button.setAccessibilityValue(value ? quota : nil)
        completionQuota.isHidden = !value || quota == nil
        detail.font = .systemFont(ofSize: value ? 11 : 10, weight: value ? .semibold : .medium)
        detail.textColor = value ? .systemGreen : .secondaryLabelColor
        if value {
            sourceAccent.isHidden = true
            icon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "任务完成")
            icon.contentTintColor = .systemGreen
        }
        needsDisplay = true
        needsLayout = true
    }
    func setResultFiles(_ files: [URL]) {
        guard files != completionFiles else { return }
        completionFiles = files
        fileButton.isHidden = files.isEmpty
        fileButton.toolTip = "本次任务文件（" + String(files.count) + "）"
        if !files.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            fileButton.wantsLayer = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.18
            fileButton.layer?.add(fade, forKey: "appear")
        }
        needsLayout = true
    }
    func flashCompletion() {
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, 1, 0]
        light.keyTimes = [0, 0.28, 1]
        light.duration = 0.53
        light.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        completionLight.layer?.add(light, forKey: "completionLight")
    }
    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() ?? super.menu(for: event) }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === checklist { return checklist }
        if hit === fileButton { return fileButton }
        if hit === count, onShowTasks != nil { return count }
        return button
    }
    override func draw(_ dirtyRect: NSRect) {
        guard pillBackground || completed else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 15, yRadius: 15)
        (completed ? NSColor.systemGreen.withAlphaComponent(0.065) : NSColor.labelColor.withAlphaComponent(0.055)).setFill()
        shape.fill()
        (completed ? NSColor.systemGreen.withAlphaComponent(0.32) : NSColor.labelColor.withAlphaComponent(0.075)).setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
    }
    override func layout() {
        super.layout()
        completionLight.frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        sourceAccent.frame = NSRect(x: 3.5, y: (bounds.height - 16) / 2, width: 2.5, height: 16)
        button.frame = bounds
        icon.frame = NSRect(x: 10, y: (bounds.height - 16) / 2, width: 16, height: 16)
        let hasFiles = !fileButton.isHidden
        let showsQuota = completed && !completionQuota.isHidden
        let trailing: CGFloat = hasFiles ? 32 : (count.isHidden ? 10 : 30)
        let textWidth = max(0, bounds.width - 34 - trailing - (checklist.isHidden ? 0 : 28))
        checklist.frame = NSRect(x: bounds.width - trailing - 25, y: (bounds.height - 28) / 2, width: 28, height: 28)
        name.frame = NSRect(x: 34, y: bounds.height - (showsQuota ? 18 : 20), width: textWidth, height: 15)
        detail.frame = NSRect(x: 34, y: showsQuota ? 21 : 6, width: textWidth, height: 14)
        completionQuota.frame = NSRect(x: 34, y: 5, width: hasFiles ? textWidth : bounds.width - 44, height: 13)
        count.frame = NSRect(x: bounds.width - 31, y: hasFiles ? bounds.height - 25 : 5, width: 27, height: hasFiles ? 21 : 28)
        fileButton.frame = NSRect(x: bounds.width - 32, y: count.isHidden ? (bounds.height - 24) / 2 : 4, width: 28, height: 24)
    }
    @objc private func open() { onOpen?() }
    @objc private func showTasks() { onShowTasks?() }

    @objc private func showCompletionFiles() {
        if let onResultFiles {
            let valid = completionFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
            setResultFiles(valid)
            if !valid.isEmpty { onResultFiles(resultAnchor, valid) }
            return
        }
        let menu = NSMenu()
        for url in completionFiles where FileManager.default.fileExists(atPath: url.path) {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openCompletionFile(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
            item.target = self
            item.representedObject = url
            menu.addItem(item)
        }
        guard menu.numberOfItems > 0 else {
            fileButton.isHidden = true
            needsLayout = true
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: fileButton.frame.minX, y: fileButton.frame.minY), in: self)
    }

    @objc private func openCompletionFile(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL, FileManager.default.fileExists(atPath: url.path) else { return }
        if DeliveryFiles.canOpen(url), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

private final class ReviewDocument: NSView {
    override var isFlipped: Bool { true }
}

private class ReviewButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class ReviewBodyButton: ReviewButton {
    weak var scrollView: NSScrollView?

    override func scrollWheel(with event: NSEvent) {
        scrollView?.scrollWheel(with: event)
    }
}

private final class ReviewCardSurface: NSView {
    let openBody = ReviewBodyButton(frame: .zero)

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard !openBody.isHidden else { return hit }
        var ancestor: NSView? = hit
        while let candidate = ancestor, candidate !== self {
            if candidate is NSButton || candidate is NSScroller { return hit }
            ancestor = candidate.superview
        }
        return openBody
    }
}

private final class ReviewChoiceButton: ReviewButton {
    private var hoverArea: NSTrackingArea?
    private var hovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let active = hovered || cell?.isHighlighted == true
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        let fill = selected ? NSColor.systemBlue.withAlphaComponent(0.20)
            : active ? NSColor.systemBlue.withAlphaComponent(0.12) : NSColor.labelColor.withAlphaComponent(0.05)
        let border = selected ? NSColor.systemBlue.withAlphaComponent(0.65)
            : active ? NSColor.systemBlue.withAlphaComponent(0.45) : NSColor.labelColor.withAlphaComponent(0.16)
        fill.setFill(); path.fill()
        border.setStroke(); path.lineWidth = 1; path.stroke()
        let color = selected ? NSColor.systemBlue : NSColor.secondaryLabelColor
        if let image = NSImage(systemSymbolName: selected ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil) {
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
                .applying(.init(paletteColors: [color]))
            let symbol = image.withSymbolConfiguration(configuration) ?? image
            symbol.draw(in: NSRect(x: 9, y: (bounds.height - 12) / 2, width: 12, height: 12))
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: NSRect(x: 29, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 39), height: 16),
            withAttributes: [.font: font ?? .systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
    }
}

private enum ReviewTextCondenser {
    static func condense(_ raw: String, maxChars: Int = 112) -> (text: String, trimmed: Bool) {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return ("", false) }
        var text = original

        // Strip common verbose English approval boilerplate when card title already states the type.
        let boilerplate = [
            #"^(?i)(do you want to (run|execute|allow) (this )?(command|tool|action)\??\s*)"#,
            #"^(?i)(allow (antigravity|codex) to (run|execute|access)\s*)"#,
            #"^(?i)(command requires approval:?\s*)"#,
            #"^(?i)(run command:?\s*)"#
        ]
        for pattern in boilerplate {
            if let range = text.range(of: pattern, options: .regularExpression) {
                text.removeSubrange(range)
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Collapse multi-line inline scripts (python3 -c '...', bash -lc '...', node -e '...', heredocs).
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.count >= 3 {
            let first = shortenPaths(lines[0])
            let scriptHint: String?
            let lower = first.lowercased()
            if lower.contains("python") && (lower.contains("-c") || lower.contains("<<")) {
                scriptHint = "python3 内联脚本（共 \(lines.count) 行）"
            } else if (lower.contains("bash") || lower.contains("zsh") || lower.contains("sh ")) && (lower.contains("-c") || lower.contains("-lc") || lower.contains("<<")) {
                scriptHint = "Shell 脚本（共 \(lines.count) 行）"
            } else if lower.contains("node ") && lower.contains("-e") {
                scriptHint = "Node 内联脚本（共 \(lines.count) 行）"
            } else if lower.contains("osascript") {
                scriptHint = "AppleScript 脚本（共 \(lines.count) 行）"
            } else if first.contains("<<") {
                scriptHint = "\(clip(first, limit: 48))（含 \(lines.count - 1) 行内容）"
            } else {
                scriptHint = nil
            }
            if let scriptHint {
                return (scriptHint, true)
            }
            let preview = lines.prefix(2).map { shortenPaths($0) }.joined(separator: "\n")
            let capped = clip(preview, limit: maxChars)
            return (capped + (lines.count > 2 ? " …（共 \(lines.count) 行）" : ""), true)
        }

        // Single or two-line text: shorten verbose paths & binary prefixes.
        text = shortenPaths(lines.joined(separator: " "))

        // Condense long chained shell commands (&& / ;).
        if text.count > maxChars {
            let parts = text.components(separatedBy: " && ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count >= 3 {
                let head = parts.prefix(2).map { clip($0, limit: 46) }.joined(separator: " && ")
                return ("\(head) 等 \(parts.count) 步", true)
            }
            return (clip(text, limit: maxChars), true)
        }
        return (text, text != original)
    }

    static func condenseLines(_ items: [String], maxLines: Int = 3, maxCharsPerLine: Int = 104) -> (lines: [String], trimmed: Bool) {
        var result: [String] = []
        var trimmed = items.count > maxLines
        for item in items.prefix(maxLines) {
            let c = condense(item, maxChars: maxCharsPerLine)
            if !c.text.isEmpty { result.append(c.text) }
            if c.trimmed { trimmed = true }
        }
        return (result, trimmed)
    }

    private static func shortenPaths(_ input: String) -> String {
        var s = input
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if !home.isEmpty {
            s = s.replacingOccurrences(of: home + "/bin/", with: "")
            s = s.replacingOccurrences(of: home, with: "~")
        }
        for prefix in ["/usr/libexec/", "/usr/local/bin/", "/opt/homebrew/bin/", "/usr/bin/", "/bin/"] {
            s = s.replacingOccurrences(of: prefix, with: "")
        }
        // Collapse deep filesystem paths (4+ components) into ~/…/parent/leaf or /…/parent/leaf.
        if let regex = try? NSRegularExpression(pattern: #"(~|/)[A-Za-z0-9._\-\u4e00-\u9fff]+(?:/[A-Za-z0-9._\-\u4e00-\u9fff]+){3,}"#) {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let full = ns.substring(with: m.range)
                let root = full.hasPrefix("~") ? "~" : ""
                let comps = full.split(separator: "/").filter { $0 != "~" }
                if comps.count >= 3 {
                    let short = "\(root)/…/\(comps[comps.count - 2])/\(comps[comps.count - 1])"
                    s = (s as NSString).replacingCharacters(in: m.range, with: short)
                }
            }
        }
        return s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
    }

    private static func clip(_ s: String, limit: Int) -> String {
        guard s.count > limit else { return s }
        return String(s.prefix(max(12, limit - 1))).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

final class ReviewPanel: NSViewController, NSTextFieldDelegate {
    private let card = ReviewCardSurface()
    private let scroll = NSScrollView()
    private let decisionFooter = NSStackView()
    private var scrollBottom: NSLayoutConstraint!
    private var document = ReviewDocument()
    private var signature = ""
    private var choices: [String: String] = [:]
    private var typedChoices: Set<String> = []
    private var submittedKey: String?
    private var fields: [String: NSTextField] = [:]
    private var radios: [String: [NSButton]] = [:]
    private var submitButton: NSButton?
    private var activeReview: LiveReview?
    private var expandedDetails: Set<String> = []
    var showingReadOnlyNotice: Bool { activeReview?.method == LiveReview.noticeMethod }
    private var selectedKey: String?
    private let cardWidth: CGFloat = 256
    private let inset: CGFloat = 10
    var onConnect: (() -> Void)?
    var onClose: (() -> Void)?
    var onSnooze: ((LiveReview) -> Void)?
    var onAccessibilitySettings: (() -> Void)?
    var onOpenNative: ((String?) -> Void)?
    var onDecision: ((LiveReview, String) -> Void)?
    var canSubmitDecision: ((LiveReview) -> Bool)?
    var onAnswers: ((LiveReview, [String: String]) -> Void)?
    var threadTitle: ((String) -> String)?
    var requiresHandoff: ((LiveReview) -> Bool)?

    func focusReview(_ review: LiveReview) {
        selectedKey = review.key
        signature = ""
    }

    override func loadView() {
        card.frame = NSRect(x: 0, y: 0, width: cardWidth, height: 110)
        view = card
        let open = card.openBody
        open.frame = card.bounds
        open.autoresizingMask = [.width, .height]
        open.isBordered = false
        open.title = ""
        open.isHidden = true
        open.setAccessibilityLabel("在 Codex 打开对应审批")
        open.scrollView = scroll
        open.target = self
        open.action = #selector(openReadOnlyApproval)
        card.addSubview(open)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // On unusually small displays the card can be narrower than its
        // content; keep every decision reachable instead of clipping it.
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        decisionFooter.translatesAutoresizingMaskIntoConstraints = false
        decisionFooter.alignment = .centerY
        decisionFooter.spacing = 5
        decisionFooter.isHidden = true
        view.addSubview(decisionFooter)
        scrollBottom = scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: inset)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset),
            scroll.topAnchor.constraint(equalTo: view.topAnchor, constant: inset),
            scrollBottom,
            decisionFooter.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -inset),
            decisionFooter.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset),
            decisionFooter.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    func update(_ reviews: [LiveReview], enabled: Bool, status: String) {
        _ = view
        let selected = reviews.first { $0.key == selectedKey } ?? reviews.first
        let submissionFailed = selected.map { requiresHandoff?($0) == true } ?? false
        let keys = reviews.map(\.key).joined(separator: "|")
        let isExpanded = selected.map { expandedDetails.contains($0.key) } ?? false
        let next = "\(enabled):\(status):\(keys):\(selected?.key ?? ""):\(submissionFailed):\(isExpanded)"
        if signature == next,
           NSDictionary(dictionary: activeReview?.payload ?? [:]).isEqual(to: selected?.payload ?? [:]) { return }
        let same = selected?.key == activeReview?.key && NSDictionary(dictionary: activeReview?.payload ?? [:]).isEqual(to: selected?.payload ?? [:])
        signature = next
        activeReview = selected
        selectedKey = selected?.key
        let originApp = selected?.payload["applicationTitle"] as? String
        let appName = originApp ?? "Codex"
        if let selected, submissionFailed || !selected.canRespondInPet {
            card.openBody.isHidden = false
            card.openBody.setAccessibilityLabel("在 \(appName) 打开对应请求")
        } else {
            card.openBody.isHidden = true
        }
        if !same { choices = [:]; typedChoices = []; submittedKey = nil }
        fields = [:]
        radios = [:]
        submitButton = nil
        for child in decisionFooter.arrangedSubviews {
            decisionFooter.removeArrangedSubview(child)
            child.removeFromSuperview()
        }
        decisionFooter.isHidden = true
        scrollBottom.constant = inset

        let body = NSStackView()
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 5
        body.translatesAutoresizingMaskIntoConstraints = false
        document = ReviewDocument()
        document.addSubview(body)
        let width = cardWidth - 2 * inset
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            body.topAnchor.constraint(equalTo: document.topAnchor),
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.widthAnchor.constraint(equalToConstant: width)
        ])

        func line(_ text: String, heading: Bool = false) {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: heading ? 13 : 12, weight: heading ? .semibold : .regular)
            label.textColor = heading ? .labelColor : .secondaryLabelColor
            label.maximumNumberOfLines = 0
            label.preferredMaxLayoutWidth = width
            label.isSelectable = !heading
            add(label, to: body)
        }

        func addCondensed(_ raw: String, heading: Bool = false) {
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if isExpanded {
                line(String(raw.prefix(1600)), heading: heading)
                addToggleDetailButton(expanded: true)
            } else {
                let c = ReviewTextCondenser.condense(raw)
                line(c.text, heading: heading)
                if c.trimmed { addToggleDetailButton(expanded: false) }
            }
        }

        func addCondensedList(_ items: [String], firstHeading: Bool = false) {
            guard !items.isEmpty else { return }
            if isExpanded {
                for item in items.prefix(6) {
                    line(String(item.prefix(800)), heading: firstHeading && item == items.first)
                }
                addToggleDetailButton(expanded: true)
            } else {
                let c = ReviewTextCondenser.condenseLines(items)
                for (i, item) in c.lines.enumerated() {
                    line(item, heading: firstHeading && i == 0)
                }
                if c.trimmed { addToggleDetailButton(expanded: false) }
            }
        }

        func addToggleDetailButton(expanded: Bool) {
            let btn = ReviewButton(title: expanded ? "收起原文" : "查看原文", target: self, action: #selector(toggleExpandedDetail))
            btn.isBordered = false
            btn.font = .systemFont(ofSize: 10.5, weight: .medium)
            btn.contentTintColor = .controlAccentColor
            btn.alignment = .left
            add(btn, to: body)
        }

        func explain(_ detail:String) {
            guard LocalNotes.enabled("review"), !detail.isEmpty, selected?.isQuestion == false else {return}
            let hint=NSTextField(wrappingLabelWithString:"")
            hint.font = .systemFont(ofSize:11,weight:.medium)
            hint.textColor = .secondaryLabelColor
            hint.maximumNumberOfLines=2;hint.lineBreakMode = .byTruncatingTail
            hint.preferredMaxLayoutWidth=width
            hint.heightAnchor.constraint(equalToConstant:30).isActive=true
            add(hint,to:body)
            ReviewSummary.attach(detail,to:hint)
        }

        let projectTitle = selected.flatMap { threadTitle?($0.thread) } ?? ""
        let heading = NSTextField(labelWithString: selected?.presentationTitle ?? "审批与提问")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let native = iconButton("arrow.up.right.square", label: "在 \(appName) 查看", action: #selector(openNative))
        let collapse = iconButton("chevron.down", label: "收起审批卡片", action: #selector(closeCard))
        var headerViews: [NSView] = [heading, NSView()]
        if selected != nil {
            headerViews.append(iconButton("clock", label: "10 分钟后提醒", action: #selector(snoozeReview)))
        }
        headerViews.append(contentsOf: [native, collapse])
        let header = NSStackView(views: headerViews)
        header.spacing = 4
        add(header, to: body)

        if reviews.count > 1 {
            let picker = NSPopUpButton()
            picker.controlSize = .small
            for (index, review) in reviews.enumerated() {
                let label = review.isQuestion ? "提问" : "审批"
                let title = threadTitle?(review.thread) ?? ""
                picker.addItem(withTitle: "\(index + 1). \(label)" + (title.isEmpty ? "" : " · " + title))
                picker.lastItem?.representedObject = review.key
            }
            if let index = reviews.firstIndex(where: { $0.key == selectedKey }) { picker.selectItem(at: index) }
            picker.target = self
            picker.action = #selector(selectReview(_:))
            add(picker, to: body)
        }
        if selected != nil && !submissionFailed && (status.contains("未确认") || status.contains("未获确认") || status.contains("已更新") ||
                               ([LiveReview.nativeApprovalMethod, LiveReview.nativeQuestionMethod,
                                 LiveReview.antigravityApprovalMethod, LiveReview.antigravityQuestionMethod].contains(selected?.method ?? "") &&
                                status.hasPrefix("正在提交到"))) {
            line(status)
        }
        if let selected {
            switch selected.kind {
            case _ where submissionFailed:
                line("提交未获确认", heading: true)
                line("请在 \(appName) 的对应对话查看请求状态。")
                addActionRow([smallButton("前往 \(appName) 处理", action: #selector(openNative))], to: body)
            case let .decision(_, detail, allowed, _):
                if !detail.isEmpty { addCondensed(detail) }
                explain(detail)
                addDecisions(allowed, to: body)
            case let .permissions(detail, _):
                addCondensed(detail)
                explain(detail)
                addDecisions(["accept", "decline"], to: body)
            case let .questions(questions):
                if questions.count > 1 { line("选完即提交；填写其他答案后请点提交。") }
                for question in questions {
                    if !question.title.isEmpty, question.title != question.text { line(question.title) }
                    line(question.text)
                    addQuestion(question, to: body)
                }
                let button = smallButton("提交答案", action: #selector(submit))
                button.isEnabled = activeReview?.acceptsAnswers(choices) == true
                button.isHidden = typedChoices.isEmpty
                submitButton = button
                addActionRow([button], to: body)
            case let .computerUse(message, detail):
                line(message, heading: true)
                addCondensed(detail)
                addDecisions(["acceptForSession", "decline"], to: body)
            case let .form(message, fields):
                line(message)
                if fields.isEmpty {
                    addDecisions(["accept", "decline", "cancel"], to: body)
                } else {
                    for field in fields { addQuestion(field.question, to: body) }
                    let submit = smallButton("提交答案", action: #selector(submit))
                    submit.isEnabled = selected.response(answers: choices) != nil
                    submitButton = submit
                    addActionRow([smallButton("拒绝", action: #selector(declineForm)), submit], to: body)
                }
            case .native:
                if selected.method == LiveReview.noticeMethod {
                    let detailLines = (selected.payload["details"] as? [String] ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    let optionLines = (selected.payload["options"] as? [String] ?? []).filter { !$0.isEmpty }
                    if let originApp {
                        addCondensedList(detailLines, firstHeading: selected.isQuestion)
                        explain(detailLines.joined(separator:" "))
                        for opt in optionLines.prefix(6) { line("· " + String(opt.prefix(160))) }
                        line("点击下方按钮在 \(originApp) 打开对应对话处理。")
                        addActionRow([smallButton("前往 \(originApp) 处理", action: #selector(openNative))], to: body)
                        break
                    }
                    if selected.isQuestion {
                        for prompt in detailLines.prefix(10) { line(String(prompt.prefix(1000)), heading: true) }
                        for opt in optionLines.prefix(6) { line("· " + String(opt.prefix(160))) }
                        addActionRow([smallButton("在 Codex 回答", action: #selector(openNative))], to: body)
                        break
                    }
                    addCondensedList(detailLines)
                    explain(detailLines.joined(separator:" "))
                    if onAccessibilitySettings != nil {
                        line("后台一键确认需要辅助功能权限。")
                    } else if status.hasPrefix("后台审批测试 · ") {
                        line(String(status.dropFirst("后台审批测试 · ".count)))
                    } else {
                        line("点击卡片或下方按钮，在 Codex 打开对应对话处理。")
                    }
                    if onAccessibilitySettings != nil {
                        addActionRow([smallButton("打开辅助功能设置", action: #selector(openAccessibilitySettings)),
                                      smallButton("前往 Codex", action: #selector(openNative))], to: body)
                    } else {
                        addActionRow([smallButton("前往 Codex 处理", action: #selector(openNative))], to: body)
                    }
                    break
                }
                let kind: String
                switch selected.method {
                case "item/commandExecution/requestApproval": kind = "终端命令审批"
                case "item/fileChange/requestApproval": kind = "文件修改审批"
                case "item/permissions/requestApproval": kind = selected.presentationTitle
                case "mcpServer/elicitation/request": kind = "连接工具的确认或表单"
                case "item/tool/requestOptionPicker": kind = "选项选择"
                case "execCommandApproval": kind = "旧版命令审批"
                case "applyPatchApproval": kind = "旧版文件修改审批"
                default: kind = "此类请求"
                }
                line("点击卡片，在 Codex 查看并处理" + kind + "。")
                if let message = selected.payload["message"] as? String ?? selected.payload["reason"] as? String,
                   !message.isEmpty, message.count <= 8000 { addCondensed(message) }
            }
            if !projectTitle.isEmpty { line(projectTitle) }
        } else {
            line(status)
            if onAccessibilitySettings != nil {
                addActionRow([smallButton("打开辅助功能设置", action: #selector(openAccessibilitySettings))], to: body)
            } else if !enabled {
                addActionRow([smallButton("连接本机 Codex", action: #selector(connect))], to: body)
            }
        }
        let height = ceil(document.fittingSize.height)
        document.frame.size = NSSize(width: width, height: height)
        preferredContentSize = NSSize(width: cardWidth, height: min(height, decisionFooter.isHidden ? 284 : 252)
                                       + 2 * inset + (decisionFooter.isHidden ? 0 : 31))
        scroll.documentView = document
    }

    @objc private func toggleExpandedDetail() {
        guard let key = activeReview?.key else { return }
        if expandedDetails.contains(key) { expandedDetails.remove(key) } else { expandedDetails.insert(key) }
        signature = ""
        onRefresh?()
    }

    @objc private func openAccessibilitySettings() { onAccessibilitySettings?() }

    private func add(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func smallButton(_ title: String, action: Selector) -> NSButton {
        let button = ReviewButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    private func iconButton(_ name: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage()
        let button = ReviewButton(image: image, target: self, action: action)
        button.isBordered = false
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    private func addActionRow(_ buttons: [NSButton], to stack: NSStackView) {
        let row = NSStackView(views: [NSView()] + buttons)
        row.spacing = 5
        add(row, to: stack)
    }

    private func addDecisions(_ decisions: [String], to stack: NSStackView) {
        let captions = ["accept": "允许本次", "acceptForSession": "本次会话允许", "decline": "拒绝", "cancel": "取消"]
        let main = decisions.filter { decision in
            if decision == "acceptForSession" { return !decisions.contains("accept") }
            if decision == "cancel" { return !decisions.contains("decline") }
            return true
        }
        let secondary = decisions.filter { !main.contains($0) }
        if !secondary.isEmpty {
            let options = iconButton("ellipsis", label: "更多选项", action: #selector(showDecisionOptions(_:)))
            options.isEnabled = activeReview.map { canSubmitDecision?($0) ?? true } ?? false
            options.menu = NSMenu()
            for decision in secondary {
                let item = options.menu?.addItem(withTitle: captions[decision] ?? decision,
                                                 action: #selector(decideMenu(_:)), keyEquivalent: "")
                item?.target = self
                item?.representedObject = decision
            }
            decisionFooter.addArrangedSubview(options)
        }
        let buttons = main.reversed().map { decision in
            let button = smallButton(captions[decision] ?? decision, action: #selector(decide(_:)))
            if let review = activeReview { button.isEnabled = canSubmitDecision?(review) ?? true }
            button.identifier = NSUserInterfaceItemIdentifier(decision)
            if decision == "accept" || decision == "acceptForSession" { button.bezelColor = .systemBlue }
            return button
        }
        buttons.forEach { decisionFooter.addArrangedSubview($0) }
        decisionFooter.isHidden = false
        scrollBottom.constant = inset + 31
    }

    @objc private func showDecisionOptions(_ sender: NSButton) {
        sender.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 3), in: sender)
    }

    @objc private func decideMenu(_ item: NSMenuItem) {
        if let decision = item.representedObject as? String { submitDecision(decision) }
    }

    private func addQuestion(_ q: ReviewQuestion, to stack: NSStackView) {
        for option in q.options {
            let button = ReviewChoiceButton(title: option.label, target: self, action: #selector(selectOption(_:)))
            if let review = activeReview { button.isEnabled = canSubmitDecision?(review) ?? true }
            button.isBordered = false
            button.controlSize = .small
            button.font = .systemFont(ofSize: 12)
            button.alignment = .left
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
            button.identifier = NSUserInterfaceItemIdentifier(q.id)
            button.toolTip = option.detail.isEmpty ? option.label : option.label + "\n" + option.detail
            button.state = choices[q.id] == option.label && !typedChoices.contains(q.id) ? .on : .off
            radios[q.id, default: []].append(button)
            add(button, to: stack)
            if !option.detail.isEmpty {
                let label = NSTextField(wrappingLabelWithString: option.detail)
                label.font = .systemFont(ofSize: 11)
                label.textColor = .secondaryLabelColor
                add(label, to: stack)
            }
        }
        if q.allowsOther {
            let field = q.secret ? NSSecureTextField() : NSTextField()
            field.placeholderString = q.options.isEmpty ? "输入答案" : "其他答案"
            field.font = .systemFont(ofSize: 12)
            field.isBezeled = false
            field.drawsBackground = false
            field.identifier = NSUserInterfaceItemIdentifier(q.id)
            field.delegate = self
            if typedChoices.contains(q.id) { field.stringValue = choices[q.id] ?? "" }
            fields[q.id] = field
            if !q.options.isEmpty, !typedChoices.contains(q.id) {
                field.isHidden = true
                let other = smallButton("其他…", action: #selector(showOther(_:)))
                other.bezelStyle = .inline
                other.alignment = .left
                other.identifier = NSUserInterfaceItemIdentifier(q.id)
                add(other, to: stack)
            }
            add(field, to: stack)
        }
    }

    @objc private func showOther(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let field = fields[id] else { return }
        sender.isHidden = true
        field.isHidden = false
        view.window?.makeFirstResponder(field)
        resizeDocument()
        onRefresh?()
    }

    private func resizeDocument() {
        let height = ceil(document.fittingSize.height)
        document.frame.size.height = height
        preferredContentSize.height = min(height, 284) + 2 * inset
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func refreshSubmit() {
        submitButton?.isEnabled = activeReview?.acceptsAnswers(choices) == true
        if case .form = activeReview?.kind { submitButton?.isHidden = false }
        else { submitButton?.isHidden = typedChoices.isEmpty }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let id = field.identifier?.rawValue else { return }
        radios[id]?.forEach { $0.state = .off }
        choices[id] = field.stringValue
        typedChoices.insert(id)
        refreshSubmit()
    }

    @objc private func selectOption(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        choices[id] = sender.title
        typedChoices.remove(id)
        radios[id]?.forEach { $0.state = $0 === sender ? .on : .off }
        fields[id]?.stringValue = ""
        refreshSubmit()
        if typedChoices.isEmpty, let review = activeReview, submittedKey != review.key,
           review.acceptsAnswers(choices), canSubmitDecision?(review) ?? true {
            submittedKey = review.key
            submitAnswers(review)
        }
    }

    @objc private func selectReview(_ sender: NSPopUpButton) {
        selectedKey = sender.selectedItem?.representedObject as? String
        signature = ""
        onRefresh?()
    }

    var onRefresh: (() -> Void)?
    @objc private func connect() { onConnect?() }
    @objc private func closeCard() { onClose?() }
    @objc private func snoozeReview() { if let activeReview { onSnooze?(activeReview) } }
    @objc private func openNative() {
        let selected = activeReview
        if let selected, selected.method == LiveReview.permissionHookMethod { onDecision?(selected, "cancel") }
        onOpenNative?(selected?.thread)
    }
    @objc private func openReadOnlyApproval() {
        guard !card.openBody.isHidden, activeReview != nil else { return }
        openNative()
    }
    @objc private func decide(_ sender: NSButton) {
        if let decision = sender.identifier?.rawValue { submitDecision(decision) }
    }

    @objc private func declineForm() { submitDecision("decline") }

    private func submitDecision(_ decision: String) {
        guard let review = activeReview, canSubmitDecision?(review) ?? true, let onDecision else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        onDecision(review, decision)
    }

    @objc private func submit() {
        if let review = activeReview { submitAnswers(review) }
    }

    func selectDemoOption(at index: Int, submitAfter delay: TimeInterval = 1.1) {
        guard let review = activeReview, review.owner == "perch-demo",
              case let .questions(questions) = review.kind,
              let firstQ = questions.first,
              let buttons = radios[firstQ.id],
              buttons.indices.contains(index) else { return }
        let target = buttons[index]
        choices[firstQ.id] = target.title
        typedChoices.remove(firstQ.id)
        buttons.forEach { $0.state = $0 === target ? .on : .off }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.activeReview?.key == review.key,
                  self.submittedKey != review.key else { return }
            self.submittedKey = review.key
            self.submitAnswers(review)
        }
    }

    private func submitAnswers(_ review: LiveReview) {
        guard review.acceptsAnswers(choices), canSubmitDecision?(review) ?? true, let onAnswers else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        onAnswers(review, choices)
    }
}
