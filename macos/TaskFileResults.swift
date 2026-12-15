import AppKit

func makeFilePanel(parent: NSWindow, content: NSView, cancel: @escaping () -> Void) -> FloatingGlassPanel {
    let panel = FloatingGlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
    panel.onCancel = cancel
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hidesOnDeactivate = false
    panel.hasShadow = false
    panel.level = parent.level
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.contentView = content
    return panel
}

final class AnchoredFilePanelMotion {
    private weak var panel: FloatingGlassPanel?
    private weak var surface: NSView?
    private weak var body: NSView?
    private let anchor: () -> NSRect?
    private let keepsBodySize: Bool
    private var progress: CGFloat = 0
    private var timer: Timer?
    private var closingAnchor: NSRect?

    init(panel: FloatingGlassPanel, surface: NSView, body: NSView, keepsBodySize: Bool = false,
         anchor: @escaping () -> NSRect?) {
        self.panel = panel
        self.surface = surface
        self.body = body
        self.keepsBodySize = keepsBodySize
        self.anchor = anchor
    }

    func run(open: Bool, reduceMotion: Bool = false, completion: @escaping () -> Void) {
        timer?.invalidate()
        closingAnchor = open ? nil : anchor()
        let from = progress
        let target: CGFloat = open ? 1 : 0
        let start = ProcessInfo.processInfo.systemUptime
        let duration = max(0.07, (reduceMotion ? 0.10 : (open ? 0.25 : 0.21)) * abs(target - from))
        if keepsBodySize { body?.autoresizingMask = [] }
        render(reduceMotion: reduceMotion)
        let tick = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] tick in
            guard let self, self.panel != nil else { tick.invalidate(); return }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
            self.progress = GlassMotion.mix(from, target, t)
            self.render(reduceMotion: reduceMotion)
            if t >= 1 {
                tick.invalidate()
                self.timer = nil
                if open && self.keepsBodySize { self.body?.autoresizingMask = [.width, .height] }
                completion()
            }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }

    private func render(reduceMotion: Bool) {
        guard let panel, let host = panel.contentView, let surface else { return }
        let bounds = host.bounds
        let source = (closingAnchor ?? anchor()).map { panel.convertFromScreen($0) } ?? NSRect(x: bounds.midX, y: 0, width: 0, height: 0)
        let seed = GlassMotion.panelSeed(in: bounds, near: NSPoint(x: source.midX, y: source.midY))
        let p = reduceMotion ? 1 : GlassMotion.ease(progress)
        surface.frame = GlassMotion.frame(from: seed, to: bounds, progress: p)
        setGlassRadius(surface, radius: GlassMotion.mix(12, 16, p))
        if keepsBodySize, let body, let container = body.superview {
            body.frame = container.convert(bounds, from: host)
        }
        body?.alphaValue = reduceMotion ? 1 : GlassMotion.ease((progress - 0.68) / 0.32)
        panel.alphaValue = GlassMotion.ease(reduceMotion ? progress : progress / 0.38)
    }
}

func revealFilePanel(_ panel: FloatingGlassPanel, from parent: NSWindow, reduceMotion: Bool,
                     completion: (() -> Void)? = nil) {
    if let motion = panel.filePanelMotion {
        panel.ignoresMouseEvents = true
        if panel.parent !== parent {
            panel.alphaValue = 0
            parent.addChildWindow(panel, ordered: .above)
            panel.orderFrontRegardless()
        }
        motion.run(open: true, reduceMotion: reduceMotion) { [weak panel] in
            panel?.ignoresMouseEvents = false
            completion?()
        }
        return
    }
    panel.alphaValue = 0
    panel.ignoresMouseEvents = false
    if !reduceMotion {
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = -4
        move.toValue = 0
        move.duration = 0.18
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        panel.contentView?.layer?.add(move, forKey: "fileReveal")
    }
    parent.addChildWindow(panel, ordered: .above)
    panel.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup {
        $0.duration = reduceMotion ? 0.09 : 0.18
        panel.animator().alphaValue = 1
    } completionHandler: { completion?() }
}

func dismissFilePanel(_ panel: FloatingGlassPanel, reduceMotion: Bool, completion: (() -> Void)? = nil) {
    panel.ignoresMouseEvents = true
    let finish = {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.filePanelMotion = nil
        completion?()
    }
    if let motion = panel.filePanelMotion {
        motion.run(open: false, reduceMotion: reduceMotion, completion: finish)
        return
    }
    NSAnimationContext.runAnimationGroup {
        $0.duration = reduceMotion ? 0.09 : 0.14
        panel.animator().alphaValue = 0
    } completionHandler: { finish() }
}

