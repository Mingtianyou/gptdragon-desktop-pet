import AppKit

final class MusicRailHoverRegion: NSView {
    var entered: (() -> Void)?
    var exited: (() -> Void)?
    private var tracking: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { entered?() }
    override func mouseExited(with event: NSEvent) { exited?() }
}

private final class MusicWave: NSView {
    let compact: Bool
    var playback: MusicPlayback? {
        didSet {
            if playback?.trackID != oldValue?.trackID {
                updateProfile()
            }
            if let hoverFraction { reportHover(hoverFraction) }
        }
    }
    var reduceMotion = false
    var volumeMix: CGFloat = 0 { didSet { needsDisplay = true } }
    var acceptsInput = true
    var seek: ((String, Double) -> Void)?
    var trackingChanged: (() -> Void)?
    var hoverChanged: ((CGFloat?, String?) -> Void)?
    private var scrub: Double?
    private var scrubbingTrack: String?
    private var hoverFraction: CGFloat?
    private var tracking: NSTrackingArea?
    private var profile: [CGFloat] = []
    var isScrubbing: Bool { scrub != nil }

    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        if !compact {
            setAccessibilityElement(true)
            setAccessibilityRole(.slider)
            setAccessibilityLabel("播放进度")
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { compact || !acceptsInput ? nil : super.hitTest(point) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !compact else { return }
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { updateHover(event) }
    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseExited(with event: NSEvent) { if scrub == nil { reportHover(nil) } }

    func clearHover() { reportHover(nil) }

    private func updateHover(_ event: NSEvent) {
        guard acceptsInput, !isHiddenOrHasHiddenAncestor, bounds.width > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) || isScrubbing { reportHover(fraction(at: point.x)) }
    }

    private func fraction(at x: CGFloat) -> CGFloat {
        min(1, max(0, (x - bounds.minX) / bounds.width))
    }

    private func reportHover(_ fraction: CGFloat?) {
        guard let fraction, let duration = playback?.duration, acceptsInput else {
            if hoverFraction != nil {
                hoverFraction = nil
                hoverChanged?(nil, nil)
                needsDisplay = true
            }
            return
        }
        hoverFraction = fraction
        hoverChanged?(fraction, "\(Self.time(fraction * duration)) / \(Self.time(duration))")
        needsDisplay = true
    }

    private static func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    private var position: Double {
        scrub ?? playback?.elapsed(at: ProcessInfo.processInfo.systemUptime) ?? 0
    }

    override func accessibilityValue() -> Any? {
        guard let duration = playback?.duration else { return nil }
        return "\(Self.time(position)) / \(Self.time(duration))"
    }

    override func accessibilityPerformIncrement() -> Bool { nudge(5) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-5) }

    private func nudge(_ delta: Double) -> Bool {
        guard let playback, let seek else { return false }
        seek(playback.trackID, min(playback.duration, max(0, position + delta)))
        return true
    }

    override func mouseDown(with event: NSEvent) {
        scrubbingTrack = playback?.trackID
        preview(event)
        trackingChanged?()
    }

    override func mouseDragged(with event: NSEvent) { preview(event) }

    override func mouseUp(with event: NSEvent) {
        preview(event)
        if let scrub, let scrubbingTrack, scrubbingTrack == playback?.trackID { seek?(scrubbingTrack, scrub) }
        scrub = nil
        scrubbingTrack = nil
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { clearHover() }
        trackingChanged?()
        needsDisplay = true
    }

    private func preview(_ event: NSEvent) {
        guard let playback, scrubbingTrack == playback.trackID, bounds.width > 0 else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let fraction = fraction(at: x)
        scrub = fraction * playback.duration
        reportHover(fraction)
    }

