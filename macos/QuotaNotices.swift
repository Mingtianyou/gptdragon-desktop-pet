import AppKit

struct QuotaNotice: Equatable {
    enum Kind: Equatable {
        case reset
        case low(threshold: Int, remaining: Int)
    }

    let period: String
    let kind: Kind
    let provider: String?

    init(period: String, kind: Kind, provider: String? = nil) {
        self.period = period
        self.kind = kind
        self.provider = provider
    }

    var isReset: Bool { kind == .reset }

    var accent: NSColor {
        switch kind {
        case .reset: return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark ? NSColor(srgbRed: 0.53, green: 0.82, blue: 1, alpha: 1)
                        : NSColor(srgbRed: 0.10, green: 0.41, blue: 0.66, alpha: 1)
        }
        case .low(let threshold, _): return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if threshold == 5 {
                return dark ? NSColor(srgbRed: 1, green: 0.65, blue: 0.65, alpha: 1)
                            : NSColor(srgbRed: 0.70, green: 0.22, blue: 0.25, alpha: 1)
            }
            return dark ? NSColor(srgbRed: 1, green: 0.76, blue: 0.36, alpha: 1)
                        : NSColor(srgbRed: 0.57, green: 0.32, blue: 0.04, alpha: 1)
        }
        }
    }
}

struct QuotaNoticeTracker {
    private struct Reading {
        let remaining: Int
        let reset: Date?
        let observedAt: Date
        let lowestWarning: Int?
    }

    private var readings: [String: Reading] = [:]

    mutating func observe(_ snapshot: QuotaSnapshot, at now: Date, notify: Bool = true) -> [QuotaNotice] {
        let fresh = notify && abs(now.timeIntervalSince(snapshot.observedAt)) <= 120
        var notices: [QuotaNotice] = []
        for window in snapshot.windows where window.unlimited != true && [300, 10080].contains(window.minutes) {
            if let notice = observeWindow(key: "m:\(window.minutes)", label: window.label, provider: nil,
                                          remaining: window.remaining, reset: window.reset,
                                          observedAt: snapshot.observedAt, fresh: fresh) {
                notices.append(notice)
            }
        }
        return notices
    }

    mutating func observe(_ quota: AssistantQuota, provider: String, at now: Date, notify: Bool = true) -> [QuotaNotice] {
        let fresh = notify && abs(now.timeIntervalSince(quota.observed)) <= 120
        var notices: [QuotaNotice] = []
        for window in quota.featured where !window.unlimited {
            let key = "\(window.group ?? "")|\(window.title)"
            if let notice = observeWindow(key: key, label: window.title, provider: provider,
                                          remaining: window.remaining, reset: window.reset,
                                          observedAt: quota.observed, fresh: fresh) {
                notices.append(notice)
            }
        }
        return notices
    }

    private mutating func observeWindow(key: String, label: String, provider: String?,
                                        remaining: Int, reset: Date?, observedAt: Date,
                                        fresh: Bool) -> QuotaNotice? {
        let threshold = [5, 20].first { remaining <= $0 }
        let previous = readings[key]
        if let previous, previous.observedAt >= observedAt { return nil }
        var lowestWarning = previous?.lowestWarning ?? (previous == nil ? threshold : nil)
        var notice: QuotaNotice?
        if let previous {
            let oldReset = previous.reset
            let crossedReset = oldReset.map { $0 <= observedAt } == true
            let jumpedBackFull = remaining == 100 && previous.remaining <= 85 &&
                (reset == nil || oldReset == nil || reset! > oldReset!.addingTimeInterval(300))
            let didReset = (crossedReset && (reset.map { $0 > observedAt } ?? (remaining > previous.remaining))) || jumpedBackFull
            if didReset {
                lowestWarning = threshold
                let withinWindow = oldReset.map { observedAt.timeIntervalSince($0) <= 600 } ?? true
                if fresh && (withinWindow || jumpedBackFull) {
                    notice = QuotaNotice(period: label, kind: .reset, provider: provider)
                }
            } else if !crossedReset, let threshold, threshold < (lowestWarning ?? 101),
                      previous.remaining > threshold {
                lowestWarning = threshold
                if fresh {
                    notice = QuotaNotice(period: label,
                                         kind: .low(threshold: threshold, remaining: remaining),
                                         provider: provider)
                }
            }
        }
        readings[key] = Reading(remaining: remaining, reset: reset, observedAt: observedAt, lowestWarning: lowestWarning)
        return notice
    }
}

