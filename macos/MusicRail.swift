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

private final class MusicButton: NSButton {
    var hoverFill = false
    var prominent = false
    var accentColor: NSColor = .controlAccentColor { didSet { updatePill(animated: false) } }
    private let pill = NSView()
    private var tracking: NSTrackingArea?
    private var hovered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pill.wantsLayer = true
        pill.layer?.cornerCurve = .continuous
        pill.alphaValue = 0
        addSubview(pill, positioned: .below, relativeTo: nil)
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        pill.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        pill.layer?.cornerRadius = side / 2
        updatePill(animated: false)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updatePill(animated: true) }
    override func mouseExited(with event: NSEvent) { hovered = false; updatePill(animated: true) }

    override func mouseDown(with event: NSEvent) {
        if hoverFill && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.08
                self.layer?.transform = CATransform3DMakeScale(0.90, 0.90, 1)
            }
        }
        super.mouseDown(with: event)
        if hoverFill && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.16
                self.layer?.transform = CATransform3DIdentity
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePill(animated: false)
    }

    private func updatePill(animated: Bool) {
        guard hoverFill else { pill.alphaValue = 0; return }
        let targetAlpha: CGFloat = prominent ? (hovered ? 0.24 : 0.13) : (hovered ? 0.11 : 0)
        pill.layer?.backgroundColor = (prominent ? accentColor : NSColor.labelColor).cgColor
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.14
                pill.animator().alphaValue = targetAlpha
            }
        } else {
            pill.alphaValue = targetAlpha
        }
    }
}

private enum MusicArtworkAccent {
    static func extract(from image: NSImage?) -> NSColor {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .controlAccentColor
        }
        let w = 8, h = 8
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return .controlAccentColor
        }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var bestScore: CGFloat = -1
        var bestHue: CGFloat = 0.58
        var bestSat: CGFloat = 0.55
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let r = CGFloat(bytes[i]) / 255
            let g = CGFloat(bytes[i + 1]) / 255
            let b = CGFloat(bytes[i + 2]) / 255
            let maxC = max(r, g, b), minC = min(r, g, b)
            let delta = maxC - minC
            guard maxC > 0.15, maxC < 0.96, delta > 0.08 else { continue }
            let sat = delta / maxC
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            let score = sat * (1 - abs(lum - 0.52))
            if score > bestScore {
                bestScore = score
                bestSat = sat
                var hue: CGFloat = 0
                if maxC == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) / 6 }
                else if maxC == g { hue = ((b - r) / delta + 2) / 6 }
                else { hue = ((r - g) / delta + 4) / 6 }
                if hue < 0 { hue += 1 }
                bestHue = hue
            }
        }
        guard bestScore > 0.08 else { return .controlAccentColor }
        let hVal = bestHue
        let sVal = min(0.74, max(0.38, bestSat))
        return NSColor(name: nil) { _ in
            let dark = AppAppearanceMode.isDark
            let base = NSColor(calibratedHue: hVal, saturation: dark ? sVal * 0.85 : sVal,
                               brightness: dark ? 0.96 : 0.62, alpha: 1.0)
            guard let rgb = base.usingColorSpace(.sRGB) else { return base }
            func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            for step in 0...10 {
                let t = CGFloat(step) / 10
                func mix(_ c: CGFloat) -> CGFloat { c * (1 - t) + (dark ? t : 0) }
                let r = mix(rgb.redComponent), g = mix(rgb.greenComponent), b = mix(rgb.blueComponent)
                let y = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
                if dark ? y >= 0.32 : y <= 0.18 {
                    return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
                }
            }
            return dark ? .white : .black
        }
    }
}