    private func updateProfile() {
        var seed: UInt64 = 14695981039346656037
        for byte in (playback?.trackID ?? "").utf8 { seed = (seed ^ UInt64(byte)) &* 1099511628211 }
        var previous: CGFloat = 0.55
        profile = (0..<29).map { i in
            seed = 2862933555777941757 &* seed &+ 3037000493
            let value = CGFloat((seed >> 24) & 0xFFFF) / 65535
            previous = 0.35 * previous + 0.65 * value
            let taper = 0.73 + 0.27 * sin((CGFloat(i) + 1) / 30 * .pi)
            return (0.24 + 0.76 * previous) * taper
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let playback, bounds.width > 0 else { return }
        let phase = reduceMotion ? 0 : playback.elapsed(at: ProcessInfo.processInfo.systemUptime)
            * Double(playback.bpm ?? 78) / 60 * 2 * .pi
        let color = NSColor.labelColor
        if compact {
            let played = NSBezierPath()
            let remaining = NSBezierPath()
            let count = 9
            let pitch = bounds.width / CGFloat(count)
            let width: CGFloat = 1.7
            let progress = min(1, position / playback.duration)
            for index in 0..<count {
                let step = Double(index)
                let envelope = 0.48 + 0.52 * sin((step + 1) / Double(count + 1) * .pi)
                let pulse = 0.38 + 0.43 * abs(sin(phase * 0.58 - step * 0.51))
                    + 0.19 * abs(cos(phase * 0.29 + step * 0.73))
                let height = max(2.5, 12 * envelope * pulse)
                let x = (step + 0.5) * pitch - width / 2
                let path = (step + 0.5) / Double(count) <= progress ? played : remaining
                path.appendRoundedRect(NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height),
                                       xRadius: width / 2, yRadius: width / 2)
            }
            color.withAlphaComponent(0.46).setFill()
            remaining.fill()
            color.withAlphaComponent(0.97).setFill()
            played.fill()
            return
        }
        guard !profile.isEmpty else { return }
        let center = bounds.midY - 2
        let progress = min(1, max(0, position / playback.duration))
        func y(at t: CGFloat, rear: Bool) -> CGFloat {
            let p = t * CGFloat(profile.count - 1)
            let index = Int(p)
            let weight = p - CGFloat(index)
            let shape = profile[index] * (1 - weight) + profile[min(profile.count - 1, index + 1)] * weight
            let envelope = min(1, t * 8, (1 - t) * 8)
            let offset: CGFloat = rear ? 1.6 : 0
            let height = (sin(t * 22 + phase * 0.24 + offset) * 0.72
                + sin(t * 39 - phase * 0.13 - offset) * 0.28) * (4.2 + 10 * shape)
            return center + height * envelope * (1 - 0.97 * volumeMix)
        }
        func ripple(rear: Bool) -> (NSBezierPath, NSBezierPath) {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 0, y: center))
            for step in 1...64 {
                let t = CGFloat(step) / 64
                line.line(to: NSPoint(x: t * bounds.width, y: y(at: t, rear: rear)))
            }
            let fill = line.copy() as! NSBezierPath
            fill.close()
            line.lineWidth = rear ? 0.65 : 0.9
            line.lineJoinStyle = .round
            return (line, fill)
        }
        let (back, backFill) = ripple(rear: true)
        let (front, frontFill) = ripple(rear: false)
        color.withAlphaComponent(0.10).setFill()
        backFill.fill()
        color.withAlphaComponent(0.17).setStroke()
        back.stroke()
        color.withAlphaComponent(0.13).setFill()
        frontFill.fill()
        color.withAlphaComponent(0.34).setStroke()
        front.stroke()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: bounds.width * progress,
                                  height: bounds.height)).addClip()
        color.withAlphaComponent(0.27).setFill()
        frontFill.fill()
        color.withAlphaComponent(0.94).setStroke()
        front.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let marker = hoverFraction ?? progress
        let x = min(bounds.width - 3, max(3, bounds.width * marker))
        let markerY = y(at: x / bounds.width, rear: false)
        if hoverFraction != nil {
            color.withAlphaComponent(0.43).setFill()
            NSBezierPath(rect: NSRect(x: x - 0.35, y: bounds.minY + 1, width: 0.7, height: bounds.height - 2)).fill()
        }
        color.withAlphaComponent(0.96).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 2.7, y: markerY - 2.7, width: 5.4, height: 5.4)).fill()
    }
}