struct QuotaResetSchedule {
    private var attempts: [Date: (count: Int, time: Date)] = [:]
    private static let retryDelays: [TimeInterval] = [8, 15, 30, 60, 120]

    mutating func dates(in snapshot: QuotaSnapshot?) -> [Date: Date] {
        let resets = Set(snapshot?.windows.compactMap { [300, 10080].contains($0.minutes) ? $0.reset : nil } ?? [])
        return schedule(for: resets)
    }

    mutating func dates(in quota: AssistantQuota?) -> [Date: Date] {
        let resets = Set(quota?.featured.compactMap { !$0.unlimited ? $0.reset : nil } ?? [])
        return schedule(for: resets)
    }

    private mutating func schedule(for resets: Set<Date>) -> [Date: Date] {
        attempts = attempts.filter { resets.contains($0.key) }
        return resets.reduce(into: [:]) { dates, reset in
            if let attempt = attempts[reset] {
                let delay = Self.retryDelays[min(attempt.count - 1, Self.retryDelays.count - 1)]
                dates[reset] = attempt.time.addingTimeInterval(delay)
            } else {
                dates[reset] = reset
            }
        }
    }

    mutating func markAttempts(for dates: [Date: Date], at now: Date) -> Bool {
        let due = dates.filter { $0.value <= now }
        for reset in due.keys { attempts[reset] = ((attempts[reset]?.count ?? 0) + 1, now) }
        return !due.isEmpty
    }
}

@available(macOS 26.0, *)
final class QuotaGlassRail: NSGlassEffectContainerView {
    let surfaces = NSView()
    private let bar: NSView

    init(bar: NSView) {
        self.bar = bar
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        surfaces.autoresizingMask = [.width, .height]
        contentView = surfaces
        surfaces.addSubview(bar)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !bar.isHidden else { return nil }
        return bar.hitTest(surfaces.convert(point, from: superview))
    }
}

enum QuotaNoticeExit {
    static func presentation(at elapsed: CGFloat, isReset: Bool, reduceMotion: Bool) -> (progress: CGFloat, opacity: CGFloat) {
        let t = GlassMotion.unit(elapsed)
        if reduceMotion { return (1, 1 - GlassMotion.ease(t)) }
        let progress = 1 - GlassMotion.ease(t) * (isReset ? 0.52 : 1)
        let fadeStart: CGFloat = isReset ? 0.13 : 0.68
        return (progress, 1 - GlassMotion.ease((t - fadeStart) / (1 - fadeStart)))
    }
}

final class QuotaNoticeOverlay {
    private let text = NSTextField(labelWithString: "")
    private let period = NSTextField(labelWithString: "")
    private let periodBadge = QuotaPeriodBadge()
    private let icon = NSImageView()
    private let content = NSView()
    let glass: NSView
    let passiveHost = QuotaNoticeHost()
    let railRing = NSImageView()
    private(set) var width: CGFloat = 150
    static let height: CGFloat = 30
    static let resetHeight: CGFloat = 34