private final class MusicWave: NSView {
    let compact: Bool
    private var transitionStart = -1.0
    private var startLevel = 0.0
    private var startPosition = 0.0
    private var transition: Double {
        reduceMotion ? 1 : GlassMotion.ease((ProcessInfo.processInfo.systemUptime - transitionStart) / 0.20)
    }
    var settling: Bool { transition < 1 }
    private var level: Double {
        GlassMotion.mix(startLevel, playback?.playing == true ? 1 : 0, transition)
    }
    var playback: MusicPlayback? {
        willSet {
            if let previous = playback, let next = newValue,
               previous.trackID == next.trackID, previous.playing != next.playing, scrub == nil {
                startPosition = position
                startLevel = level
                transitionStart = ProcessInfo.processInfo.systemUptime
            } else if playback?.trackID != newValue?.trackID || newValue == nil {
                transitionStart = -1
            }
        }
        didSet {
            if playback?.trackID != oldValue?.trackID {
                updateProfile()
            }
            if let hoverFraction { reportHover(hoverFraction) }
        }
    }
    var reduceMotion = false
    var accentColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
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
        if let scrub { return scrub }
        let actual = playback?.elapsed(at: ProcessInfo.processInfo.systemUptime) ?? 0
        return settling ? GlassMotion.mix(startPosition, actual, transition) : actual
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
        transitionStart = -1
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
        let strength = 0.24 + 0.76 * level
        let phase = reduceMotion ? 0 : position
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
                let height = max(2.5, 12 * envelope * pulse * strength)
                let x = (step + 0.5) * pitch - width / 2
                let path = (step + 0.5) / Double(count) <= progress ? played : remaining
                path.appendRoundedRect(NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height),
                                       xRadius: width / 2, yRadius: width / 2)
            }
            color.withAlphaComponent(0.34).setFill()
            remaining.fill()
            accentColor.withAlphaComponent(0.95).setFill()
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
            return center + height * envelope * strength * (1 - 0.97 * volumeMix)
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
        accentColor.withAlphaComponent(0.26).setFill()
        frontFill.fill()
        accentColor.withAlphaComponent(0.94).setStroke()
        front.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let marker = hoverFraction ?? progress
        let x = min(bounds.width - 3, max(3, bounds.width * marker))
        let markerY = y(at: x / bounds.width, rear: false)
        if hoverFraction != nil {
            accentColor.withAlphaComponent(0.42).setFill()
            NSBezierPath(rect: NSRect(x: x - 0.35, y: bounds.minY + 1, width: 0.7, height: bounds.height - 2)).fill()
        }
        accentColor.withAlphaComponent(0.24).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 5.2, y: markerY - 5.2, width: 10.4, height: 10.4)).fill()
        accentColor.withAlphaComponent(0.98).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 2.8, y: markerY - 2.8, width: 5.6, height: 5.6)).fill()
    }
}