private final class MusicVolumeSlider: NSView {
    var changed: ((Int) -> Void)?
    var trackingChanged: (() -> Void)?
    private(set) var isTracking = false
    var acceptsInput = false
    var fillMix: CGFloat = 1 { didSet { needsDisplay = true } }
    var value = 75 { didSet { if oldValue != value { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Apple Music 音量")
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { acceptsInput ? super.hitTest(point) : nil }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 1, y: bounds.midY - 5, width: max(0, bounds.width - 2), height: 10)
        let outline = NSBezierPath(roundedRect: track, xRadius: 5, yRadius: 5)
        NSColor.black.withAlphaComponent(0.23).setFill()
        outline.fill()
        NSColor.white.withAlphaComponent(0.20).setFill()
        outline.fill()
        guard value > 0, track.width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        var fill = track
        fill.size.width *= CGFloat(value) / 100 * fillMix
        NSColor.white.setFill()
        NSBezierPath(roundedRect: fill, xRadius: min(5, fill.width / 2), yRadius: 5).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    override func accessibilityValue() -> Any? { "\(value)%" }
    override func accessibilityPerformIncrement() -> Bool { nudge(5) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-5) }

    private func nudge(_ delta: Int) -> Bool {
        value = min(100, max(0, value + delta))
        changed?(value)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        isTracking = true
        preview(event)
        trackingChanged?()
    }

    override func mouseDragged(with event: NSEvent) { preview(event) }

    override func mouseUp(with event: NSEvent) {
        preview(event)
        isTracking = false
        changed?(value)
        trackingChanged?()
    }

    private func preview(_ event: NSEvent) {
        guard bounds.width > 0 else { return }
        let x = convert(event.locationInWindow, from: nil).x
        value = Int((min(1, max(0, x / bounds.width)) * 100).rounded())
    }
}

final class MusicRailView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    static let width: CGFloat = 364
    static let headerHeight: CGFloat = 100
    private static let rowHeight: CGFloat = 27
    private static let listPadding: CGFloat = 10
    private static let visibleQueueRows = 5

    var perform: ((MusicMonitor.Command) -> Void)?
    var toggleQueue: (() -> Void)?
    var openNativeQueue: (() -> Void)?
    var hoverGeometryChanged: (() -> Void)?
    var queueViewportChanged: (() -> Void)?
    var acceptsClicks = false
    var compactStatusVisible = false { didSet { if compactStatusVisible != oldValue { needsLayout = true } } }
    var isScrubbing: Bool { wave.isScrubbing || volume.isTracking }
    var queueArtworkIDs: [String] {
        guard expanded, listOpen, !tracks.isEmpty else { return [] }
        let visible = table.rows(in: table.visibleRect)
        let start = tracks.indices.contains(visible.location) ? visible.location : 0
        let count = min(tracks.count - start, max(visible.length, Self.visibleQueueRows) + 2)
        return tracks[start..<(start + count)].compactMap(\.artworkID)
    }
    private(set) var listOpen = false
    private var expanded = false
    private var shown = false
    private var reduceMotion = false
    private var playback: MusicPlayback?
    private struct QueueTrack: Equatable {
        let label: String
        let artworkID: String?
    }
    private var tracks: [QueueTrack] = []
    private var queueSnapshot: MusicQueueSnapshot?
    private var artwork: ((String) -> NSImage?)?
    private var animation: Timer?
    private var volumeTransition: Timer?
    private var showingVolume = false
    private var volumeMix: CGFloat = 0
    private var hoverPosition: CGFloat?

