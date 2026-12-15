import AppKit

enum PetPlacement {
    static let compactMusicWidth: CGFloat = 42
    static let compactMusicHeight: CGFloat = 17
    static let compactMusicInset: CGFloat = 4
    static let normalRailHeight: CGFloat = 28
    static let restingRailSize = NSSize(width: 22, height: 6)

    static func normalRail(in area: NSRect, restingCenterX: CGFloat, baseline: CGFloat, expandedWidth: CGFloat?) -> NSRect {
        let size = expandedWidth.map { NSSize(width: min($0, area.width), height: normalRailHeight) } ?? restingRailSize
        let centerX = expandedWidth != nil ? area.midX : restingCenterX
        return NSRect(x: centerX - size.width / 2, y: baseline + (normalRailHeight - size.height) / 2,
                      width: size.width, height: size.height)
    }

    static func musicAnchorBounds(in visible: NSRect) -> NSRect {
        // Leave room underneath the visible sprite for the compact rail and
        // a five-point gap. Use this floor for both music rail states.
        let clearance = min(visible.height, compactMusicInset + compactMusicHeight + 5)
        return NSRect(x: visible.minX, y: visible.minY + clearance,
                      width: visible.width, height: visible.height - clearance)
    }

    static func railFrame(anchor: NSPoint, size: NSSize, visible: NSRect) -> NSRect {
        let width = min(visible.width, size.width)
        return NSRect(x: min(max(anchor.x - width / 2, visible.minX), visible.maxX - width),
                      y: max(visible.minY, anchor.y - size.height), width: width, height: size.height)
    }

    static func constrainAnchor(_ anchor: NSPoint, body: NSRect, visible: NSRect) -> NSPoint {
        NSPoint(x: min(max(anchor.x, visible.minX - body.minX), visible.maxX - body.maxX),
                y: min(max(anchor.y, visible.minY - body.minY), visible.maxY - body.maxY))
    }

    static func animationAnchor(_ requested: NSPoint, sourceInk: NSRect, scale: CGFloat, visible: NSRect) -> NSPoint {
        let ink = NSRect(x: sourceInk.minX * scale, y: sourceInk.minY * scale,
                         width: sourceInk.width * scale, height: sourceInk.height * scale)
        return constrainAnchor(requested, body: ink, visible: visible)
    }

    static func taskCards(center: CGFloat, headTop: CGFloat, height: CGFloat,
                          stacked: Bool, extraCount: Int, visible: NSRect) -> (front: NSRect, back: NSRect, extra: NSRect) {
        let bounds = visible.insetBy(dx: 8, dy: 8)
        let stackOffset = stacked ? NSPoint(x: 5, y: 6) : .zero
        let width = min(216, max(1, bounds.width - stackOffset.x))
        let x = min(max(center - width / 2, bounds.minX), bounds.maxX - width - stackOffset.x)
        let y = min(max(headTop + 1, bounds.minY), bounds.maxY - height - stackOffset.y)
        let front = NSRect(x: x, y: y, width: width, height: height)
        let back = front.offsetBy(dx: stackOffset.x, dy: stackOffset.y)
        let spaceAbove = bounds.maxY - front.maxY - 5
        let showAbove = spaceAbove >= 44
        let space = showAbove ? spaceAbove : front.minY - bounds.minY - 5
        let extraHeight = min(CGFloat(extraCount) * 44, max(0, space))
        let extra = NSRect(x: x, y: showAbove ? front.maxY + 5 : front.minY - 5 - extraHeight,
                           width: width, height: extraHeight)
        return (front, back, extra)
    }

    // NSMenu positions its top-left corner at the supplied point. Keep the
    // whole menu within the usable display whenever it fits; on short screens
    // AppKit can still scroll a menu taller than the visible area.
    static func menuAnchor(size: NSSize, pointer: NSPoint, visible: NSRect) -> NSPoint {
        let bounds = visible.insetBy(dx: 8, dy: 8)
        let x = size.width <= bounds.width
            ? min(max(pointer.x, bounds.minX), bounds.maxX - size.width) : bounds.minX
        let y = size.height <= bounds.height
            ? min(max(pointer.y, bounds.minY + size.height), bounds.maxY) : bounds.maxY
        return NSPoint(x: x, y: y)
    }
    static func fit(_ size: NSSize, in visible: NSRect, margin: CGFloat = 6) -> NSSize {
        NSSize(width: min(max(1, size.width), max(1, visible.width - margin * 2)),
               height: min(max(1, size.height), max(1, visible.height - margin * 2)))
    }
    static func headFrame(size: NSSize, pet: NSRect, visible: NSRect) -> NSRect {
        let margin: CGFloat = 8
        let fitted = fit(size, in: visible, margin: margin)
        let bounds = visible.insetBy(dx: margin, dy: margin)
        let x = min(max(pet.midX - fitted.width / 2, bounds.minX), bounds.maxX - fitted.width)
        let y = min(max(pet.maxY + 1, bounds.minY), bounds.maxY - fitted.height)
        // Only snap the origin. Repeated .integral on a moving frame grows its size.
        return NSRect(x: x.rounded(), y: y.rounded(), width: fitted.width, height: fitted.height)
    }