private struct TaskFileGroup {
    let turnID: String
    let title: String
    let files: [URL]
    var saved: Set<URL> = []
    var pending: Set<URL> = []
    var failed: Set<URL> = []
}

private final class TaskResultAction: NSButton {
    var perform: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        target = self
        action = #selector(invoke)
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func invoke() { perform?() }
}

private final class TaskResultList: NSView {
    private final class Document: NSView { override var isFlipped: Bool { true } }
    private let document = Document()
    private let scroll = NSScrollView()
    private let heading = NSTextField(labelWithString: "本次任务文件")
    private let closeButton = TaskResultAction()
    var preview: ((URL) -> Void)?
    var save: ((String, [URL]) -> Void)?
    private var contentHeight: CGFloat = 0
    var preferredSize: NSSize { NSSize(width: 260, height: 38 + min(220, contentHeight)) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = document
        heading.font = GlassMetrics.heading
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        for view in [scroll, heading, closeButton] { addSubview(view) }
    }
    required init?(coder: NSCoder) { nil }

    func update(_ groups: [TaskFileGroup], close: @escaping () -> Void) {
        closeButton.perform = close
        let previous = scroll.contentView.bounds.origin
        for view in document.subviews { view.removeFromSuperview() }
        var y: CGFloat = 0
        for group in groups {
            let name = NSTextField(labelWithString: group.title)
            name.font = .systemFont(ofSize: 10, weight: .medium)
            name.textColor = .secondaryLabelColor
            name.lineBreakMode = .byTruncatingTail
            name.frame = NSRect(x: 5, y: y + 5, width: 145, height: 15)
            let toSave = group.files.filter { !group.saved.contains($0) && !group.pending.contains($0) }
            let saveAll = TaskResultAction(frame: NSRect(x: 157, y: y, width: 80, height: 24))
            saveAll.title = "暂存全部"
            saveAll.font = GlassMetrics.control
            saveAll.isEnabled = !toSave.isEmpty
            saveAll.perform = { [weak self] in self?.save?(group.turnID, toSave) }
            document.addSubview(name)
            document.addSubview(saveAll)
            y += 25
            for file in group.files {
                let open = TaskResultAction(frame: NSRect(x: 3, y: y, width: 180, height: 27))
                open.image = NSWorkspace.shared.icon(forFile: file.path)
                open.imageScaling = .scaleProportionallyDown
                open.imagePosition = .imageLeading
                open.alignment = .left
                open.lineBreakMode = .byTruncatingMiddle
                open.font = .systemFont(ofSize: 11)
                open.title = file.lastPathComponent
                open.toolTip = "预览 " + file.lastPathComponent
                open.perform = { [weak self] in self?.preview?(file) }
                let add = TaskResultAction(frame: NSRect(x: 210, y: y, width: 26, height: 27))
                let saved = group.saved.contains(file), pending = group.pending.contains(file), failed = group.failed.contains(file)
                let symbol = saved ? "checkmark" : (pending ? "ellipsis" : (failed ? "arrow.clockwise" : "plus.circle"))
                let label = saved ? "已暂存" : (pending ? "正在暂存" : (failed ? "暂存失败，点按重试" : "暂存到中转站"))
                add.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                    .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
                add.toolTip = label
                add.isEnabled = !saved && !pending
                add.perform = { [weak self] in self?.save?(group.turnID, [file]) }
                let launch = TaskResultAction(frame: NSRect(x: 183, y: y, width: 26, height: 27))
                launch.image = NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: "打开文件")
                launch.toolTip = "打开文件"
                launch.perform = {
                    if DeliveryFiles.canOpen(file), NSWorkspace.shared.open(file) { return }
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
                document.addSubview(launch)
                document.addSubview(open)
                document.addSubview(add)
                y += 27
            }
            y += 5
        }
        contentHeight = y
        document.setFrameSize(NSSize(width: 240, height: y))
        scroll.contentView.scroll(to: previous)
        scroll.reflectScrolledClipView(scroll.contentView)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        heading.frame = NSRect(x: 13, y: bounds.height - 26, width: 204, height: 18)
        closeButton.frame = NSRect(x: bounds.width - 32, y: bounds.height - 29, width: 23, height: 22)
        scroll.frame = NSRect(x: 9, y: 7, width: bounds.width - 18, height: max(0, bounds.height - 38))
    }
}