    private let compactWave = MusicWave(compact: true)
    private let wave = MusicWave(compact: false)
    private let header = NSView()
    private let cover = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let hoverPill = NSView()
    private let hoverTime = NSTextField(labelWithString: "")
    private let previous = NSButton()
    private let playPause = NSButton()
    private let next = NSButton()
    private let speaker = NSButton()
    private let volume = MusicVolumeSlider()
    private let playlist = NSButton()
    private let queueFallback = NSButton()
    private let queueStatus = NSTextField(labelWithString: "")
    private let queueDivider = NSBox()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let artworkPlaceholder = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(compactWave)
        addSubview(header)
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerCurve = .continuous
        cover.layer?.cornerRadius = 15
        cover.layer?.masksToBounds = true
        cover.layer?.borderWidth = 0.5
        cover.setAccessibilityElement(false)
        title.font = GlassMetrics.heading
        title.wantsLayer = true
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1

        configure(previous, "backward.end.fill", "上一首", #selector(previousTrack))
        configure(playPause, "pause.fill", "暂停", #selector(togglePlayback))
        configure(next, "forward.end.fill", "下一首", #selector(nextTrack))
        configure(speaker, "speaker.wave.2", "音量", #selector(toggleVolume))
        configure(playlist, "music.note.list", "接下来播放", #selector(showQueue))
        for view in [cover, title, wave, previous, playPause, next, speaker, volume, playlist, hoverPill] {
            header.addSubview(view)
        }
        hoverPill.wantsLayer = true
        hoverPill.layer?.cornerRadius = 8
        hoverPill.layer?.cornerCurve = .continuous
        hoverPill.layer?.borderWidth = 0.5
        hoverPill.addSubview(hoverTime)
        hoverPill.isHidden = true
        hoverTime.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        hoverTime.alignment = .center
        hoverTime.textColor = .labelColor
        volume.isHidden = true
        volume.changed = { [weak self] in self?.perform?(.volume($0)) }
        volume.trackingChanged = { [weak self] in self?.hoverGeometryChanged?() }
        wave.seek = { [weak self] id, seconds in self?.perform?(.seek(id, seconds)) }
        wave.trackingChanged = { [weak self] in self?.hoverGeometryChanged?() }
        wave.hoverChanged = { [weak self] fraction, text in
            guard let self else { return }
            self.hoverPosition = fraction
            if let text, self.hoverTime.stringValue != text { self.hoverTime.stringValue = text }
            self.layoutHoverTime()
        }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("track"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(queueBoundsDidChange),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
        scroll.isHidden = true
        queueDivider.boxType = .separator
        queueDivider.isHidden = true
        addSubview(queueDivider)
        queueStatus.font = .systemFont(ofSize: 11)
        queueStatus.alignment = .center
        queueStatus.textColor = .secondaryLabelColor
        queueStatus.isHidden = true
        addSubview(queueStatus)
        queueFallback.title = "在音乐中查看队列"
        queueFallback.font = GlassMetrics.control
        queueFallback.isBordered = false
        queueFallback.target = self
        queueFallback.action = #selector(showNativeQueue)
        queueFallback.isHidden = true
        addSubview(queueFallback)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        animation?.invalidate()
        volumeTransition?.invalidate()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { acceptsClicks ? super.hitTest(point) : nil }

    private func configure(_ button: NSButton, _ symbol: String, _ label: String, _ action: Selector) {
        button.isBordered = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        setIcon(button, symbol, label)
    }

    private func setIcon(_ button: NSButton, _ symbol: String, _ label: String) {
        button.image = GlassMetrics.symbol(symbol, label: label, size: button === playPause ? 17 : 13)
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    func installStatus(_ quota: NSButton, _ bell: NSButton) {
        header.addSubview(quota)
        header.addSubview(bell)
        quota.identifier = NSUserInterfaceItemIdentifier("musicQuota")
        bell.identifier = NSUserInterfaceItemIdentifier("musicBell")
        needsLayout = true
    }

    func height(showList: Bool) -> CGFloat {
        let rows = min(Self.visibleQueueRows, max(1, tracks.count))
        return Self.headerHeight + (showList ? Self.listPadding + CGFloat(rows) * Self.rowHeight : 0)
    }

    func setPresentation(shown: Bool, expanded: Bool, listOpen: Bool, reduceMotion: Bool) {
        let layoutChanged = self.expanded != expanded || self.listOpen != listOpen
        self.shown = shown
        self.expanded = expanded
        self.listOpen = listOpen
        self.reduceMotion = reduceMotion
        compactWave.reduceMotion = reduceMotion
        wave.reduceMotion = reduceMotion
        updateMorph()
        updateQueueVisibility()
        if !expanded {
            wave.clearHover()
            if showingVolume || volumeMix > 0 { setVolumeMode(false, animated: false) }
            wave.acceptsInput = false
        } else if volumeTransition == nil {
            wave.acceptsInput = !showingVolume
        }
        if layoutChanged { needsLayout = true }
        updateAnimation()
    }

    func updatePlayback(_ value: MusicPlayback?, artwork: @escaping (String) -> NSImage?) {
        let previous = playback
        playback = value
        self.artwork = artwork
        compactWave.playback = value
        wave.playback = value
        if let value {
            if title.stringValue != value.title {
                crossfade(title)
                title.stringValue = value.title
                title.toolTip = value.title
            }
            updateCover(artwork(value.trackID) ?? artworkPlaceholder)
            if previous?.playing != value.playing {
                setIcon(playPause, value.playing ? "pause.fill" : "play.fill", value.playing ? "暂停" : "播放")
            }
            if !volume.isTracking { volume.value = value.volume }
        }
        updateAnimation()
    }

    func setQueue(_ snapshot: MusicQueueSnapshot?, sourceTracks: [MusicPlaylist.Track] = []) {
        let newTracks = (snapshot?.entries ?? []).map { entry -> QueueTrack in
            // The source is used only to identify optional cover art. The
            // row count and order come exclusively from Music's live queue.
            let matches = sourceTracks.filter { entry == $0.name || entry.hasPrefix($0.name + " ") }
            let length = matches.map(\.name.count).max()
            let best = matches.filter { $0.name.count == length }
            let track = best.count == 1 ? best.first : nil
            return QueueTrack(label: track?.name ?? entry, artworkID: track?.id)
        }
        guard newTracks != tracks || queueSnapshot != snapshot else { return }
        queueSnapshot = snapshot
        tracks = newTracks
        queueStatus.stringValue = snapshot == .empty ? "接下来没有歌曲" : "正在读取队列…"
        switch snapshot {
        case .permissionRequired:
            queueFallback.title = "在系统设置允许读取队列"
            queueFallback.toolTip = "需要桌宠的辅助功能权限"
        case .sidebarClosed:
            queueFallback.title = "在音乐中打开待播清单"
            queueFallback.toolTip = "音乐没有公开当前待播面板"
        default:
            queueFallback.title = "在音乐中查看队列"
            queueFallback.toolTip = nil
        }
        table.reloadData()
        updateQueueVisibility()
        needsLayout = true
    }

    private func updateQueueVisibility() {
        let visible = expanded && listOpen
        scroll.isHidden = !visible || tracks.isEmpty
        queueDivider.isHidden = !visible
        let showFallback = queueSnapshot != nil && queueSnapshot != .empty && tracks.isEmpty
        queueFallback.isHidden = !visible || !showFallback
        queueStatus.isHidden = !visible || !(queueSnapshot == nil || queueSnapshot == .empty)
    }

    func updateArtwork(for ids: Set<String>) {
        if let playback, ids.contains(playback.trackID) { updateCover(artwork?(playback.trackID) ?? artworkPlaceholder) }
        redrawRows(ids)
    }

    private func updateCover(_ image: NSImage?) {
        guard cover.image !== image else { return }
        crossfade(cover)
        cover.image = image
    }

    private func crossfade(_ view: NSView) {
        guard shown, expanded, !reduceMotion, !header.isHidden else { return }
        let animation = CATransition()
        animation.type = .fade
        animation.duration = 0.17
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer?.add(animation, forKey: "musicMetadata")
    }

    private func redrawRows(_ ids: Set<String>) {
        guard listOpen else { return }
        let visibleRows = tracks.indices.filter { tracks[$0].artworkID.map(ids.contains) == true }
        if !visibleRows.isEmpty {
            table.reloadData(forRowIndexes: IndexSet(visibleRows), columnIndexes: IndexSet(integer: 0))
        }
    }

    private func updateAnimation() {
        if shown, playback?.playing == true, !showingVolume, expanded || !reduceMotion {
            let rate: Double = reduceMotion ? 4 : expanded ? 24 : 14
            if animation?.timeInterval != 1 / rate {
                animation?.invalidate()
                let timer = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] timer in
                    guard let self else { timer.invalidate(); return }
                    if !self.compactWave.isHidden { self.compactWave.needsDisplay = true }
                    if !self.header.isHidden && !self.wave.isHidden { self.wave.needsDisplay = true }
                }
                timer.tolerance = 0.008
                RunLoop.main.add(timer, forMode: .common)
                animation = timer
            }
        } else {
            animation?.invalidate()
            animation = nil
        }
        (expanded ? wave : compactWave).needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        cover.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        cover.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
        hoverPill.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.90).cgColor
        hoverPill.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.24).cgColor
    }

    private func updateMorph() {
        // Keep the compact wave present until the expanded controls start appearing.
        let detail = GlassMotion.ease((bounds.width - 185) / 145)
        header.alphaValue = detail
        header.isHidden = detail <= 0
        compactWave.alphaValue = 1 - GlassMotion.ease(detail / 0.65)
        compactWave.isHidden = compactWave.alphaValue <= 0
    }

    private func layoutHoverTime() {
        guard let hoverPosition, !showingVolume, wave.frame.width > 0 else { hoverPill.isHidden = true; return }
        let width = min(wave.frame.width, ceil(hoverTime.intrinsicContentSize.width) + 16)
        let center = wave.frame.minX + wave.frame.width * hoverPosition
        let left = min(wave.frame.maxX - width, max(wave.frame.minX, center - width / 2))
        hoverPill.frame = NSRect(x: left, y: wave.frame.maxY - 2, width: width, height: 16)
        hoverTime.frame = NSRect(x: 0, y: 1, width: width, height: 14)
        hoverPill.isHidden = false
    }

    override func layout() {
        super.layout()
        updateMorph()
        compactWave.frame = NSRect(x: bounds.midX - (compactStatusVisible ? 10 : 15), y: bounds.midY - 6, width: 30, height: 12)
        guard bounds.width > 0, !header.isHidden else { return }
        let w = bounds.width
        header.frame = NSRect(x: 0, y: bounds.height - Self.headerHeight, width: w, height: Self.headerHeight)
        let inset = GlassMetrics.inset
        cover.frame = NSRect(x: inset, y: 13, width: 74, height: 74)
        let controlStart = inset + 86
        let showsQuota = header.subviews.contains { $0.identifier?.rawValue == "musicQuota" && !$0.isHidden }
        let quotaGap: CGFloat = showsQuota ? 0 : 29
        title.frame = NSRect(x: controlStart, y: 74, width: max(0, w - controlStart - 111 + quotaGap), height: 21)
        let waveWidth = max(0, w - controlStart - 17)
        wave.frame = NSRect(x: controlStart, y: 31, width: waveWidth, height: 29)
        volume.frame = wave.frame.insetBy(dx: 1, dy: 0)
        layoutHoverTime()
        let step = waveWidth / 4
        for (index, button) in [previous, playPause, next, speaker].enumerated() {
            let center = controlStart + (CGFloat(index) + 0.5) * step
            button.frame = NSRect(x: center - 15, y: 7, width: 30, height: 24)
        }
        playlist.frame = NSRect(x: w - 100 + quotaGap, y: 68, width: 27, height: 25)
        for item in header.subviews {
            if item.identifier?.rawValue == "musicQuota" { item.frame = NSRect(x: w - 71, y: 68, width: 27, height: 25) }
            if item.identifier?.rawValue == "musicBell" { item.frame = NSRect(x: w - 42, y: 68, width: 27, height: 25) }
        }
        queueDivider.frame = NSRect(x: inset, y: header.frame.minY, width: max(0, w - inset * 2), height: 1)
        scroll.frame = NSRect(x: inset, y: Self.listPadding, width: max(0, w - inset * 2),
                              height: max(0, header.frame.minY - Self.listPadding))
        queueStatus.frame = NSRect(x: inset, y: Self.listPadding + 3, width: max(0, w - inset * 2), height: 17)
        queueFallback.frame = NSRect(x: inset, y: Self.listPadding, width: max(0, w - inset * 2), height: Self.rowHeight)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let track = tracks[row]
        let image = track.artworkID.flatMap { artwork?($0) } ?? artworkPlaceholder
        return MusicTrackRow(title: track.label, artwork: image)
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    @objc private func previousTrack() { perform?(.previous) }
    @objc private func togglePlayback() { perform?(.toggle) }
    @objc private func nextTrack() { perform?(.next) }
    @objc private func showQueue() { toggleQueue?() }
    @objc private func showNativeQueue() { openNativeQueue?() }
    @objc private func queueBoundsDidChange() {
        if expanded && listOpen && !tracks.isEmpty { queueViewportChanged?() }
    }
    @objc private func toggleVolume() {
        if !showingVolume, let playback { volume.value = playback.volume }
        setVolumeMode(!showingVolume, animated: !reduceMotion)
    }

    private func setVolumeMode(_ show: Bool, animated: Bool) {
        volumeTransition?.invalidate()
        volumeTransition = nil
        showingVolume = show
        wave.clearHover()
        wave.acceptsInput = false
        volume.acceptsInput = false
        let start = volumeMix
        let end: CGFloat = show ? 1 : 0
        guard animated, start != end else { applyVolumeMix(end, complete: true); return }
        let began = ProcessInfo.processInfo.systemUptime
        let duration = max(0.08, 0.26 * abs(end - start))
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tick in
            guard let self else { tick.invalidate(); return }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
            let eased = t * t * (3 - 2 * t)
            if t >= 1 { tick.invalidate(); self.volumeTransition = nil }
            self.applyVolumeMix(start + (end - start) * eased, complete: t >= 1)
        }
        applyVolumeMix(start, complete: false)
        RunLoop.main.add(timer, forMode: .common)
        volumeTransition = timer
    }

    private func applyVolumeMix(_ value: CGFloat, complete: Bool) {
        volumeMix = value
        wave.volumeMix = GlassMotion.ease(value / 0.68)
        wave.alphaValue = 1 - GlassMotion.ease((value - 0.45) / 0.55)
        volume.fillMix = GlassMotion.ease((value - 0.47) / 0.53)
        volume.alphaValue = GlassMotion.ease((value - 0.42) / 0.50)
        wave.isHidden = value >= 1
        volume.isHidden = value <= 0
        if complete {
            wave.acceptsInput = expanded && !showingVolume
            volume.acceptsInput = expanded && showingVolume
            updateAnimation()
        }
    }
}

private final class MusicTrackRow: NSView {
    private let cover = NSImageView()
    private let trackName: NSTextField
    private let divider = NSBox()

    init(title: String, artwork: NSImage?) {
        trackName = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 6
        cover.image = artwork
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 4
        cover.layer?.masksToBounds = true
        trackName.font = .systemFont(ofSize: 12)
        trackName.lineBreakMode = .byTruncatingTail
        trackName.maximumNumberOfLines = 1
        trackName.toolTip = title
        divider.boxType = .separator
        for view in [cover, trackName, divider] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        cover.frame = NSRect(x: 5, y: (bounds.height - 21) / 2, width: 21, height: 21)
        trackName.frame = NSRect(x: 37, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 48), height: 16)
        divider.frame = NSRect(x: 5, y: 0, width: max(0, bounds.width - 12), height: 1)
    }

}