    init(clear: Bool) {
        glass = makeGlass(content: content, radius: Self.height / 2, clear: clear,
                          textSurface: true, tintStrength: 0, interactiveEffect: false)
        glass.isHidden = true
        glass.setAccessibilityElement(false)
        passiveHost.autoresizingMask = [.width, .height]
        text.font = .systemFont(ofSize: 12, weight: .semibold)
        text.lineBreakMode = .byClipping
        period.font = .systemFont(ofSize: 11, weight: .medium)
        period.alignment = .center
        period.lineBreakMode = .byClipping
        periodBadge.addSubview(period)
        icon.wantsLayer = true
        for view in [icon, text, periodBadge] { content.addSubview(view) }
        railRing.isHidden = true
        railRing.image = NSImage(systemSymbolName: "circle.dashed", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
    }

    func set(_ notice: QuotaNotice) {
        icon.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        icon.isHidden = !notice.isReset
        periodBadge.isHidden = !notice.isReset
        icon.contentTintColor = notice.accent
        railRing.contentTintColor = notice.accent
        let label = NSMutableAttributedString(string: "")
        let neutral: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor
        ]
        let highlighted = [
            NSAttributedString.Key.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: notice.accent
        ] as [NSAttributedString.Key: Any]
        let prefix = notice.provider.map { $0 + " " } ?? ""
        switch notice.kind {
        case .reset:
            label.append(NSAttributedString(string: "\(prefix)额度已重置", attributes: neutral))
            text.attributedStringValue = label
            let titleWidth = ceil(label.size().width) + 4
            period.stringValue = notice.period
            let periodWidth = ceil(NSAttributedString(string: notice.period, attributes: [
                .font: period.font ?? NSFont.systemFont(ofSize: 11, weight: .medium)
            ]).size().width)
            let badgeWidth = max(49, periodWidth + 20)
            let badgeX = 34 + titleWidth + 6
            width = badgeX + badgeWidth + 8
            icon.frame = NSRect(x: 11, y: 8, width: 18, height: 18)
            text.frame = NSRect(x: 34, y: 9, width: titleWidth, height: 16)
            periodBadge.frame = NSRect(x: badgeX, y: 6, width: badgeWidth, height: 22)
            period.frame = NSRect(x: 3, y: 3, width: badgeWidth - 6, height: 16)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = icon.layer {
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.position = CGPoint(x: icon.frame.midX, y: icon.frame.midY)
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0.0
                spin.toValue = -Double.pi * 2
                spin.duration = 0.65
                spin.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.removeAnimation(forKey: "quotaResetSpin")
                layer.add(spin, forKey: "quotaResetSpin")
            }
        case .low(_, let remaining):
            label.append(NSAttributedString(string: "\(prefix)\(notice.period)额度剩余 ", attributes: neutral))
            label.append(NSAttributedString(string: "\(remaining)%", attributes: highlighted))
            text.attributedStringValue = label
            width = 24 + ceil(label.size().width) + 4
            text.frame = NSRect(x: 12, y: 7, width: width - 24, height: 16)
        }
    }

    static func lowFrame(beside rail: NSRect, width: CGFloat, visible: NSRect,
                         preferRight: Bool = true) -> (frame: NSRect, right: Bool) {
        let room = visible.insetBy(dx: 6, dy: 4)
        let leftSpace = rail.minX - room.minX
        let rightSpace = room.maxX - rail.maxX
        let right = preferRight ? (rightSpace >= width + 10 || rightSpace >= leftSpace)
                                : (leftSpace < width + 10 && rightSpace > leftSpace)
        let proposed = right ? rail.maxX + 10 : rail.minX - width - 10
        let x = min(max(room.minX, proposed), room.maxX - width)
        let y = min(max(room.minY, rail.midY - height / 2), room.maxY - height)
        return (NSRect(x: x, y: y, width: width, height: height), right)
    }

    func render(_ notice: QuotaNotice, destination: NSRect, rail: NSRect, right: Bool,
                progress: CGFloat, opacity: CGFloat) {
        func eased(_ value: CGFloat) -> CGFloat {
            let t = min(1, max(0, value))
            return t * t * (3 - 2 * t)
        }
        let frame: NSRect
        let textOpacity: CGFloat
        if notice.isReset {
            let width = 34 + (destination.width - 34) * eased(min(1, progress / 0.7))
            frame = NSRect(x: destination.midX - width / 2, y: destination.minY - 5 * (1 - eased(progress)),
                           width: width, height: destination.height)
            // Reveal both labels only after the glass has room for the full period name.
            textOpacity = eased((progress - 0.65) / 0.35)
            periodBadge.alphaValue = textOpacity
            icon.alphaValue = eased((progress - 0.43) / 0.33)
        } else {
            let edge = right ? rail.maxX : rail.minX
            let direction: CGFloat = right ? 1 : -1
            let departure = eased(progress / 0.62)
            let spread = eased((progress - 0.50) / 0.50)
            let area = 16 + 14 * departure
            let startNear = edge + direction * (-17 + 27 * departure)
            let endNear = right ? destination.minX : destination.maxX
            let near = startNear + (endNear - startNear) * spread
            let width = area + (destination.width - area) * spread
            let center = rail.midY + (destination.midY - rail.midY) * departure
            frame = NSRect(x: right ? near : near - width, y: center - area / 2, width: width, height: area)
            textOpacity = eased((progress - 0.50) / 0.50)
        }
        glass.frame = frame
        setGlassRadius(glass, radius: frame.height / 2)
        glass.alphaValue = opacity
        text.alphaValue = textOpacity
    }
}

private final class QuotaPeriodBadge: NSView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        outline.fill()
        NSColor.labelColor.withAlphaComponent(0.13).setStroke()
        outline.stroke()
    }
}

final class QuotaNoticeHost: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