final class TaskFileResults {
    private weak var owner: NSWindow?
    private var list: TaskResultList?
    private(set) var listPanel: FloatingGlassPanel?
    private var listGlass: NSView?
    private var groups: [TaskFileGroup] = []
    private var monitors: [Any] = []
    private var destination = NSRect.zero
    private var visible = NSRect.zero
    var turnID: String? { groups.first?.turnID }
    var clear: Bool
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var preview: ((URL, FloatingGlassPanel) -> Void)?
    var closePreview: (() -> Void)?
    var save: (([URL], @escaping (Set<URL>) -> Void) -> Void)?
    var glassSurfaces: [NSView] { listGlass.map { [$0] } ?? [] }
    init(owner: NSWindow, clear: Bool) { self.owner = owner; self.clear = clear }
    func reset() { closeList(); groups.removeAll() }
    func position(anchor: NSRect, visible: NSRect, blocked: Bool, connected: Bool) {
        guard !blocked, connected else { closeList(); return }
        destination = anchor
        self.visible = visible
        positionList()
    }
    func toggle(turnID: String, title: String, files: [URL], anchor: NSRect, visible: NSRect) {
        if listPanel != nil { closeList(); return }
        guard let owner, !files.isEmpty else { return }
        destination = anchor
        self.visible = visible
        if self.turnID != turnID || groups.first?.files != files {
            groups = [TaskFileGroup(turnID: turnID, title: title, files: files)]
        }
        let content = TaskResultList(frame: .zero)
        content.preview = { [weak self] url in
            guard let self, let panel = self.listPanel else { return }
            self.preview?(url, panel)
        }
        content.save = { [weak self] id, urls in self?.saveFiles(id, urls: urls) }
        let surface = makeGlass(content: content, radius: 16, clear: clear, textSurface: true,
                                tintStrength: 0, interactiveEffect: false)
        let host = NSView()
        surface.autoresizingMask = [.width, .height]
        host.addSubview(surface)
        let panel = makeFilePanel(parent: owner, content: host) { [weak self] in self?.closeList() }
        panel.filePanelMotion = AnchoredFilePanelMotion(panel: panel, surface: surface, body: content) { [weak self] in
            self?.destination
        }
        listGlass = surface
        list = content
        listPanel = panel
        refreshList()
        revealFilePanel(panel, from: owner, reduceMotion: reduceMotion)
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let token = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            if let self, self.listPanel != nil, event.window !== self.listPanel,
               !(event.window === self.owner && self.destination.contains(owner.convertPoint(toScreen: event.locationInWindow))),
               event.window?.parent !== self.listPanel { self.closeList() }
            return event
        }) { monitors.append(token) }
        if let token = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            self?.closeList()
        }) { monitors.append(token) }
    }

    private func closeList() {
        guard let panel = listPanel else { return }
        closePreview?()
        list = nil
        listPanel = nil
        listGlass = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        dismissFilePanel(panel, reduceMotion: reduceMotion)
    }

    private func refreshList() {
        list?.update(groups) { [weak self] in self?.closeList() }
        positionList()
    }

    private func positionList() {
        guard let list, let panel = listPanel else { return }
        let preferred = list.preferredSize
        let bounds = visible.insetBy(dx: 6, dy: 6)
        let size = PetPlacement.fit(preferred, in: visible)
        let x = destination.midX - size.width / 2
        let y = destination.minY - size.height - 20 >= bounds.minY ? destination.minY - size.height - 20 : destination.maxY + 20
        let frame = NSRect(x: min(max(bounds.minX, x), bounds.maxX - size.width),
                           y: min(max(bounds.minY, y), bounds.maxY - size.height), width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func saveFiles(_ id: String, urls: [URL]) {
        guard let index = groups.firstIndex(where: { $0.turnID == id }), let save else { return }
        groups[index].pending.formUnion(urls)
        groups[index].failed.subtract(urls)
        refreshList()
        save(urls) { [weak self] saved in
            guard let self, let index = self.groups.firstIndex(where: { $0.turnID == id }) else { return }
            self.groups[index].pending.subtract(urls)
            self.groups[index].saved.formUnion(saved)
            self.groups[index].failed.formUnion(Set(urls).subtracting(saved))
            self.refreshList()
        }
    }
}