private final class MusicVolumeSlider: NSView {
    var changed: ((Int) -> Void)?
    var trackingChanged: (() -> Void)?
    private(set) var isTracking = false
    var acceptsInput = false
    var fillMix: CGFloat = 1 { didSet { needsDisplay = true } }
    var accentColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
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
        let track = NSRect(x: 1, y: bounds.midY - 4.5, width: max(0, bounds.width - 2), height: 9)
        let outline = NSBezierPath(roundedRect: track, xRadius: 4.5, yRadius: 4.5)
        NSColor.labelColor.withAlphaComponent(0.14).setFill()
        outline.fill()
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        outline.lineWidth = 0.5
        outline.stroke()
        guard value > 0, track.width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        var fill = track
        fill.size.width *= CGFloat(value) / 100 * fillMix
        accentColor.withAlphaComponent(0.88).setFill()
        NSBezierPath(roundedRect: fill, xRadius: min(4.5, fill.width / 2), yRadius: 4.5).fill()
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

private final class HoverTimePill: NSView {
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            needsDisplay = true
        }
    }

    private let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)

    var preferredWidth: CGFloat {
        let measured = (text as NSString).size(withAttributes: [.font: font]).width
        return max(34, ceil(measured) + 14)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -1)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = AppAppearanceMode.isDark
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        (dark ? NSColor(white: 0.14, alpha: 0.92) : NSColor(white: 0.99, alpha: 0.95)).setFill()
        path.fill()
        (dark ? NSColor(white: 1.0, alpha: 0.22) : NSColor(white: 0.0, alpha: 0.16)).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let textColor = dark ? NSColor(white: 0.97, alpha: 1.0) : NSColor(white: 0.10, alpha: 0.96)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style, .foregroundColor: textColor]
        let textH = ceil(font.ascender - font.descender)
        let textRect = NSRect(x: 0, y: round((bounds.height - textH) / 2), width: bounds.width, height: textH)
        (text as NSString).draw(in: textRect, withAttributes: attrs)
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
    var openChat: (() -> Void)?
    var selectTrack: ((Int, MusicQueueSnapshot) -> Void)?
    var openNativeQueue: (() -> Void)?
    var hoverGeometryChanged: (() -> Void)?
    var queueViewportChanged: (() -> Void)?
    var enableOnlineLyrics: (() -> Void)?
    var acceptsClicks = false
    var compactStatusVisible = false { didSet { if compactStatusVisible != oldValue { needsLayout = true } } }
    var isScrubbing: Bool { wave.isScrubbing || volume.isTracking || verse.dragging }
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
    private var pausedForPower = false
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
    private let coverHost = NSView()
    private let cover = NSImageView()
    private let coverBadge = NSView()
    private let coverBadgeLabel = NSTextField(labelWithString: "歌词")
    private let coverHover = MusicRailHoverRegion()
    private let coverControl = MusicButton()
    private final class CompactLyricLabel: NSTextField {
        override var allowsVibrancy: Bool { false }
        override init(frame: NSRect) {
            super.init(frame: frame)
            isEditable = false
            isSelectable = false
            isBezeled = false
            drawsBackground = false
            alignment = .center
            lineBreakMode = .byTruncatingTail
            maximumNumberOfLines = 1
            cell?.truncatesLastVisibleLine = true
        }
        required init?(coder: NSCoder) { nil }
    }

    private let verse = LyricsLines()
    private let compactText = CompactLyricLabel()
    private var compactLyricText = ""
    private var albumAccent: NSColor = .controlAccentColor
    private(set) var lyricsMode = false
    var lyricsCache = MusicLyricsCache()
    var demoLyrics: PerchLyrics?
    weak var lyricsMonitor: LyricsMetadataSource?
    var lyricsLookup: (MusicPlayback, String) async -> PerchLyrics? = PerchLyrics.online
    private var lyricsTask: Task<Void,Never>?
    private var lyricsRequest = UUID()
    private var lyricsClock: Timer?
    private let title = NSTextField(labelWithString: "")
    private let hoverPill = HoverTimePill()
    private let previous = MusicButton()
    private let playPause = MusicButton()
    private let next = MusicButton()
    private let speaker = MusicButton()
    private let volume = MusicVolumeSlider()
    private let chat = MusicButton()
    private let playlist = MusicButton()
    private let queueFallback = NSButton()
    private let queueStatus = NSTextField(labelWithString: "")
    private let queueDivider = NSBox()
    private let scroll = NSScrollView()
    private let table = MusicTrackTable()
    private let artworkPlaceholder = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(compactWave)
        compactText.font = .systemFont(ofSize: 11.5, weight: .medium)
        compactText.wantsLayer = true
        compactText.layer?.masksToBounds = false
        compactText.isHidden = true
        addSubview(compactText)
        coverControl.isBordered = false
        coverControl.title = ""
        coverControl.target = self
        coverControl.action = #selector(toggleLyrics)
        coverControl.setAccessibilityLabel("显示歌词")
        verse.isHidden = true
        verse.wantsLayer = true
        verse.layer?.masksToBounds = true
        verse.released = { [weak self] in self?.hoverGeometryChanged?() }
        verse.onEmptyClick = { [weak self] in
            guard let self, !UserDefaults.standard.bool(forKey: "PerchOnlineLyrics") else { return }
            self.enableOnlineLyrics?()
        }
        header.wantsLayer = true
        addSubview(header)
        coverHost.wantsLayer = true
        coverHost.layer?.shadowColor = NSColor.black.cgColor
        coverHost.layer?.shadowOpacity = 0.22
        coverHost.layer?.shadowRadius = 7
        coverHost.layer?.shadowOffset = CGSize(width: 0, height: -2)
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerCurve = .continuous
        cover.layer?.cornerRadius = 15
        cover.layer?.masksToBounds = true
        cover.layer?.borderWidth = 0.7
        cover.setAccessibilityElement(false)
        coverHost.addSubview(cover)
        coverBadge.wantsLayer = true
        coverBadge.layer?.cornerRadius = 7
        coverBadge.layer?.cornerCurve = .continuous
        coverBadge.alphaValue = 0
        coverBadgeLabel.font = .systemFont(ofSize: 9.5, weight: .semibold)
        coverBadgeLabel.alignment = .center
        coverBadgeLabel.textColor = .white
        coverBadge.addSubview(coverBadgeLabel)
        coverHost.addSubview(coverBadge)
        coverHover.entered = { [weak self] in self?.setCoverBadgeVisible(true) }
        coverHover.exited = { [weak self] in self?.setCoverBadgeVisible(false) }
        coverHost.addSubview(coverHover)
        title.font = GlassMetrics.heading
        title.wantsLayer = true
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1

        configure(previous, "backward.end.fill", "上一首", #selector(previousTrack))
        configure(playPause, "pause.fill", "暂停", #selector(togglePlayback))
        configure(next, "forward.end.fill", "下一首", #selector(nextTrack))
        configure(speaker, "speaker.wave.2", "音量", #selector(toggleVolume))
        configure(chat, "bubble.left", "闲聊", #selector(openChatInput))
        configure(playlist, "music.note.list", "接下来播放", #selector(showQueue))
        for b in [previous, playPause, next, speaker, chat, playlist] { b.hoverFill = true }
        playPause.prominent = true
        for view in [coverHost, coverControl, verse, title, wave, previous, playPause, next, speaker, volume, chat, playlist, hoverPill] {
            header.addSubview(view)
        }
        hoverPill.isHidden = true
        volume.isHidden = true
        volume.changed = { [weak self] in self?.perform?(.volume($0)) }
        volume.trackingChanged = { [weak self] in self?.hoverGeometryChanged?() }
        wave.seek = { [weak self] id, seconds in self?.perform?(.seek(id, seconds)) }
        wave.trackingChanged = { [weak self] in self?.hoverGeometryChanged?() }
        wave.hoverChanged = { [weak self] fraction, text in
            guard let self else { return }
            self.hoverPosition = fraction
            if let text, self.hoverPill.text != text { self.hoverPill.text = text }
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
        table.target = self
        table.action = #selector(selectQueueRow)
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
        lyricsClock?.invalidate()
        lyricsTask?.cancel()
        animation?.invalidate()
        volumeTransition?.invalidate()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsClicks, !isHiddenOrHasHiddenAncestor else { return nil }
        if !header.isHidden, coverControl.bounds.contains(coverControl.convert(point,from:superview)) {return coverControl}
        if !header.isHidden, lyricsMode, verse.bounds.contains(verse.convert(point,from:superview)) {return verse}
        if !header.isHidden, chat.bounds.contains(chat.convert(point, from: superview)) { return chat }
        if !header.isHidden, playlist.bounds.contains(playlist.convert(point, from: superview)) { return playlist }
        return super.hitTest(point)
    }

    func setChatLabel(_ label: String) {
        chat.toolTip = label
        chat.setAccessibilityLabel(label)
    }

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

    private var lastQuotaVisible: Bool?
    private var quotaVisible: Bool {
        header.subviews.contains { $0.identifier?.rawValue == "musicQuota" && !$0.isHidden }
    }
    func setPresentation(shown: Bool, expanded: Bool, listOpen: Bool, reduceMotion: Bool) {
        let layoutChanged = self.expanded != expanded || self.listOpen != listOpen || lastQuotaVisible != quotaVisible
        lastQuotaVisible = quotaVisible
        self.shown = shown
        self.expanded = expanded
        self.listOpen = listOpen
        if layoutChanged {
            playlist.prominent = listOpen
            playlist.needsLayout = true
            playlist.toolTip = listOpen ? "收起待播清单" : "接下来播放"
            playlist.setAccessibilityLabel(playlist.toolTip)
        }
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
            wave.acceptsInput = !showingVolume && !lyricsMode
        }
        if layoutChanged { needsLayout = true }
        updateAnimation()
    }

    func updatePlayback(_ value: MusicPlayback?, artwork: @escaping (String) -> NSImage?) {
        let previous = playback
        playback = value
        let metadataChanged = previous?.title != value?.title ||
            abs((previous?.duration ?? 0) - (value?.duration ?? 0)) > 1
        if lyricsMode, previous?.trackID != value?.trackID || metadataChanged {
            if value == nil { toggleLyrics() } else { reloadLyrics() }
        }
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
                updateCoverScale(playing: value.playing)
            }
            if !volume.isTracking { volume.value = value.volume }
        }
        updateAnimation()
    }

    func setQueueSyncing(_ pending: Bool) {
        table.isEnabled = !pending
        table.alphaValue = pending ? 0.68 : 1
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
        let accent = image === artworkPlaceholder ? .controlAccentColor : MusicArtworkAccent.extract(from: image)
        applyAccent(accent)
    }

    private func applyAccent(_ color: NSColor) {
        albumAccent = color
        compactWave.accentColor = color
        wave.accentColor = color
        volume.accentColor = color
        verse.accentColor = color
        playPause.accentColor = color
        updateColors()
    }

    private func updateCoverScale(playing: Bool) {
        let scale: CGFloat = playing ? 1.0 : 0.93
        let apply = {
            let cx = self.coverHost.bounds.midX, cy = self.coverHost.bounds.midY
            var t = CATransform3DMakeTranslation(cx, cy, 0)
            t = CATransform3DScale(t, scale, scale, 1)
            t = CATransform3DTranslate(t, -cx, -cy, 0)
            self.coverHost.layer?.transform = t
        }
        if reduceMotion || !expanded || !shown {
            apply()
        } else {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.24
                $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                apply()
            }
        }
    }

    private func setCoverBadgeVisible(_ visible: Bool) {
        coverBadgeLabel.stringValue = lyricsMode ? "控制" : "歌词"
        let alpha: CGFloat = visible && expanded ? 1 : 0
        if reduceMotion {
            coverBadge.alphaValue = alpha
        } else {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.15
                coverBadge.animator().alphaValue = alpha
            }
        }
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

    func setPausedForPower(_ paused: Bool) {
        guard pausedForPower != paused else { return }
        pausedForPower = paused
        updateAnimation()
    }

    @objc private func toggleLyrics() {
        guard playback != nil || lyricsMode else {return}
        setLyricsMode(!lyricsMode)
    }

    func setLyricsMode(_ enabled: Bool) {
        guard lyricsMode != enabled else { return }
        crossfade(header)
        setVolumeMode(false,animated:false)
        lyricsMode = enabled
        for control in [previous,playPause,next,speaker] { control.isHidden = lyricsMode }
        wave.isHidden = lyricsMode
        wave.acceptsInput = expanded && !lyricsMode
        verse.isHidden = !lyricsMode
        coverControl.setAccessibilityLabel(lyricsMode ? "恢复播放控制" : "显示歌词")
        coverBadgeLabel.stringValue = lyricsMode ? "控制" : "歌词"
        reloadLyrics()
        updateMorph()
        needsLayout = true
    }

    func reloadLyrics(refresh: Bool = false) {
        lyricsTask?.cancel()
        lyricsRequest = UUID()
        let request = lyricsRequest
        verse.lyrics = nil
        guard lyricsMode, let song = playback else { updateAnimation(); return }
        if song.trackID == "perch-demo-song", let demoLyrics {
            verse.lyrics = demoLyrics
            updateAnimation()
            return
        }
        if let hit = lyricsCache.get(song, refresh: refresh) {
            verse.lyrics = hit
            updateAnimation()
            return
        }
        verse.message = "正在读取歌词…"
        updateAnimation()
        readLyrics(request, attempt:0)
    }

    private func finishLyrics(_ parsed: PerchLyrics?) {
        if let parsed, let song = playback { lyricsCache.store(parsed,for:song) }
        crossfade(verse)
        let online = UserDefaults.standard.bool(forKey: "PerchOnlineLyrics")
        verse.message = online ? "暂无歌词 · 可在设置导入 LRC" : "未开启联网歌词 · 点此立即开启"
        verse.lyrics = parsed
        updateAnimation()
    }

    // Apple Music can announce a track before it exposes its artist and lyrics.
    // Bound retries to this song and re-read metadata instead of reusing a stale artist.
    private func readLyrics(_ request: UUID, attempt: Int) {
        guard request == lyricsRequest, lyricsMode, let song = playback else { return }
        guard let monitor = lyricsMonitor else { finishLyrics(nil); return }
        monitor.fetchLyrics(song.trackID) { [weak self] artist, raw in
            guard let self, self.lyricsRequest == request else { return }
            let embedded = PerchLyrics(raw)
            if embedded?.synced == true { self.finishLyrics(embedded); return }
            let artist = artist.trimmingCharacters(in:.whitespacesAndNewlines)
            let online = UserDefaults.standard.bool(forKey:"PerchOnlineLyrics")
            guard online, !artist.isEmpty, !song.title.isEmpty else {
                if (online || embedded == nil) && attempt < 2 { self.retryLyrics(request, attempt:attempt) }
                else { self.finishLyrics(embedded) }
                return
            }
            let lookup = self.lyricsLookup
            self.lyricsTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled, self?.lyricsRequest == request else {return}
                let match = await lookup(song,artist)
                guard let self, !Task.isCancelled, self.lyricsRequest == request else {return}
                if match == nil && attempt < 2 {
                    self.retryLyrics(request, attempt:attempt)
                } else {
                    self.finishLyrics(match?.synced == true ? match : embedded ?? match)
                }
            }
        }
    }

    private func retryLyrics(_ request: UUID, attempt: Int) {
        lyricsTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds:attempt == 0 ? 850_000_000 : 2_300_000_000)
            guard !Task.isCancelled else {return}
            self?.readLyrics(request, attempt:attempt+1)
        }
    }

    private func syncVerse() {
        guard lyricsMode, let song = playback else {return}
        let elapsed = song.elapsed(at: ProcessInfo.processInfo.systemUptime)
        verse.progress = song.duration > 0 ? CGFloat(min(1, max(0, elapsed / song.duration))) : 0
        let index = verse.lyrics?.current(elapsed) ?? -1
        verse.update(index:index,reduced:reduceMotion || !expanded || pausedForPower)
        let line = index >= 0 ? verse.lyrics!.lines[index].text : ""
        let display = line.isEmpty ? song.title : line
        if compactLyricText != display {
            if shown && !expanded && !reduceMotion {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.18
                compactText.layer?.add(fade,forKey:"line")
            }
            compactLyricText = display
            applyCompactLyricStyle()
        }
    }

    private func updateAnimation() {
        syncVerse()
        if shown, lyricsMode, verse.lyrics?.synced == true, expanded || playback?.playing == true {
            if lyricsClock == nil {
                let clock = Timer(timeInterval:0.16,repeats:true) { [weak self] _ in self?.syncVerse() }
                clock.tolerance = 0.035
                RunLoop.main.add(clock,forMode:.common)
                lyricsClock = clock
            }
        } else {
            lyricsClock?.invalidate()
            lyricsClock = nil
        }
        if shown, !lyricsMode, !pausedForPower, playback?.playing == true || wave.settling, !showingVolume, expanded || !reduceMotion {
            let rate: Double = reduceMotion ? 4 : expanded ? 24 : 14
            if animation?.timeInterval != 1 / rate {
                animation?.invalidate()
                let timer = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] timer in
                    guard let self else { timer.invalidate(); return }
                    if self.playback?.playing != true && !self.wave.settling {
                        timer.invalidate()
                        self.animation = nil
                    }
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
        refreshAppearance()
    }

    func refreshAppearance() {
        updateColors()
        compactText.needsDisplay = true
        hoverPill.needsDisplay = true
        verse.needsDisplay = true
    }

    private func applyCompactLyricStyle() {
        let dark = AppAppearanceMode.isDark
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        var attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .paragraphStyle: style,
            .foregroundColor: LyricPalette.compactColor(dark: dark),
        ]
        if !dark {
            attrs[.shadow] = LyricPalette.dayHalo(strong: true)
        }
        compactText.attributedStringValue = NSAttributedString(string: compactLyricText, attributes: attrs)
    }

    private func updateColors() {
        let dark = AppAppearanceMode.isDark
        let drawAppearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? effectiveAppearance
        compactText.appearance = drawAppearance
        applyCompactLyricStyle()
        drawAppearance.performAsCurrentDrawingAppearance {
            cover.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
            cover.layer?.borderColor = albumAccent.withAlphaComponent(0.32).cgColor
            coverBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.56).cgColor
        }
    }

    private func updateMorph() {
        // Keep compact content crisp at rest; begin revealing expanded controls only once morphing past compact width.
        let morphStart: CGFloat = lyricsMode ? 194 : 185
        let detail = GlassMotion.ease((bounds.width - morphStart) / max(1, 330 - morphStart))
        header.alphaValue = detail
        header.isHidden = detail <= 0
        let small = 1 - GlassMotion.ease(detail / 0.65)
        compactText.alphaValue = lyricsMode ? small : 0
        compactText.isHidden = compactText.alphaValue <= 0
        compactWave.alphaValue = lyricsMode ? 0 : small
        compactWave.isHidden = compactWave.alphaValue <= 0
    }

    private func layoutHoverTime() {
        guard !lyricsMode, let hoverPosition, !showingVolume, wave.frame.width > 0 else { hoverPill.isHidden = true; return }
        let width = min(wave.frame.width, hoverPill.preferredWidth)
        let center = wave.frame.minX + wave.frame.width * hoverPosition
        let left = min(wave.frame.maxX - width, max(wave.frame.minX, center - width / 2))
        hoverPill.frame = NSRect(x: left, y: wave.frame.maxY - 1, width: width, height: 15)
        hoverPill.isHidden = false
    }

    override func layout() {
        super.layout()
        updateMorph()
        let leading: CGFloat = compactStatusVisible ? 25 : 12
        let trailing: CGFloat = 12
        compactText.frame = NSRect(x: leading, y: round((bounds.height - 15) / 2) - 2, width: max(0, bounds.width - leading - trailing), height: 17)
        compactWave.frame = NSRect(x: bounds.midX - (compactStatusVisible ? 10 : 15), y: bounds.midY - 6, width: 30, height: 12)
        guard bounds.width > 0, !header.isHidden else { return }
        let w = bounds.width
        header.frame = NSRect(x: 0, y: bounds.height - Self.headerHeight, width: w, height: Self.headerHeight)
        let inset = GlassMetrics.inset
        coverHost.frame = NSRect(x: inset, y: 13, width: 74, height: 74)
        cover.frame = coverHost.bounds
        coverHover.frame = coverHost.bounds
        coverBadge.frame = NSRect(x: 19, y: 5, width: 36, height: 15)
        coverBadgeLabel.frame = NSRect(x: 0, y: 1, width: 36, height: 13)
        coverControl.frame = coverHost.frame
        let controlStart = inset + 86
        verse.frame = NSRect(x:controlStart,y:7,width:max(0,w-controlStart-14),height:62)
        let showsQuota = quotaVisible
        let quotaGap: CGFloat = showsQuota ? 0 : 27
        title.frame = NSRect(x: controlStart, y: 74, width: max(0, w - controlStart - 125 + quotaGap), height: 21)
        let waveWidth = max(0, w - controlStart - 17)
        wave.frame = NSRect(x: controlStart, y: 33, width: waveWidth, height: 29)
        volume.frame = wave.frame.insetBy(dx: 1, dy: 0)
        layoutHoverTime()
        let step = waveWidth / 4
        for (index, button) in [previous, playPause, next, speaker].enumerated() {
            let center = controlStart + (CGFloat(index) + 0.5) * step
            let dim: CGFloat = button === playPause ? 30 : 26
            button.frame = NSRect(x: center - dim / 2, y: 19 - dim / 2, width: dim, height: dim)
        }
        chat.frame = NSRect(x: w - 119 + quotaGap, y: 68, width: 25, height: 25)
        playlist.frame = NSRect(x: w - 92 + quotaGap, y: 68, width: 25, height: 25)
        for item in header.subviews {
            if item.identifier?.rawValue == "musicQuota" { item.frame = NSRect(x: w - 65, y: 68, width: 25, height: 25) }
            if item.identifier?.rawValue == "musicBell" { item.frame = NSRect(x: w - 38, y: 68, width: 25, height: 25) }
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

    @objc private func selectQueueRow() {
        guard table.isEnabled else { return }
        let index = table.clickedRow
        guard listOpen, let queueSnapshot, queueSnapshot.entries.indices.contains(index) else { return }
        selectTrack?(index, queueSnapshot)
    }

    @objc private func previousTrack() { perform?(.previous) }
    @objc private func togglePlayback() { perform?(.toggle) }
    @objc private func nextTrack() { perform?(.next) }
    func containsQueueButton(windowPoint: NSPoint) -> Bool {
        guard acceptsClicks, expanded, window != nil, !isHiddenOrHasHiddenAncestor,
              !header.isHidden, header.alphaValue > 0.6, playlist.isEnabled,
              bounds.contains(convert(windowPoint, from: nil)) else { return false }
        return playlist.bounds.insetBy(dx: -1, dy: -2).contains(playlist.convert(windowPoint, from: nil))
    }

    @objc private func showQueue() { toggleQueue?() }
    @objc private func openChatInput() { openChat?() }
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

private final class MusicTrackTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return row(at: convert(point, from: superview)) >= 0 ? self : hit
    }
}

