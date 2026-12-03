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
    var remaining: TimeInterval = 60
    var expires: Date?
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
                let open = TaskResultAction(frame: NSRect(x: 3, y: y, width: 202, height: 27))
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
    private let button = TaskResultAction()
    private let icon = NSImageView()
    private let orb: NSView
    private let seed: NSView
    private let neck: NSView
    private let canvas: NSView
    private let entry: FloatingGlassPanel
    private var list: TaskResultList?
    private(set) var listPanel: FloatingGlassPanel?
    private var listGlass: NSView?
    private var groups: [TaskFileGroup] = []
    private var motion: Timer?
    private var expiration: Timer?
    private var monitors: [Any] = []
    private var progress: CGFloat = 0
    private var destination = NSRect.zero
    private var card = NSRect.zero
    private var visible = NSRect.zero
    private var right = true
    private var connected = false
    private var blocked = true
    private var pendingSplit = false
    private var separating = false
    var clear: Bool
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var preview: ((URL, NSWindow) -> Void)?
    var closePreview: (() -> Void)?
    var save: (([URL], @escaping (Set<URL>) -> Void) -> Void)?
    var glassSurfaces: [NSView] { [orb, seed, neck] + (listGlass.map { [$0] } ?? []) }
    var hasFiles: Bool { !groups.isEmpty }

    init(owner: NSWindow, clear: Bool) {
        self.owner = owner
        self.clear = clear
        canvas = NSView()
        canvas.autoresizingMask = [.width, .height]
        let entryContent: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectContainerView()
            glass.spacing = 14
            glass.contentView = canvas
            entryContent = glass
        } else { entryContent = canvas }
        let content = NSView()
        content.addSubview(icon)
        icon.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        icon.contentTintColor = .labelColor
        orb = makeGlass(content: content, radius: 14, clear: clear, textSurface: true, tintStrength: 0, interactiveEffect: false)
        seed = makeGlass(content: NSView(), radius: 8, clear: clear, interactiveEffect: false)
        neck = makeGlass(content: NSView(), radius: 4, clear: clear, interactiveEffect: false)
        for view in [seed, neck, orb] { canvas.addSubview(view) }
        button.setAccessibilityLabel("本次任务文件")
        button.toolTip = "本次任务文件"
        canvas.addSubview(button)
        entry = makeFilePanel(parent: owner, content: entryContent, cancel: {})
        entry.keyAllowed = false
        button.perform = { [weak self] in self?.toggleList() }
    }

    func add(turnID: String, title: String, files: [URL]) {
        guard !files.isEmpty, !groups.contains(where: { $0.turnID == turnID }) else { return }
        if progress == 0 { pendingSplit = true }
        groups.insert(TaskFileGroup(turnID: turnID, title: title, files: files), at: 0)
        refreshList()
        refreshVisibility()
    }

    func position(card: NSRect, visible: NSRect, blocked: Bool, connected: Bool) {
        self.card = card
        self.visible = visible
        self.blocked = blocked
        self.connected = connected
        let bounds = visible.insetBy(dx: 6, dy: 5)
        right = bounds.maxX - card.maxX >= card.minX - bounds.minX
        let x = right ? card.maxX + 5 : card.minX - 33
        destination = NSRect(x: min(max(x, bounds.minX), bounds.maxX - 28),
                             y: min(max(card.midY - 14, bounds.minY), bounds.maxY - 28), width: 28, height: 28)
        if blocked { closeList() }
        refreshVisibility()
        if progress > 0 { render() }
        positionList()
    }

    func reset() {
        groups.removeAll()
        pendingSplit = false
        closeList()
        refreshVisibility()
    }

    private func refreshVisibility() {
        let now = Date()
        if listPanel == nil {
            groups.removeAll { $0.expires.map { $0 <= now } == true }
        }
        let show = !blocked && !groups.isEmpty && !destination.isEmpty
        if show && listPanel == nil {
            for index in groups.indices where groups[index].expires == nil {
                groups[index].expires = now.addingTimeInterval(groups[index].remaining)
            }
        }
        expiration?.invalidate()
        if let expires = groups.compactMap(\.expires).min() {
            let timer = Timer(timeInterval: max(0.01, expires.timeIntervalSinceNow), repeats: false) { [weak self] _ in
                self?.refreshVisibility()
            }
            expiration = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        let target: CGFloat = show ? 1 : 0
        if blocked {
            motion?.invalidate()
            motion = nil
            motionTarget = 0
            progress = 0
            separating = false
            render()
        } else if motion == nil ? progress != target : motionTarget != target {
            animate(to: target)
        }
    }

    private var motionTarget: CGFloat = 0
    private func animate(to target: CGFloat) {
        motion?.invalidate()
        motionTarget = target
        separating = target == 1 && pendingSplit && connected && !reduceMotion
        if target == 1 { pendingSplit = false }
        let from = progress
        let start = ProcessInfo.processInfo.systemUptime
        let duration: TimeInterval = reduceMotion ? 0.12 : (separating ? 0.54 : 0.18)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = CGFloat(min(1, (ProcessInfo.processInfo.systemUptime - start) / duration))
            self.progress = from + (target - from) * (t * t * (3 - 2 * t))
            self.render()
            if t >= 1 { timer.invalidate(); self.motion = nil }
        }
        motion = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func render() {
        guard progress > 0, let owner else {
            entry.parent?.removeChildWindow(entry)
            entry.orderOut(nil)
            return
        }
        var sphere = destination
        var bridge: NSRect?
        if separating && progress < 1 {
            let diameter: CGFloat = 12 + 16 * progress
            let direction: CGFloat = right ? 1 : -1
            let edge = right ? card.maxX : card.minX
            let offset = connected ? (diameter / 2 + 5) * (1 - progress) : 0
            sphere = NSRect(x: destination.midX - diameter / 2 - direction * offset,
                            y: destination.midY - diameter / 2, width: diameter, height: diameter)
            if connected, progress < 0.85 {
                let width = max(1, abs(sphere.midX - edge))
                let height = max(2, 11 * (1 - progress))
                bridge = NSRect(x: min(sphere.midX, edge), y: destination.midY - height / 2, width: width, height: height)
            }
        }
        let bump: NSRect? = bridge.map { _ in
            NSRect(x: right ? card.maxX : card.minX - 9, y: destination.midY - 8, width: 9, height: 16)
        }
        let frame = sphere.union(bridge ?? sphere).union(bump ?? sphere).insetBy(dx: -2, dy: -2)
        if entry.frame != frame { entry.setFrame(frame, display: true) }
        func local(_ rect: NSRect) -> NSRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        orb.frame = local(sphere)
        setGlassRadius(orb, radius: sphere.width / 2)
        icon.frame = NSRect(x: (sphere.width - 14) / 2, y: (sphere.height - 14) / 2, width: 14, height: 14)
        icon.alphaValue = min(1, progress * 1.5)
        neck.isHidden = bridge == nil
        seed.isHidden = bump == nil
        if let bridge { neck.frame = local(bridge); setGlassRadius(neck, radius: bridge.height / 2) }
        if let bump { seed.frame = local(bump) }
        button.frame = orb.frame
        entry.alphaValue = separating ? min(1, progress * 1.6) : progress
        entry.ignoresMouseEvents = progress < 0.92
        if entry.parent == nil {
            owner.addChildWindow(entry, ordered: .above)
            entry.orderFrontRegardless()
        }
    }

    private func toggleList() {
        if listPanel != nil { closeList(); return }
        guard let owner, !groups.isEmpty else { return }
        let now = Date()
        for index in groups.indices {
            groups[index].remaining = max(5, groups[index].expires?.timeIntervalSince(now) ?? 60)
            groups[index].expires = nil
        }
        expiration?.invalidate()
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
            if let self, self.listPanel != nil, event.window !== self.entry, event.window !== self.listPanel,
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
        refreshVisibility()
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
        let x = right ? max(destination.minX, card.maxX + 5) : min(destination.maxX, card.minX - 5) - size.width
        let y = destination.minY - size.height - 5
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