    static func frame(size: NSSize, pet: NSRect, visible: NSRect, above: Bool = false) -> NSRect {
        let gap: CGFloat = 8, fitted = fit(size, in: visible, margin: gap)
        let candidates: [NSPoint] = above ? [
            NSPoint(x: pet.midX - fitted.width / 2, y: pet.maxY + gap),
            NSPoint(x: pet.midX - fitted.width / 2, y: pet.minY - fitted.height - gap),
            NSPoint(x: pet.maxX + gap, y: pet.midY - fitted.height / 2),
            NSPoint(x: pet.minX - fitted.width - gap, y: pet.midY - fitted.height / 2)
        ] : [
            NSPoint(x: pet.maxX + gap, y: pet.midY - fitted.height / 2),
            NSPoint(x: pet.minX - fitted.width - gap, y: pet.midY - fitted.height / 2),
            NSPoint(x: pet.midX - fitted.width / 2, y: pet.maxY + gap),
            NSPoint(x: pet.midX - fitted.width / 2, y: pet.minY - fitted.height - gap)
        ]
        let inset = visible.insetBy(dx: gap, dy: gap)
        func clip(_ p: NSPoint) -> NSRect {
            NSRect(x: min(max(p.x, inset.minX), inset.maxX - fitted.width), y: min(max(p.y, inset.minY), inset.maxY - fitted.height), width: fitted.width, height: fitted.height).integral
        }
        let fits = candidates.map { NSRect(origin: $0, size: fitted) }
        if let found = fits.first(where: { inset.contains($0) }) { return found.integral }
        return candidates.map(clip).min { a, b in
            let ia = a.intersection(pet), ib = b.intersection(pet)
            return (ia.isNull ? 0 : ia.width * ia.height) < (ib.isNull ? 0 : ib.width * ib.height)
        } ?? clip(candidates[0])
    }
}

struct PetWanderPlan {
    let origin: NSPoint
    let target: NSPoint
    let duration: TimeInterval
    var delta: NSPoint { NSPoint(x: target.x - origin.x, y: target.y - origin.y) }
    static func make(origin: NSPoint, size: NSSize, visible: NSRect, angle: Double, distance: CGFloat) -> PetWanderPlan? {
        guard visible.width >= size.width, visible.height >= size.height, (0...48).contains(distance), angle.isFinite else { return nil }
        let maxX = visible.maxX - size.width, maxY = visible.maxY - size.height
        guard origin.x >= visible.minX, origin.y >= visible.minY, origin.x <= maxX, origin.y <= maxY else { return nil }
        let target = NSPoint(x: min(max(origin.x + cos(angle) * distance, visible.minX), maxX),
                             y: min(max(origin.y + sin(angle) * distance, visible.minY), maxY))
        let length = hypot(target.x - origin.x, target.y - origin.y)
        guard length > 5 else { return nil }
        return PetWanderPlan(origin: origin, target: target, duration: max(2.2, Double(length / 15)))
    }
}

enum DisplayLayoutMemory {
    private static let key = "positionByDisplayLayout"
    private static let limit = 12

    static func signature(for frames: [NSRect]) -> String {
        frames.map { frame in
            "\(Int(frame.origin.x.rounded())),\(Int(frame.origin.y.rounded())),\(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))"
        }.sorted().joined(separator: "|")
    }

    static func currentSignature() -> String {
        signature(for: NSScreen.screens.map(\.frame))
    }

    static func save(position: [Double], for signature: String, in defaults: UserDefaults = .standard) {
        guard position.count == 2, !signature.isEmpty else { return }
        var map = defaults.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        map[signature] = position
        if map.count > limit {
            for old in map.keys.sorted().prefix(map.count - limit) where old != signature {
                map.removeValue(forKey: old)
            }
        }
        defaults.set(map, forKey: key)
    }

    static func load(for signature: String, in defaults: UserDefaults = .standard) -> [Double]? {
        if !signature.isEmpty,
           let map = defaults.dictionary(forKey: key) as? [String: [Double]],
           let saved = map[signature], saved.count == 2 {
            return saved
        }
        if let legacy = defaults.array(forKey: "position") as? [Double], legacy.count == 2 {
            return legacy
        }
        return nil
    }
}