private final class MusicTrackRow: NSView {
    private let cover = NSImageView()
    private let trackName: NSTextField
    private let divider = NSBox()
    private let wash = NSView()
    private var tracking: NSTrackingArea?

    init(title: String, artwork: NSImage?) {
        trackName = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        wantsLayer = true
        wash.wantsLayer = true
        wash.layer?.cornerCurve = .continuous
        wash.layer?.cornerRadius = 6
        wash.alphaValue = 0
        cover.image = artwork
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 4.5
        cover.layer?.masksToBounds = true
        cover.layer?.borderWidth = 0.5
        cover.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        trackName.font = .systemFont(ofSize: 12)
        trackName.lineBreakMode = .byTruncatingTail
        trackName.maximumNumberOfLines = 1
        trackName.toolTip = title
        divider.boxType = .separator
        for view in [wash, cover, trackName, divider] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ active: Bool) {
        wash.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            wash.alphaValue = active ? 1 : 0
        } else {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.12
                wash.animator().alphaValue = active ? 1 : 0
            }
        }
    }

    override func layout() {
        super.layout()
        wash.frame = bounds.insetBy(dx: 2, dy: 1.5)
        cover.frame = NSRect(x: 6, y: (bounds.height - 21) / 2, width: 21, height: 21)
        trackName.frame = NSRect(x: 37, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 48), height: 16)
        divider.frame = NSRect(x: 6, y: 0, width: max(0, bounds.width - 12), height: 1)
    }

}
