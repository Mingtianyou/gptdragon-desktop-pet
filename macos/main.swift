import AppKit
import UniformTypeIdentifiers
import ApplicationServices
import UserNotifications

let counts = [6,8,8,4,5,8,6,6,6]
let times:[[Double]] = [[1.68,0.66,0.66,0.84,0.84,1.92],[0.12,0.12,0.12,0.12,0.12,0.12,0.12,0.22],[0.12,0.12,0.12,0.12,0.12,0.12,0.12,0.22],[0.14,0.14,0.14,0.28],[0.14,0.14,0.14,0.14,0.28],[0.14,0.14,0.14,0.14,0.14,0.14,0.14,0.24],[0.15,0.15,0.15,0.15,0.15,0.26],[0.12,0.12,0.12,0.12,0.12,0.22],[0.15,0.15,0.15,0.15,0.15,0.28]]
let labels = ["待机","向右移动","向左移动","挥手","招手","受阻","等待","工作","完成"]
let idleActions = [
    (label: "看尾巴", asset: "tail", frames: 145),
    (label: "理头发", asset: "hair", frames: 169),
    (label: "开心", asset: "happy", frames: 241),
    (label: "小喷嚏", asset: "sneeze", frames: 120),
    (label: "踮脚接星星", asset: "starcatch", frames: 240),
    (label: "小龙练平衡", asset: "balance", frames: 240),
    (label: "探身搜寻", asset: "peek", frames: 168),
    (label: "小龙振翅低飞", asset: "winghop", frames: 240),
]
let idleLabels = idleActions.map(\.label)

enum PetCharacter: Equatable {
    case dragon, jiyingying, bundledPack(CharacterPack), imported(CharacterPack)

    var pack: CharacterPack? {
        switch self {
        case .bundledPack(let pack), .imported(let pack): return pack
        default: return nil
        }
    }

    var isBundled: Bool { if case .imported = self { return false }; return true }

    var rawValue: String {
        switch self {
        case .dragon: return "dragon"
        case .jiyingying: return "jiyingying"
        case .bundledPack(let pack), .imported(let pack): return pack.id
        }
    }

    var title: String {
        switch self {
        case .dragon: return "龙娘"
        case .jiyingying: return AppEdition.isPublic ? "莹莹" : "季莹莹"
        case .bundledPack(let pack), .imported(let pack): return pack.title
        }
    }
    var sizeRange: ClosedRange<Double> { self == .dragon ? 120...240 : 120...350 }

    func savedSize(in defaults: UserDefaults) -> CGFloat {
        let saved = defaults.double(forKey: sizeKey)
        if sizeRange.contains(saved) { return CGFloat(saved) }
        let shared = defaults.double(forKey: "size")
        return CGFloat(PetCharacter.dragon.sizeRange.contains(shared) ? shared : 160)
    }

    func saveSize(_ size: CGFloat, in defaults: UserDefaults) {
        defaults.set(Double(size), forKey: sizeKey)
    }

    private var sizeKey: String { "size.\(rawValue)" }
}

enum AnimationPreviewCategory: Int, CaseIterable {
    case idle, work, movement, interaction

    var title: String {
        switch self {
        case .idle: return "待机"
        case .work: return "工作"
        case .movement: return "移动"
        case .interaction: return "互动"
        }
    }

    func items(for character: PetCharacter) -> [(title: String, tag: Int)] {
        if let pack = character.pack {
            let motions: [PackMotion]
            switch self {
            case .idle: motions = [.idle]
            case .work: motions = [.work, .blocked, .wait, .complete]
            case .movement: motions = [.left, .right]
            case .interaction: motions = [.greet, .lift, .sing]
            }
            return motions.compactMap { motion in
                guard pack.clip(motion) != nil, let tag = PackMotion.allCases.firstIndex(of: motion) else { return nil }
                return (motion.title, tag)
            }
        }
        if character == .jiyingying {
            let motions: [JiyingMotion]
            switch self {
            case .idle: motions = [.idle] + JiyingMotion.allCases.filter(\.isIdleAction)
            case .work: motions = [.work, .blocked, .wait, .complete]
            case .movement: motions = JiyingMotion.allCases.filter { $0.travel != nil }
            case .interaction: motions = JiyingMotion.allCases.filter { $0.isGreeting || $0 == .lift || $0.isSinging }
            }
            return motions.map { ($0.title, $0.rawValue) }
        }
        switch self {
        case .idle: return [(labels[0], 0)] + idleLabels.enumerated().map { ($0.element, labels.count + $0.offset) }
        case .work: return [7, 5, 6, 8].map { (labels[$0], $0) }
        case .movement: return [1, 2].map { (labels[$0], $0) }
        case .interaction: return [(labels[4], 4)]
        }
    }
}

// Head displacement measured from the original six 192×208 typing frames.
// Interpolate the original timing rather than distorting individual body parts.
func originalTypingOffset(elapsed: TimeInterval) -> CGPoint {
    let offsets: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: -1),
                              CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0),
                              CGPoint(x: 0, y: -1), CGPoint(x: 0, y: -1)]
    let durations = times[7]
    let cycle = durations.reduce(0, +)
    var phase = max(0, elapsed).truncatingRemainder(dividingBy: cycle)
    for index in offsets.indices {
        if phase < durations[index] {
            let t = phase / durations[index]
            let eased = t * t * (3 - 2 * t)
            let a = offsets[index], b = offsets[(index + 1) % offsets.count]
            return CGPoint(x: a.x + (b.x - a.x) * eased,
                           y: a.y + (b.y - a.y) * eased)
        }
        phase -= durations[index]
    }
    return .zero
}

func pixelAlignedTypingOffset(elapsed: TimeInterval, size: CGSize, backingScale: CGFloat) -> CGPoint {
    let offset = originalTypingOffset(elapsed: elapsed)
    let scale = max(1, backingScale)
    return CGPoint(x: (offset.x * size.width / 192 * scale).rounded() / scale,
                   y: (-offset.y * size.height / 208 * scale).rounded() / scale)
}

struct SpritePlacement {
    var scale: CGFloat = 1
    // Offset measured downwards from the top of the 384×416 source canvas.
    var top: CGFloat = 0
}

func alignedPlacement(row: Int, variant: Int?, frame: Int) -> SpritePlacement {
    func smooth(_ value: CGFloat) -> CGFloat {
        let t = max(0, min(1, value))
        return t * t * (3 - 2 * t)
    }
    if variant == 0 { return SpritePlacement(scale: 1.03, top: 387 * (1 - 1.03)) }
    if variant == 2 {
        // Preserve a constant character scale while leaving room for the jump.
        let f = CGFloat(frame)
        return SpritePlacement(scale: 1.03,
            top: -22 + 18 * smooth((f - 48) / 24) - 18 * smooth((f - 132) / 18))
    }
    guard variant == nil else { return SpritePlacement() }
    if row == 7 || row == 5 || row == 6 { return SpritePlacement(top: 10) }
    if row == 8 { return SpritePlacement(top: 10 * (1 - smooth((CGFloat(frame) - 132) / 60))) }
    if row == 1 { return SpritePlacement(top: 10) }
    if row == 2 { return SpritePlacement(top: 7) }
    return SpritePlacement()
}

final class PetView:NSView {
    private let sprites = SpriteRows()
    private let spriteLayer = CALayer()
    private let shelfReactionBadge = NSImageView()
    private var shelfReactionTimer: Timer?
    private var shelfActionTick: Timer?
    private var shelfAction: ShelfReceivePlayback?
    var isPlayingShelfAction: Bool { shelfAction != nil }
    private(set) var character = PetCharacter.dragon
    private(set) var packMotion: PackMotion = .idle
    private var packStarted: TimeInterval = 0
    private var characterActionStarted: TimeInterval = 0
    private(set) var characterMotion: JiyingMotion = .idle
    private var characterStartFrame = 0
    private var characterFrameSequence: [Int]?
    private var characterRepeating = true
    private var characterFacingLeft = false
    private var characterRate = 24.0
    private(set) var characterInOutro = false
    var characterGreetedOnHover = false
    private var previousCharacterIdle: JiyingMotion?
    var row = 0, frameIndex = 0, look:Int? = nil
    var tracking:NSTrackingArea?
    var hovered = false, dragging = false
    var initialPoint = NSPoint.zero, initialAnchor = NSPoint.zero, lastDragX:CGFloat = 0
    var timer:Timer?
    private var frameDeadline: TimeInterval = 0
    private var actionStarted: TimeInterval = 0
    private var runStarted: TimeInterval = 0
    private var greetingStarted: TimeInterval = 0
    private var celebrationStarted: TimeInterval = 0
    private var workStateStarted: TimeInterval = 0
    private var workInitialFrame = 102
    private var greetingCooldownUntil: TimeInterval = 0
    private var greetingCooldownTimer: Timer?
    var isGreetingCoolingDown: Bool { ProcessInfo.processInfo.systemUptime < greetingCooldownUntil }
    private var actionFrameCount = 145
    private var singingEndStarted: TimeInterval?
    private var singingEndFrame = 0
    var isEndingSong: Bool { idleVariant == idleLabels.count && singingEndStarted != nil }
    var isReturningCarry: Bool { false }
    var idleVariant: Int?
    var nextIdle = Date().addingTimeInterval(Double.random(in: 20...45))
    var reduceMotion = false {
        didSet {
            if reduceMotion { idleVariant = nil; sprites.releaseIdle() }
            frameIndex = character == .jiyingying ? (characterMotion == .work ? JiyingMotion.work.frameCount - 1 : 0)
                : (row == 7 ? 102 : ((row == 5 || row == 6) ? approvalAnimationFrame(row: row, tick: 0) : 0))
            if character.pack != nil { frameIndex = 0 }
            updateHeadInset()
            needsDisplay = true
            schedule()
        }
    }
    var onClick:(()->Void)?
    var onRelease:(()->Void)?
    var onHeadHeightChange:(()->Void)?
    var onCanvasHeightChange:((JiyingMotion)->Void)?
    var onShowContextMenu:(()->Void)?
    private(set) var headInsetPixels: CGFloat = 0
    override var isFlipped:Bool { true }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.isGeometryFlipped = false
        spriteLayer.contentsGravity = .resize
        spriteLayer.magnificationFilter = .linear
        spriteLayer.minificationFilter = .linear
        layer?.addSublayer(spriteLayer)
        shelfReactionBadge.isHidden = true
        shelfReactionBadge.setAccessibilityElement(false)
        addSubview(shelfReactionBadge)
        setAccessibilityElement(true)
        setAccessibilityLabel(character.title)
        setAccessibilityRole(.image)
        schedule()
    }
    override var wantsUpdateLayer: Bool { true }
    func respondToShelf(approaching: Bool, delivered: Bool = false, transferring: Bool = false, animate: Bool = true) {
        shelfReactionTimer?.invalidate()
        shelfReactionBadge.isHidden = !approaching && !delivered
        if approaching || delivered {
            let symbol = delivered ? "checkmark.circle.fill" : "doc.badge.plus"
            shelfReactionBadge.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            shelfReactionBadge.contentTintColor = delivered ? .systemTeal : .labelColor
            shelfReactionBadge.frame = NSRect(x: bounds.midX + bounds.width * 0.22, y: bounds.midY - 4, width: 18, height: 18)
        }
        if delivered {
            let timer = Timer(timeInterval: 0.8, repeats: false) { [weak self] _ in self?.shelfReactionBadge.isHidden = true }
            shelfReactionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        guard !reduceMotion, !dragging, animate else { return }
        if shelfAction == nil, approaching || delivered {
            guard character.pack == nil else { return }
            let action = ShelfReceivePlayback(jiyingying: character == .jiyingying)
            guard Bundle.main.url(forResource: "000", withExtension: "png", subdirectory: "Actions/" + action.asset) != nil
            else { return }
            shelfAction = action
            sprites.prefetchAction(action.asset, frame: 0)
            sprites.prefetchAction(action.asset, frame: action.success)
            let tick = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] tick in
                guard let self, var action = self.shelfAction else { tick.invalidate(); return }
                guard action.advance() else {
                    self.stopShelfAction()
                    self.row = 0
                    self.look = nil
                    self.idleVariant = nil
                    self.greetingCooldownUntil = ProcessInfo.processInfo.systemUptime + 1.2
                    self.restartCharacterIdle()
                    self.onRelease?()
                    return
                }
                self.shelfAction = action
                let next = min(action.frame + 3, action.last)
                if action.frame / 4 != next / 4 { self.sprites.prefetchAction(action.asset, frame: next) }
                self.needsDisplay = true
            }
            shelfActionTick = tick
            RunLoop.main.add(tick, forMode: .common)
            needsDisplay = true
        }
        if delivered { shelfAction?.intent = .confirm }
        else if approaching || transferring { shelfAction?.intent = .waiting }
        else if shelfAction?.intent != .confirm { shelfAction?.intent = .cancel }
    }

    func stopShelfAction() {
        guard shelfAction != nil else { return }
        shelfAction = nil
        shelfActionTick?.invalidate()
        shelfActionTick = nil
        needsDisplay = true
    }
    required init?(coder:NSCoder) { fatalError() }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let onShowContextMenu else { return false }
        DispatchQueue.main.async { onShowContextMenu() }
        return true
    }
    func setCharacter(_ next: PetCharacter) {
        guard next != character else { return }
        stopShelfAction()
        character = next
        row = 0
        idleVariant = nil
        singingEndStarted = nil
        look = nil
        hovered = false
        characterGreetedOnHover = false
        setAccessibilityLabel(next.title)
        if next.pack != nil { playPack(.idle, force: true) }
        else { restartCharacterIdle(notifyHead: false) }
    }

    func playPack(_ motion: PackMotion, force: Bool = false) {
        guard let pack = character.pack else { return }
        let next: PackMotion = pack.clip(motion) != nil ? motion : .idle
        guard force || next != packMotion else { return }
        packMotion = next
        packStarted = ProcessInfo.processInfo.systemUptime
        frameIndex = 0
        pack.prefetch(next, 0)
        needsDisplay = true
        updateHeadInset()
        schedule()
    }

    func restartCharacterIdle(notifyHead: Bool = true) {
        if character.pack != nil { playPack(.idle, force: true) }
        else { playCharacter(.idle, force: true, notifyHead: notifyHead) }
    }

    func playCharacter(_ motion: JiyingMotion, from start: Int = 0, left: Bool = false,
                       repeatLoop: Bool = true, force: Bool = false, notifyHead: Bool = true,
                       sequence: [Int]? = nil) {
        guard force || motion != characterMotion || repeatLoop != characterRepeating else { return }
        let previous = characterMotion
        let canvasChanged = motion.extraCanvasHeight != previous.extraCanvasHeight ||
            motion.visibleInk != previous.visibleInk
        characterMotion = motion
        characterStartFrame = start
        characterFrameSequence = sequence
        characterRepeating = repeatLoop
        characterFacingLeft = left
        characterRate = 24
        characterInOutro = false
        characterActionStarted = ProcessInfo.processInfo.systemUptime
        if reduceMotion {
            frameIndex = motion == .work ? motion.frameCount - 1 : 0
        } else {
            frameIndex = sequence?.first ?? start
        }
        let asset = character == .dragon ? "idle" : motion.asset
        sprites.prefetchAction(asset, frame: frameIndex)
        needsDisplay = true
        updateHeadInset(notify: notifyHead)
        if notifyHead && canvasChanged { onCanvasHeightChange?(previous) }
        schedule()
    }

    func nextCharacterIdle() -> JiyingMotion? {
        guard characterMotion == .idle, Date() >= nextIdle, !reduceMotion else { return nil }
        return JiyingMotion.randomIdleAction(excluding: previousCharacterIdle)
    }

    func startCharacterIdle(_ motion: JiyingMotion) {
        previousCharacterIdle = motion
        nextIdle = Date().addingTimeInterval(Double(motion.frameCount) / 24 + Double.random(in: 25...55))
        playCharacter(motion, repeatLoop: false)
    }

    func endCharacterMotion(from frame: Int, fps: Double = 24) {
        guard !characterInOutro else { return }
        if reduceMotion { restartCharacterIdle(); return }
        playCharacter(characterMotion, from: frame, left: characterFacingLeft, repeatLoop: false, force: true)
        characterRate = fps
        characterInOutro = true
    }

    private func updateHeadInset(notify: Bool = true) {
        let inset: CGFloat
        if case .bundledPack = character {
            inset = 105
        } else if character != .jiyingying {
            inset = 0
        } else if characterMotion == .complete {
            let rise = min(1, max(0, CGFloat(frameIndex - 117) / 16))
            inset = 96 - 60 * rise
        } else if characterMotion == .work {
            let sit = min(1, max(0, CGFloat(frameIndex - 31) / 9))
            inset = 36 + 60 * sit
        } else if characterMotion == .blocked || characterMotion == .wait {
            inset = 96
        } else if characterMotion == .lift {
            inset = CGFloat(JiyingMotion.liftHeadInset(at: frameIndex))
        } else {
            inset = 36
        }
        guard inset != headInsetPixels else { return }
        headInsetPixels = inset
        if notify { onHeadHeightChange?() }
    }

    func setRow(_ value:Int) {
        guard character == .dragon else { return }
        guard value != 4 || !isGreetingCoolingDown else { return }
        if row != value || (value != 0 && idleVariant != nil) {
            let previousRow = row
            idleVariant = nil; sprites.releaseIdle(); row = value; frameIndex = 0; look = nil
            if value == 1 || value == 2 {
                runStarted = ProcessInfo.processInfo.systemUptime
                frameIndex = value == 1 ? 52 : 87
                sprites.prefetchAction("run", frame: frameIndex)
            }
            if value == 5 || value == 6 || value == 7 {
                workStateStarted = ProcessInfo.processInfo.systemUptime
                workInitialFrame = [5, 6, 7, 8].contains(previousRow) ? 102 : 0
                frameIndex = value == 7 ? (reduceMotion ? 102 : workInitialFrame) : approvalAnimationFrame(row: value, tick: 0)
                sprites.prefetchAction(value == 7 ? "work" : "blocked", frame: frameIndex)
            }
            if value == 4 {
                greetingStarted = ProcessInfo.processInfo.systemUptime
                sprites.prefetchAction("greet", frame: 0)
            }
            if value == 8 {
                celebrationStarted = ProcessInfo.processInfo.systemUptime
                sprites.prefetchAction("celebrate", frame: 0)
            }
            needsDisplay = true; schedule()
        }
    }
    private func beginAction(_ variant: Int) {
        guard character == .dragon, !reduceMotion else { return }
        singingEndStarted = nil
        row = 0; idleVariant = variant; frameIndex = 0; look = nil
        actionStarted = ProcessInfo.processInfo.systemUptime
        sprites.prefetchAction(actionName(variant), frame: 0)
        needsDisplay = true; schedule()
    }
    private func actionName(_ variant: Int) -> String {
        if variant == idleLabels.count + 1 { return "lift" }
        if variant == idleLabels.count { return "sing" }
        return idleActions[variant].asset
    }
    func maybeIdle() {
        guard !reduceMotion, idleVariant == nil, row == 0, !hovered, !dragging, Date() >= nextIdle else { return }
        playIdleVariant(Int.random(in: 0..<idleLabels.count))
    }
    func playIdleVariant(_ value: Int) {
        guard idleLabels.indices.contains(value) else { return }
        beginAction(value)
    }
    func playCarry() {
        if character.pack != nil { playPack(.lift, force: true) }
        else if character == .jiyingying { playCharacter(.lift, force: true) }
        else { beginAction(idleLabels.count + 1) }
    }
    func stopCarry() {
        // Drag release starts a fresh two-second greeting cooldown, including
        // when the system's Reduce Motion setting suppresses the lift sprite.
        greetingCooldownUntil = ProcessInfo.processInfo.systemUptime + 2
        greetingCooldownTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
            guard let self, !self.isGreetingCoolingDown, !self.dragging, self.hovered else { return }
            self.onRelease?()
        }
        RunLoop.main.add(timer, forMode: .common)
        greetingCooldownTimer = timer
        if character.pack != nil { playPack(.idle) }
        else if character == .jiyingying && characterMotion == .lift {
            if reduceMotion || frameIndex == 0 {
                restartCharacterIdle()
            } else {
                let settle = JiyingMotion.liftRelease(from: frameIndex)
                playCharacter(.lift, repeatLoop: false, force: true, sequence: settle)
                characterInOutro = true
            }
        } else if idleVariant == idleLabels.count + 1 { finishAction() }
        else if row == 4 { setRow(0) }
    }
    func playSinging() {
        if idleVariant == idleLabels.count {
            if singingEndStarted != nil {
                // Resume the singing loop if music starts again during the outro.
                let resumeFrame = min(frameIndex, 147)
                actionStarted = ProcessInfo.processInfo.systemUptime - Double(resumeFrame) / 24
                singingEndStarted = nil
            }
            return
        }
        beginAction(idleLabels.count)
    }
    func stopSinging() {
        guard idleVariant == idleLabels.count, singingEndStarted == nil else { return }
        singingEndFrame = frameIndex
        singingEndStarted = ProcessInfo.processInfo.systemUptime
    }
    private func finishAction() {
        singingEndStarted = nil
        idleVariant = nil; sprites.releaseIdle(); frameIndex = 0
        nextIdle = Date().addingTimeInterval(Double.random(in: 20...45))
        needsDisplay = true; schedule()
    }
    func schedule(reset: Bool = true) {
        timer?.invalidate()
        guard !reduceMotion else { return }
        let clip = character.pack?.clip(packMotion)
        if let clip, clip.frames == 1 && packMotion.loops { return }
        let interval = stepInterval()
        let now = ProcessInfo.processInfo.systemUptime
        if reset || frameDeadline <= 0 { frameDeadline = now + interval }
        let tick = Timer(timeInterval: max(0.008, frameDeadline - now), repeats: false) { [weak self] _ in
            guard let s = self else { return }
            let previousFrame = s.frameIndex
            if let pack = s.character.pack, let clip {
                let ordinal = Int(max(0, ProcessInfo.processInfo.systemUptime - s.packStarted) * Double(clip.fps))
                if !s.packMotion.loops && ordinal >= clip.frames {
                    s.playPack(s.packMotion == .blocked ? .wait : .idle)
                    s.onRelease?()
                    return
                }
                s.frameIndex = ordinal % clip.frames
                let ahead = s.packMotion.loops ? (ordinal + 2) % clip.frames : min(ordinal + 2, clip.frames - 1)
                pack.prefetch(s.packMotion, ahead)
            } else if s.character == .jiyingying {
                let elapsed = max(0, ProcessInfo.processInfo.systemUptime - s.characterActionStarted)
                let motion = s.characterMotion
                let repeats = s.characterRepeating && motion.loop != nil
                let ordinal = s.characterStartFrame + Int(elapsed * s.characterRate)
                let sequence = s.characterFrameSequence
                let count = sequence?.count ?? motion.frameCount
                if !repeats && ordinal >= count {
                    s.restartCharacterIdle()
                    s.onRelease?()
                    return
                }
                s.frameIndex = sequence?[ordinal] ?? motion.frame(at: ordinal, repeating: repeats)
                s.updateHeadInset()
                let ahead = sequence?[min(ordinal + 4, count - 1)] ?? motion.frame(at: ordinal + 4, repeating: repeats)
                s.sprites.prefetchAction(motion.asset, frame: ahead)
            } else if let variant = s.idleVariant {
                let elapsed = max(0, ProcessInfo.processInfo.systemUptime - s.actionStarted)
                let ordinal = Int(elapsed * 24)
                let frameCount = variant < idleActions.count ? idleActions[variant].frames
                    : (variant == idleActions.count ? 241 : s.actionFrameCount)
                if variant == idleLabels.count, let ending = s.singingEndStarted {
                    let endingFrame = s.singingEndFrame + Int(max(0, ProcessInfo.processInfo.systemUptime - ending) * 24)
                    if endingFrame >= frameCount { s.finishAction(); s.onRelease?(); return }
                    s.frameIndex = endingFrame
                    s.sprites.prefetchAction("sing", frame: min(frameCount - 1, endingFrame + 4))
                } else {
                if variant < idleLabels.count && ordinal >= frameCount {
                    s.finishAction(); s.onRelease?(); return
                }
                // The intro is played once; only the stable portion repeats.
                let loopStart = 81
                let loopEnd = variant == idleLabels.count + 1 ? 140 : 147
                if variant < idleLabels.count { s.frameIndex = min(ordinal, frameCount - 1) }
                else if ordinal > loopEnd { s.frameIndex = loopStart + (ordinal - loopStart) % (loopEnd - loopStart + 1) }
                else { s.frameIndex = min(ordinal, frameCount - 1) }
                s.sprites.prefetchAction(s.actionName(variant), frame: min(frameCount - 1, s.frameIndex + 4))
                if variant >= idleLabels.count && s.frameIndex >= loopEnd - 8 {
                    s.sprites.prefetchAction(s.actionName(variant), frame: loopStart)
                }
                }
            } else if s.row == 1 || s.row == 2 {
                // Both running directions use forward-only portions of the source.
                let start = s.row == 1 ? 52 : 87, end = s.row == 1 ? 64 : 103
                let length = end - start + 1
                let tick = Int(max(0, ProcessInfo.processInfo.systemUptime - s.runStarted) * 24)
                s.frameIndex = start + tick % length
                s.sprites.prefetchAction("run", frame: start + (tick + 4) % length)
            } else if s.row == 7 {
                let tick = Int(max(0, ProcessInfo.processInfo.systemUptime - s.workStateStarted) * 24)
                let ordinal = s.workInitialFrame + tick
                s.frameIndex = ordinal <= 138 ? ordinal : 102 + (ordinal - 102) % 37
                let ahead = ordinal + 4
                s.sprites.prefetchAction("work", frame: ahead <= 138 ? ahead : 102 + (ahead - 102) % 37)
            } else if s.row == 5 || s.row == 6 {
                let tick = Int(max(0, ProcessInfo.processInfo.systemUptime - s.workStateStarted) * 24)
                s.frameIndex = approvalAnimationFrame(row: s.row, tick: tick)
                s.sprites.prefetchAction("blocked", frame: approvalAnimationFrame(row: s.row, tick: tick + 4))
                if s.row == 5 && tick >= 97 {
                    s.needsDisplay = true
                    s.frameDeadline = 0
                    s.onRelease?()
                    return
                }
            } else if s.row == 4 {
                s.frameIndex = min(240, Int(max(0, ProcessInfo.processInfo.systemUptime - s.greetingStarted) * 24))
                s.sprites.prefetchAction("greet", frame: min(240, s.frameIndex + 4))
            } else if s.row == 8 {
                s.frameIndex = min(240, Int(max(0, ProcessInfo.processInfo.systemUptime - s.celebrationStarted) * 24))
                s.sprites.prefetchAction("celebrate", frame: min(240, s.frameIndex + 4))
            } else if s.row == 0 {
                s.frameIndex = Int(ProcessInfo.processInfo.systemUptime * 24) % 241
                if s.look == nil { s.sprites.prefetchAction("idle", frame: (s.frameIndex + 4) % 241) }
            } else { s.frameIndex = (s.frameIndex+1) % counts[s.row] }
            // Cursor tracking repaints when its direction changes. A repeated
            // animation frame only needs another paint during the typing offset.
            let typingOffsetMoves = s.character == .dragon && s.row == 7 && s.frameIndex >= 48
            if s.look == nil && (s.frameIndex != previousFrame || typingOffsetMoves) { s.needsDisplay = true }
            if (s.row == 4 || s.row == 8) && s.frameIndex == 240 { s.frameDeadline = 0; return }
            let next = s.stepInterval()
            s.frameDeadline += next
            if s.frameDeadline < ProcessInfo.processInfo.systemUptime - 0.5 { s.frameDeadline = ProcessInfo.processInfo.systemUptime + next }
            s.schedule(reset: false)
        }
        RunLoop.main.add(tick, forMode: .common); timer = tick
    }
    private func stepInterval() -> TimeInterval {
        if let clip = character.pack?.clip(packMotion) { return 1.0 / Double(clip.fps) }
        if idleVariant != nil || [0,1,2,4,5,6,7,8].contains(row) { return 1.0 / 24.0 }
        return times[row][frameIndex % counts[row]]
    }
    // Align both edges in the actual backing coordinate space. A fractional
    // window size otherwise resamples an already-resampled transparent sprite.
    func pixelAlignedSpriteRect(_ rect: CGRect) -> CGRect {
        guard window != nil else { return rect }
        let viewRect = NSRect(x: rect.minX, y: bounds.height - rect.maxY,
                              width: rect.width, height: rect.height)
        let backing = convertToBacking(viewRect)
        let x0 = backing.minX.rounded(), y0 = backing.minY.rounded()
        let x1 = backing.maxX.rounded(), y1 = backing.maxY.rounded()
        guard x1 > x0, y1 > y0 else { return rect }
        let aligned = convertFromBacking(NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        return CGRect(x: aligned.minX, y: bounds.height - aligned.maxY,
                      width: aligned.width, height: aligned.height)
    }
    override func updateLayer() {
        let r = look.map { 9 + $0 / 8 } ?? row
        let c = look.map { $0 % 8 } ?? frameIndex
        let image: CGImage?
        if let shelfAction { image = sprites.actionFrame(shelfAction.asset, frame: shelfAction.frame) }
        else if let pack = character.pack { image = pack.frame(packMotion, frameIndex) ?? pack.frame(.idle, 0) }
        else if character == .jiyingying { image = sprites.actionFrame(characterMotion.asset, frame: frameIndex) }
        else if let variant = idleVariant { image = sprites.actionFrame(actionName(variant), frame: frameIndex) }
        else if row == 4 && look == nil { image = sprites.actionFrame("greet", frame: frameIndex) }
        else if row == 7 && look == nil { image = sprites.actionFrame("work", frame: frameIndex) }
        else if (row == 5 || row == 6) && look == nil { image = sprites.actionFrame("blocked", frame: frameIndex) }
        else if row == 8 && look == nil { image = sprites.actionFrame("celebrate", frame: frameIndex) }
        else if row == 0 && look == nil { image = sprites.actionFrame("idle", frame: frameIndex) }
        else if (row == 1 || row == 2) && look == nil { image = sprites.actionFrame("run", frame: frameIndex) }
        else { image = sprites.frame(row: r, column: c) }
        guard let crop = image else { return }
        var offset = CGPoint.zero
        if shelfAction == nil && character == .dragon && row == 7 && frameIndex >= 48 && idleVariant == nil && look == nil && !reduceMotion {
            offset = pixelAlignedTypingOffset(elapsed: ProcessInfo.processInfo.systemUptime - workStateStarted,
                                             size: bounds.size, backingScale: window?.backingScaleFactor ?? 1)
        }
        let placement = shelfAction == nil && look == nil
            ? alignedPlacement(row: row, variant: idleVariant, frame: frameIndex) : SpritePlacement()
        let widenedFlight = crop.width == SpriteRows.flightActionWidth
        let drawnWidth = bounds.width * placement.scale * (widenedFlight
            ? CGFloat(SpriteRows.flightActionWidth) / CGFloat(SpriteRows.standardActionWidth) : 1)
        // The larger view houses the extra artwork. Always use the character's
        // logical size for scaling, and pin the image to the same floor.
        let baseHeight = character == .jiyingying ? bounds.width * 416 / 384 : bounds.height
        let drawnHeight = baseHeight * placement.scale * CGFloat(crop.height) / 416
        let x = (bounds.width - drawnWidth) / 2
        let y = bounds.height - placement.top * baseHeight / 416 - drawnHeight
        let destination = CGRect(x:x, y:y, width:drawnWidth, height:drawnHeight)
        let aligned = pixelAlignedSpriteRect(destination)
        // NSView is flipped; convert the original drawing coordinates into
        // the backing layer's coordinates without moving the character.
        let layerFrame = CGRect(x: aligned.minX + offset.x,
                                y: bounds.height - aligned.maxY - offset.y,
                                width: aligned.width, height: aligned.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.setAffineTransform(.identity)
        layer?.masksToBounds = !widenedFlight
        spriteLayer.frame = layerFrame
        let facesLeft = characterMotion == .run && JiyingMotion.runFacingFrames.contains(frameIndex)
        if character == .jiyingying && characterFacingLeft && facesLeft {
            spriteLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        }
        spriteLayer.contentsScale = window?.backingScaleFactor ?? 1
        spriteLayer.contents = crop
        CATransaction.commit()
    }
    private var interactionRect: NSRect {
        let height = min(bounds.height, bounds.width * 416 / 384)
        return NSRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactionRect.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
    override func updateTrackingAreas() {
        if let tracking = tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: interactionRect.intersection(visibleRect),
                               options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(t); tracking=t
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent) {
        hovered = true
        if !dragging { onRelease?() }
    }
    override func mouseExited(with event:NSEvent) {
        hovered = false
        characterGreetedOnHover = false
        if !dragging { onRelease?() }
    }
    override func mouseDown(with event:NSEvent) {
        guard let delegate = NSApp.delegate as? AppDelegate else { return }
        delegate.stopWander()
        if let pack = character.pack { pack.prefetch(pack.clip(.lift) == nil ? .idle : .lift, 0) }
        else { sprites.prefetchAction(character == .dragon ? "lift" : JiyingMotion.lift.asset, frame: 0) }
        initialPoint = NSEvent.mouseLocation
        initialAnchor = delegate.petAnchor
        lastDragX = initialPoint.x
        dragging = false
    }
    override func mouseDragged(with event:NSEvent) {
        let p=NSEvent.mouseLocation, dx=p.x-initialPoint.x, dy=p.y-initialPoint.y
        if hypot(dx,dy)>4 && !dragging {
            dragging = true
            stopShelfAction()
            (NSApp.delegate as? AppDelegate)?.cancelIdleSlideForDrag()
            playCarry()
        }
        guard dragging else { return }
        let movement = p.x-lastDragX
        if abs(movement)>1 { lastDragX=p.x }
        (NSApp.delegate as? AppDelegate)?.dragPet(
            to: NSPoint(x: initialAnchor.x + dx, y: initialAnchor.y + dy), pointer: p)
    }
    override func mouseUp(with event:NSEvent) {
        if dragging { dragging=false; stopCarry(); (NSApp.delegate as? AppDelegate)?.finishDrag(); onRelease?() }
        else { onClick?() }
    }
    override func rightMouseDown(with event:NSEvent) { if let d = NSApp.delegate as? AppDelegate { d.showMenu(event:event,view:self) } }
}

private struct TrackedQuota {
    var baseline: QuotaSnapshot?
    var firstRecorded: QuotaSnapshot?
}

private struct CompletedQuota {
    let turnID: String
    let snapshot: QuotaSnapshot?
    let estimated: QuotaConsumption?
    let partial: Bool
    let isLoading: Bool
    let isStale: Bool
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSSharingServicePickerDelegate, NSSharingServiceDelegate, UNUserNotificationCenterDelegate {
    let codexID = "com.openai.codex"
    var reader = ActivityReader.local()
    var sourceRevision = 0
    let readQueue = DispatchQueue(label: "local.codex.gptdragon.activity", qos: .utility)
    var window: FloatingGlassPanel!, pet: PetView!, root: FileShelfDropTarget!, bar: NSView!
    var railContent: NSView!, railButtons: RailButtons!, railHandle: NSButton!
    var railMotion: Timer?
    private var railMotionTarget: (NSRect, CGFloat, CGFloat, CGFloat)?
    var headGlass: NSView!, head: ProcessCapsule!, featuredID: String?
    var headBack: TaskStackBack!, headBackGlass: NSView!
    private let completionInbox = TaskReminderInbox()
    private let pendingInbox = PendingTaskReminders()
    private var pendingItems: [PendingTaskReminder] = []
    private var reminderTimer: Timer?
    private var notificationChats: [String: String] = [:]
    private var lastApprovalEvent: Date?
    private var lastQuestionEvent: Date?
    private var observedReviewKeys = Set<String>()
    private enum ReminderSource { case activity, native, hook, ipc }
    private var reminderSources: [PendingTaskReminder.ID: Set<ReminderSource>] = [:]
    private var lastQueueRead: Date?
    private var diagnosticsView: TabbedGlassPanel?
    private var diagnosticsTab = 0
    private var diagnosticsSignature = ""
    private var notificationAuthorization: UNAuthorizationStatus?
    private var notificationsEnabled: Bool { UserDefaults.standard.bool(forKey: "taskSystemNotifications") }
    private let keepAwake = TaskKeepAwake()
    private let keepAwakeIcon = NSImageView()
    private var headStacked = false
    var composer: InlineComposer?, railEditor: InlineComposer?
    var composerMode: InlineComposer.Mode = .task
    var chatDraft = "", chatSubmitted = ""
    private var taskDraftSelection = NSRange(location: 0, length: 0)
    private var chatDraftSelection = NSRange(location: 0, length: 0)
    var lastChatReply: String?
    var chatBubble: FloatingGlassPanel?
    private weak var chatBubbleText: NSTextView?
    private var chatBubbleDismissed = false
    var expanded = false, collapseTimer: Timer?
    var holdCollapsedUntilExit = false
    var panel: FloatingGlassPanel?
    var panelController: ActivityPanel?
    private var tasksExpanded = false
    private var taskStackProgress: CGFloat = 0
    private var taskStackMotion: Timer?
    private var taskStackOrder: [String] = []
    private var keepsTaskStack: Bool { tasksExpanded || taskStackProgress > 0 }
    private var taskClickMonitors: [Any] = []
    private let extraTaskScroll = NSScrollView()
    private let extraTaskDocument = NSView()
    private var extraTaskCards: [String: (ProcessCapsule, NSView)] = [:]
    var chatController: PetChat?
    var reviewPanel: ReviewPanel?
    private var reviewGlass: NSView?
    private var shownReviewKeys: [String] = []
    private let noticeSounds = NoticeSounds()
    private var soundedReviewPrompts: Set<PendingTaskReminder.ID> = []
    private var soundedCompanionPrompts: Set<PendingTaskReminder.ID> = []
    private var reviewReveal: (start: TimeInterval, timer: Timer)?
    private var reviewDismiss: Timer?
    private var approvalAnimationStarted: TimeInterval?
    private var shownSuccessRevision: String?
    let reviewBridge = ReviewBridge()
    private let permissionHook = PermissionHookBridge()
    private let nativeApproval = NativeApprovalBridge()
    private var combinedReviews: [LiveReview] {
        var existing = reviewBridge.reviews + permissionHook.reviews
        if !nativeApproval.reviews.isEmpty {
            let coveredApprovals = Set(existing.filter { !$0.isQuestion && $0.canRespondInPet }.map(\.thread))
            let ipcQuestions = existing.filter(\.isQuestion)
            let fallback = nativeApproval.reviews.filter { review in
                guard review.isQuestion else { return !coveredApprovals.contains(review.thread) }
                return !ipcQuestions.contains { request in
                    request.thread == review.thread && request.asyncQuestionMessageIDs.contains { review.asyncQuestionMessageIDs.contains($0) }
                }
            }
            let nativeActionable = Set(fallback.filter { !$0.isQuestion && $0.canRespondInPet }.map(\.thread))
            existing.removeAll { !$0.isQuestion && nativeActionable.contains($0.thread) && !$0.canRespondInPet &&
                $0.method == "item/permissions/requestApproval" }
            existing += fallback
        }
        guard running, available, reviewConnectionWanted else { return existing }
        let approvals = Set(existing.filter { !$0.isQuestion }.map(\.thread))
        let blockingQuestions = Set(existing.filter { $0.isQuestion && $0.asyncQuestionMessageIDs.isEmpty }.map(\.thread))
        return existing + activity.pendingNotices.filter { notice in
            guard notice.kind == .question else { return !approvals.contains(notice.thread) }
            if notice.questions.isEmpty { return !blockingQuestions.contains(notice.thread) }
            return !existing.contains { $0.thread == notice.thread && $0.asyncQuestionMessageIDs.contains(notice.call) }
        }.map(\.review)
    }
    private var reviewStatus: String {
        if reviewBridge.isReady { return reviewBridge.status }
        if permissionHook.ready { return permissionHook.status }
        if nativeReviewAvailable {
            if nativeApproval.submitting || !nativeApproval.reviews.isEmpty || nativeApproval.status == NativeApprovalBridge.submittedStatus {
                return nativeApproval.status
            }
            return "桌面审批已就绪 · 等待请求"
        }
        if wantsNativeApprovalPermission { return "在辅助功能中授权后可读取桌面审批" }
        if available && running { return "活动已连接 · 审批请在 Codex 处理" }
        return reviewBridge.status
    }
    private var reviewSuccessRevision: String? {
        if !reviewBridge.isRefreshingRequests, reviewBridge.inFlightCount == 0, reviewBridge.status == "已提交到 Codex" {
            return "ipc-\(reviewBridge.successRevision)"
        }
        if !nativeApproval.submitting, nativeApproval.status == NativeApprovalBridge.submittedStatus {
            return "macOS-\(nativeApproval.successRevision)"
        }
        return nil
    }
    private var nativeReviewAvailable: Bool { running && NativeApprovalBridge.enabled && nativeApproval.trusted && reviewConnectionWanted }
    private var reviewAvailable: Bool { reviewBridge.isReady || permissionHook.ready || nativeReviewAvailable }
    private var lastReviewConnectAttempt: Date?
    var bell: NSButton!, pencil: NSButton!
    private var quotaButton: QuotaButton!
    private let updater = MainActor.assumeIsolated { GitHubUpdater() }
    private var updateButton: NSButton!
    private var expandedRailWidth: CGFloat {
        (updateButton?.isHidden == false ? 122 : 94) + (keepAwake.session == nil ? 0 : 18)
            - (enabledQuotaProviders.isEmpty ? 28 : 0)
    }
    private let normalRailHeight = PetPlacement.normalRailHeight
    private var completionTurnShown: String?
    private var characterCompletionTurn: String?
    private var jiyingSong: JiyingMotion?
    private var completionCard = false
    private let quotaStore = QuotaStore()
    private var quotaNoticeTracker = QuotaNoticeTracker()
    private var quotaResetSchedule = QuotaResetSchedule()
    private var quotaResetTimer: Timer?
    private var quotaNoticeOverlay: QuotaNoticeOverlay!
    private var railGlassContainer: NSView?
    private var quotaNoticeQueue: [(notice: QuotaNotice, expires: Date)] = []
    private var quotaNotice: QuotaNotice?
    private var quotaNoticeMotion: Timer?
    private var quotaNoticeHold: Timer?
    private var quotaNoticeProgress: CGFloat = 1
    private var quotaNoticeOpacity: CGFloat = 1
    private var quotaNoticeDestination: (frame: NSRect, right: Bool)?
    private var showingLowQuota: Bool { quotaNotice?.isReset == false && controls && composer == nil }
    private let fileShelf = FileShelfStore()
    private let clipboardHotKey = ClipboardShelfHotKey()
    private var recordingClipboardShortcut = false
    private let fileShelfHover = MusicRailHoverRegion()
    private let fileShelfEntryIcon = NSImageView()
    private var fileShelfEntryGlass: NSView!
    private var fileShelfSeedGlass: NSView!
    private var fileShelfNeckGlass: NSView!
    private var fileShelfButton: NSButton!
    private var fileShelfDestination: (frame: NSRect, right: Bool)?
    private var fileShelfReferenceRail = NSRect.zero
    private var fileShelfPresentedFrame: NSRect?
    private var fileShelfProgress: CGFloat = 0
    private var fileShelfMotion: Timer?
    private var fileShelfTarget: CGFloat = 0
    private var fileShelfIsSeparating = false
    private var fileShelfDwellTimer: Timer?
    private var fileShelfDockTimer: Timer?
    private static let shelfDwellKey = "fileShelfRecentUntil"
    private var fileShelfRecentUntil = UserDefaults.standard.object(forKey: AppDelegate.shelfDwellKey) as? Date ?? .distantPast
    private var fileShelfHoverTimer: Timer?
    private var fileShelfCloseTimer: Timer?
    private var fileShelfMessageTimer: Timer?
    private var fileShelfPanel: FloatingGlassPanel?
    private var fileShelfClosing = false
    private var fileShelfCloseCallbacks: [() -> Void] = []
    private var shelfHoverDismissedArea: NSRect?
    private var shelfClickMonitors: [Any] = []
    private var fileShelfPinnedFrame: NSRect?
    private var fileShelfResizeTarget: NSRect?
    private var shelfEntryWaitingForPanel = false
    private var conversionPinnedOrigin: NSPoint?
    private var shelfFeedback: (panel: FloatingGlassPanel, label: NSTextField?, timer: Timer)?
    private var shelfDropID: UUID?
    private var fileShelfList: FileShelfListView?
    private var fileShelfPreviewPanel: FloatingGlassPanel?
    private var fileShelfPreview: FileShelfQuickPreview?
    private var fileShelfPreviewID: UUID?
    private weak var fileShelfPreviewOwner: NSWindow?
    private var taskFileResults: TaskFileResults!
    private var conversionPanel: FloatingGlassPanel?
    private var conversionView: ShelfConversionView?
    private var conversionPending = false
    private var conversionHint: NSView!
    private let conversionHintLabel = NSTextField(labelWithString: "转换格式")
    private var fileShelfDragging = false
    private var shelfDeliveryActive = false
    private var shelfSharingPicker: NSSharingServicePicker?
    private var shelfAirDropService: NSSharingService?
    private var receivingShelfDrag = false
    private var shelfCopyPending = false
    private var canAnimateFileShelf: Bool {
        guard !pet.dragging, !pet.reduceMotion, !taskMotionActive,
              preview.map({ $0.until <= Date() }) ?? true else { return false }
        switch pet.character {
        case .dragon: return pet.row != 8
        case .jiyingying: return pet.characterMotion != .complete
        case .bundledPack, .imported: return false
        }
    }
    private var showsShelfEntry: Bool {
        controls && composer == nil && (fileShelfProgress > 0 || fileShelfTarget == 1)
    }
    private var isPointerOnFileShelf: Bool {
        !fileShelfHover.isHidden && fileShelfHover.frame.contains(window.convertPoint(fromScreen: NSEvent.mouseLocation))
    }
    private var isPointerNearShelfDock: Bool {
        let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return [normalRailHover, musicHover, fileShelfHover].contains { !$0.isHidden && $0.frame.contains(point) }
    }
    private let deepSeekBalance = DeepSeekBalanceStore()
    private let quotaDisplayKey = "quotaDisplayProviderV1"
    private static let disabledQuotaKey = "disabledQuotaProvidersV1"
    private var enabledQuotaProviders: Set<QuotaProvider> = {
        let disabled = Set(UserDefaults.standard.stringArray(forKey: disabledQuotaKey) ?? [])
        return Set(QuotaProvider.allCases.filter { !disabled.contains($0.rawValue) })
    }()
    private var quotaProvider: QuotaProvider {
        let preferred = UserDefaults.standard.string(forKey: quotaDisplayKey).flatMap(QuotaProvider.init(rawValue:)) ?? .codex
        return enabledQuotaProviders.contains(preferred) ? preferred : (preferred.nextEnabled(in: enabledQuotaProviders) ?? .codex)
    }
    private var comparableQuotaProviders: [QuotaProvider] {
        QuotaProvider.allCases.filter { $0 != .deepseek && enabledQuotaProviders.contains($0) }
    }
    private var showsDeepSeekBalance: Bool { quotaProvider == .deepseek && enabledQuotaProviders.contains(.deepseek) }
    private var showsCodexQuota: Bool { quotaProvider == .codex && enabledQuotaProviders.contains(.codex) }
    private let antigravityQuota = AntigravityQuotaConnection()
    private let assistantQueue = DispatchQueue(label: "perch.assistant.status", qos: .utility)
    private let dshNative = DSHNativeReadings()
    private var assistantQuota: [QuotaProvider: AssistantQuota] = [:]
    private var assistantQuotaStatus: [QuotaProvider: String] = [:]
    private var assistantQuotaAttempt: [QuotaProvider: Date] = [:]
    private var loadingAssistantQuota = Set<QuotaProvider>()
    private var companionTasks: [CompanionTask] = []
    private var companionCompletion: (task: CompanionTask, time: Date, token: String)?
    private var companionAnimation: (token: String, started: Date)?
    private var quotaProvidersOnButton: [QuotaProvider] = []
    private var quotaSelectionPreview: (timer: Timer, openedWhenClicked: Set<QuotaProvider>)?
    private var antigravityQuotaOpen = false
    private var geminiQuotaOpen = false
    private var openedQuotaProviders: Set<QuotaProvider> {
        var opened = Set<QuotaProvider>()
        if running { opened.insert(.codex) }
        if antigravityQuotaOpen { opened.insert(.antigravity) }
        if geminiQuotaOpen { opened.insert(.gemini) }
        return opened.intersection(enabledQuotaProviders)
    }
    private var quotaComparison: (providers: [QuotaProvider], timer: Timer)?
    private var automaticQuotaProviders: [QuotaProvider] {
        QuotaProvider.displayed(preferred: quotaProvider, opened: openedQuotaProviders,
                                codexActive: available && running && !activity.working.isEmpty,
                                agents: Set(companionTasks.map(\.agent)), enabled: enabledQuotaProviders)
    }
    private var visibleQuotaProviders: [QuotaProvider] {
        let automatic = automaticQuotaProviders
        guard !automatic.isEmpty else { return [] }
        if let comparison = quotaComparison {
            let candidates = Set(comparison.providers + automatic)
            return comparableQuotaProviders.filter(candidates.contains)
        }
        if let preview = quotaSelectionPreview,
           automatic.count < 2 || preview.openedWhenClicked == openedQuotaProviders {
            return [quotaProvider]
        }
        return automatic
    }
    private var freshCompanionCompletion: (task: CompanionTask, time: Date, token: String)? {
        guard let completion = companionCompletion,
              Date().timeIntervalSince(completion.time) < TaskCompletionNotice.visibleDuration,
              !companionTasks.contains(where: { $0.id == completion.task.id }) else { return nil }
        return completion
    }
    private var scanningCompanions = false
    private var lastCompanionScan = Date.distantPast
    private var companionScanVersion = 0
    private var dshEventFile: URL? {
        UserDefaults.standard.string(forKey: "dshEventFile").map { URL(fileURLWithPath: $0) }
    }
    private func followsCompanion(_ agent: CompanionAgent) -> Bool {
        UserDefaults.standard.object(forKey: "monitorAgent." + agent.rawValue) as? Bool ?? true
    }
    private var companionAwaiting: Bool { companionTasks.contains(where: \.needsAttention) }
    private var activeCards: [ChatActivity] {
        let codex = available && running ? activity.working : []
        return codex + companionTasks.map { ChatActivity(id: $0.id, title: $0.title, turn: nil) }
    }
    private var trackedQuotas: [String: TrackedQuota] = [:]
    private var lastActiveQuotaCheck = Date.distantPast
    private var completedQuota: CompletedQuota?
    private var completionFiles: [URL] = []
    var poll: Timer?, cursorPoll: Timer?
    var isReading = false, running = false, available = false
    var activity = ActivitySnapshot(chats: [])
    var lastRead: Date?, outcome: (row: Int, time: Date, chat: ChatActivity)?
    var unread: Set<String> = []
    var draft = ""
    var preview: (row: Int, until: Date)?
    var follow = false, controls = true, clearPanel = true, size: CGFloat = 160
    var stateText = "正在读取本机活动"
    let musicMonitor = MusicMonitor()
    private let musicQueueReader = MusicQueueReader()
    private let musicRail = MusicRailView()
    private let musicHover = MusicRailHoverRegion()
    private let normalRailHover = MusicRailHoverRegion()
    private let musicArtwork = NSCache<NSString, NSImage>()
    private var musicMissingArtwork: Set<String> = []
    private var musicArtworkLoading = false
    private var musicArtworkTimer: Timer?
    private var musicCollapseTimer: Timer?
    private var musicExpanded = false
    private var musicQueueOpen = false
    private var musicSourceID: String?
    private var musicTrackID: String?
    private var musicQueuePoll: Timer?
    private var musicQueueGeneration = UUID()
    private var readingMusicQueue = false
    private var musicQueueSnapshot: MusicQueueSnapshot?
    private var musicSourceTracks: [MusicPlaylist.Track] = []
    private var musicSourceLookupID: String?
    private var musicGeometry = NSRect.zero
    private var musicOwnsStatus = false
    private var musicRailPresented: Bool { controls && composer == nil && musicMonitor.playback != nil }
    private var optionsPanel: FloatingGlassPanel?
    private var petMenuPanel: FloatingGlassPanel?
    private var petMenuClickMonitors: [Any] = []
    private var optionsPage: Int?
    private var settingsView: TabbedGlassPanel?
    private var settingsTab = 0
    private var previewCategory = AnimationPreviewCategory.idle
    private static let bundledCharacters: [PetCharacter] = {
        guard AppEdition.isPublic else { return [.dragon, .jiyingying] }
        var characters: [PetCharacter] = []
        if Bundle.main.url(forResource: "000", withExtension: "png", subdirectory: "Actions/jiyingying-idle") != nil {
            characters.append(.jiyingying)
        }
        if let glow = CharacterPack.bundledGlow() { characters.append(.bundledPack(glow)) }
        return characters
    }()
    private static let hiddenCharactersKey = "hiddenBundledCharactersV1"
    private var characterChoices: [PetCharacter] = []
    private var packPreviewUntil: Date?
    private let characterManagementQueue = DispatchQueue(label: "local.codex.gptdragon.character-import", qos: .userInitiated)
    private var managingCharacter = false
    private var wanderTimer: Timer?
    private var wanderNext = Date().addingTimeInterval(Double.random(in: 45...90))
    private var wanderEnabled = true
    private var idleSlide: (timer: Timer, home: NSPoint)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let defaults = UserDefaults.standard
        UNUserNotificationCenter.current().delegate = self
        let firstOpen = defaults.object(forKey: "firstOpenConnectionCheck") == nil
            && defaults.object(forKey: "position") == nil
            && defaults.object(forKey: "petCharacter") == nil
            && defaults.object(forKey: "reviewConnectionEnabled") == nil
        defaults.set(true, forKey: "firstOpenConnectionCheck")
        follow = defaults.bool(forKey: "follow")
        wanderEnabled = defaults.object(forKey: "wanderEnabled") as? Bool ?? true
        if let path = defaults.string(forKey: "activityFolder"), path.hasPrefix("/") {
            reader = .local(override: URL(fileURLWithPath: path, isDirectory: true))
        }
        controls = defaults.object(forKey: "controls") as? Bool ?? true
        clearPanel = defaults.object(forKey: "clearPanel") as? Bool ?? true
        let hidden = Set(defaults.stringArray(forKey: Self.hiddenCharactersKey) ?? [])
        characterChoices = Self.bundledCharacters.filter { !hidden.contains($0.rawValue) }
            + CharacterPack.installed().map(PetCharacter.imported)
        if characterChoices.isEmpty {
            guard let fallback = Self.bundledCharacters.first else {
                let alert = NSAlert()
                alert.messageText = "Perch 缺少内置角色素材"
                alert.informativeText = "请从完整的发布包重新安装，或重新运行构建。"
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
                NSApp.terminate(nil)
                return
            }
            defaults.set(hidden.subtracting([fallback.rawValue]).sorted(), forKey: Self.hiddenCharactersKey)
            characterChoices = [fallback]
        }
        let character = characterChoices.first { $0.rawValue == defaults.string(forKey: "petCharacter") } ?? characterChoices[0]
        size = character.savedSize(in: defaults)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 800)
        let dimensions = layoutSize
        let saved = defaults.array(forKey: "position") as? [Double]
        var origin = NSPoint(x: screen.maxX - dimensions.width - 40, y: screen.minY + 40)
        if let p = saved, p.count == 2,
           NSScreen.screens.contains(where: { $0.visibleFrame.intersects(NSRect(origin: NSPoint(x: p[0], y: p[1]), size: dimensions)) }) {
            origin = NSPoint(x: p[0], y: p[1])
        }
        window = FloatingGlassPanel(contentRect: NSRect(origin: origin, size: dimensions), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.allowsOffscreenFrame = true
        window.keyAllowed = false
        window.delegate = self
        window.onCancel = { [weak self] in self?.closeComposer() }
        window.onDraftSubmit = { [weak self] in self?.composer?.submit() }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        root = FileShelfDropTarget(frame: .zero)
        window.contentView = root
        pet = PetView(frame: .zero)
        pet.setCharacter(character)
        pet.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pet.onClick = { [weak self] in
            guard let self else { return }
            if self.composer != nil { self.closeComposer() }
            else if !self.controls { self.toggleControls() }
            else if self.expanded { self.showActivity() }
        }
        pet.onRelease = { [weak self] in self?.refreshAnimation() }
        pet.onHeadHeightChange = { [weak self] in
            guard let self, self.featuredID != nil || self.reviewPanel != nil ||
                  self.chatBubble != nil || self.taskFileResults?.hasFiles == true else { return }
            self.layoutWindow()
        }
        pet.onCanvasHeightChange = { [weak self] previous in self?.relayoutAfterArtworkChange(previous) }
        pet.onShowContextMenu = { [weak self] in
            guard let self else { return }
            let frame = self.petBodyRect
            self.showMenu(at: NSPoint(x: frame.midX, y: frame.midY))
        }
        root.addSubview(pet)
        buildBar(in: root)
        configureFileShelf()
        clipboardHotKey.perform = { [weak self] in self?.stashClipboard() }
        _ = clipboardHotKey.set(ClipboardShelfShortcut.load(from: defaults))
        head = ProcessCapsule(frame: .zero)
        head.onOpen = { [weak self] in
            guard let self, let id = self.featuredID else { return }
            if self.headStacked && !self.tasksExpanded { self.setTaskPickerExpanded(true); return }
            if !self.tasksExpanded, self.combinedReviews.contains(where: { $0.thread == id }) { self.presentReview(automatically: false, thread: id) }
            else { self.openTaskCard(id) }
        }
        head.onShowTasks = head.onOpen
        head.contextMenu = { [weak self] in self?.awakeMenu(for: self?.featuredID) }
        keepAwake.didChange = { [weak self] in self?.layoutWindow(animateRail: true) }
        headBack = TaskStackBack(frame: .zero)
        headBack.onClick = { [weak self] in self?.setTaskPickerExpanded(true) }
        headBackGlass = makeGlass(content: NSView(), radius: 19, clear: clearPanel, textSurface: true, tintStrength: 0)
        headBackGlass.autoresizingMask = [.width, .height]
        headBack.addSubview(headBackGlass)
        headBack.isHidden = true
        root.addSubview(headBack)
        headGlass = makeGlass(content: head, radius: 19, clear: clearPanel, textSurface: true, tintStrength: 0)
        headGlass.isHidden = true
        extraTaskScroll.drawsBackground = false
        extraTaskScroll.hasVerticalScroller = true
        extraTaskScroll.autohidesScrollers = true
        extraTaskScroll.scrollerStyle = .overlay
        extraTaskScroll.documentView = extraTaskDocument
        extraTaskScroll.isHidden = true
        root.addSubview(extraTaskScroll)
        root.addSubview(headGlass)
        layoutWindow()
        window.orderFrontRegardless()
        updateIndicators()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkStatus() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        poll = t
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.addObserver(
            self, selector: #selector(updateMotion), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceNotifications.addObserver(self, selector: #selector(endDeepSeekBalanceAccess), name: event, object: nil)
        }
        reviewBridge.didChange = { [weak self] in self?.reviewChanged() }
        nativeApproval.onChange = { [weak self] in self?.reviewChanged() }
        permissionHook.onChange = { [weak self] in self?.reviewChanged() }
        permissionHook.onSent = { [weak self] in
            guard let self else { return }
            self.reviewChanged()
            let current = self.panel
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak current] in
                guard let self, let current, self.panel === current, self.combinedReviews.isEmpty else { return }
                current.close()
            }
        }
        permissionHook.start()
        quotaStore.didChange = { [weak self] in
            guard let self else { return }
            self.updateQuotaButton()
            self.updateProgress()
            self.observeQuotaNotices()
        }
        deepSeekBalance.didChange = { [weak self] in self?.updateQuotaButton() }
        updateQuotaButton()
        observeQuotaNotices()
        quotaStore.refresh()
        refreshSelectedAssistantQuota()
        musicArtwork.totalCostLimit = 1_500_000
        musicArtwork.countLimit = 36
        musicMonitor.didChange = { [weak self] _ in
            self?.refreshDiagnostics()
            self?.refreshAnimation()
            if self?.settingsTab == 1 { self?.refreshSettings() }
        }
        musicMonitor.didUpdate = { [weak self] in self?.musicPlaybackChanged() }
        if defaults.bool(forKey: "musicSingingEnabled") { musicMonitor.start() }
        updater.changed = { [weak self] state in self?.updateDownloadButton(state) }
        updater.checked = { [weak self] message in
            self?.updateButton.toolTip = message
            self?.updateButton.setAccessibilityLabel(message)
        }
        updater.start()
        configureCursorTimer()
        checkStatus()
        if firstOpen {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.optionsPanel == nil, self.panel == nil else { return }
                self.diagnosticsTab = 1
                self.presentOptionsPage(8)
            }
        }
    }

    private var layoutSize: NSSize { NSSize(width: size, height: size * 208 / 192 + (controls ? 31 : 0)) }
    private var restingAnchor: NSPoint?

    fileprivate var petAnchor: NSPoint {
        if pet.frame.width > 0 {
            return NSPoint(x: window.frame.minX + pet.frame.midX, y: window.frame.minY + pet.frame.minY)
        }
        return NSPoint(x: window.frame.midX, y: window.frame.minY + (controls ? 31 : 0))
    }

    private func screenForPet(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? window.screen ?? NSScreen.main
    }

    private var petScreen: NSScreen? {
        screenForPet(at: NSPoint(x: petBodyRect.midX, y: petBodyRect.midY))
    }

    private var petBodyRect: NSRect {
        NSRect(x: petAnchor.x - size / 2, y: petAnchor.y, width: size, height: size * 416 / 384)
    }

    private var petHeadRect: NSRect {
        var frame = petBodyRect
        frame.size.height -= pet.headInsetPixels * size / 384
        return frame
    }

    private var canPlayCharacterIdle: Bool {
        let hasCodexOutcome = available && running &&
            (outcome.map { Date().timeIntervalSince($0.time) < ($0.row == 8 ? 10.1 : 4) } ?? false)
        return pet.character == .jiyingying && !pet.dragging && !pet.hovered && !pet.reduceMotion &&
            !taskMotionActive && !hasCodexOutcome && musicMonitor.state != .playingSong && composer == nil &&
            optionsPanel?.isVisible != true && panel?.isVisible != true && chatBubble?.isVisible != true &&
            (preview.map { Date() >= $0.until } ?? true)
    }

    private func prepareCharacterIdle() {
        guard idleSlide == nil, let motion = pet.nextCharacterIdle() else { return }
        let home = petAnchor
        guard let screen = petScreen, let ink = motion.visibleInk else {
            pet.startCharacterIdle(motion)
            return
        }
        let fitted = PetPlacement.animationAnchor(home, sourceInk: ink, scale: size / 384, visible: screen.visibleFrame)
        if hypot(fitted.x - home.x, fitted.y - home.y) <= 0.5 {
            pet.startCharacterIdle(motion)
        } else {
            slideForCharacterIdle(to: fitted, home: home, on: screen, then: motion)
        }
    }

    private func slideForCharacterIdle(to target: NSPoint, home: NSPoint, on screen: NSScreen?,
                                       then motion: JiyingMotion? = nil) {
        idleSlide?.timer.invalidate()
        let origin = petAnchor
        let dx = target.x - origin.x, dy = target.y - origin.y
        let duration = min(0.42, max(0.18, Double(hypot(dx, dy)) / 150))
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tick in
            guard let self else { tick.invalidate(); return }
            if self.pet.dragging || self.pet.character != .jiyingying {
                tick.invalidate()
                self.idleSlide = nil
                return
            }
            if motion != nil && (!self.canPlayCharacterIdle || self.pet.characterMotion != .idle) {
                self.slideForCharacterIdle(to: home, home: home, on: screen)
                return
            }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
            let eased = t * t * (3 - 2 * t)
            self.layoutWindow(requestedAnchor: NSPoint(x: origin.x + dx * eased, y: origin.y + dy * eased), on: screen)
            if t >= 1 {
                tick.invalidate()
                self.idleSlide = nil
                if let motion {
                    self.restingAnchor = home
                    self.pet.startCharacterIdle(motion)
                }
            }
        }
        idleSlide = (timer, home)
        RunLoop.main.add(timer, forMode: .common)
    }

    private func relayoutAfterArtworkChange(_ previous: JiyingMotion) {
        if previous.isIdleAction, !pet.characterMotion.isIdleAction, let home = restingAnchor,
           !pet.dragging, !pet.reduceMotion {
            let current = petAnchor
            if hypot(current.x - home.x, current.y - home.y) > 0.5 {
                let screen = petScreen
                layoutWindow(requestedAnchor: current, on: screen)
                slideForCharacterIdle(to: home, home: home, on: screen)
                return
            }
        }
        layoutWindow()
    }

    func cancelIdleSlideForDrag() {
        idleSlide?.timer.invalidate()
        idleSlide = nil
        if pet.characterMotion.isIdleAction { restingAnchor = nil }
    }

    private func layoutWindow(animateRail: Bool = false, requestedAnchor: NSPoint? = nil,
                              on screen: NSScreen? = nil) {
        let requested = requestedAnchor ?? restingAnchor ?? petAnchor
        let animate = window.isVisible && !pet.dragging && !pet.reduceMotion && (animateRail || railMotion != nil)
        let old = window.frame
        let oldRail = bar.frame.offsetBy(dx: old.minX, dy: old.minY)
        let composerHeight = composer?.preferredHeight ?? 0
        let restHeight: CGFloat = controls ? 31 : 0
        // Keep room for the outgoing surface until it finishes shrinking.
        let reservedHeight: CGFloat = animate && railEditor != nil ? bar.frame.height + 3 : 0
        let musicHeight = musicRailPresented && musicExpanded
            ? musicRail.height(showList: musicQueueOpen) + 3 : 0
        let bottom = max(restHeight, composerHeight > 0 ? composerHeight + 3 : 0, reservedHeight, musicHeight)
        let petHeight = size * 208 / 192
        let display = (screen ?? screenForPet(at: NSPoint(x: requested.x, y: requested.y + petHeight / 2)))?.visibleFrame ?? old
        // Stable idle silhouette bounds keep the drag limit fixed throughout an animation.
        let idleInk: NSRect
        switch pet.character {
        case .dragon: idleInk = NSRect(x: 69, y: 37, width: 245, height: 351)
        case .jiyingying: idleInk = NSRect(x: 107, y: 39, width: 171, height: 349)
        case .bundledPack: idleInk = NSRect(x: 58, y: 112, width: 268, height: 254)
        case .imported: idleInk = NSRect(x: 0, y: 0, width: 384, height: 416)
        }
        let units = size / 384
        let body = NSRect(x: (idleInk.minX - 192) * units, y: (416 - idleInk.maxY) * units,
                          width: idleInk.width * units, height: idleInk.height * units)
        let anchorBounds = musicRailPresented ? PetPlacement.musicAnchorBounds(in: display) : display
        let resting = PetPlacement.constrainAnchor(requested, body: body, visible: anchorBounds)
        let anchor: NSPoint
        if pet.character == .jiyingying, let ink = pet.characterMotion.visibleInk {
            restingAnchor = resting
            anchor = PetPlacement.animationAnchor(resting, sourceInk: ink, scale: units, visible: anchorBounds)
        } else {
            restingAnchor = nil
            anchor = resting
        }
        let headHeight: CGFloat = completionCard ? 54 : 38
        let cards = PetPlacement.taskCards(center: anchor.x, headTop: anchor.y + petHeight - pet.headInsetPixels * units,
                                         height: headHeight, stacked: headStacked,
                                         extraCount: keepsTaskStack ? extraTaskCards.count : 0, visible: display)
        let flightWidth = size * CGFloat(SpriteRows.flightActionWidth) / CGFloat(SpriteRows.standardActionWidth)
        let compactMusic = musicRailPresented && !musicExpanded
        let railWidth: CGFloat
        if compactMusic {
            railWidth = compactMusicWidth
        } else if musicRailPresented {
            railWidth = MusicRailView.width
        } else if composer != nil || (animate && railEditor != nil) {
            railWidth = max(flightWidth, 334)
        } else {
            railWidth = expandedRailWidth
        }
        var railArea = PetPlacement.railFrame(anchor: anchor, size: NSSize(width: railWidth, height: bottom), visible: display)
        if musicRailPresented, musicExpanded, !pet.dragging,
           oldRail.width >= railWidth - 1, oldRail.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation),
           display.contains(oldRail) {
            railArea.origin.x = oldRail.minX
            railArea.origin.y = min(max(display.minY, oldRail.maxY + 2 - bottom), display.maxY - bottom)
        }
        let restingInset = PetPlacement.restingRailSize.width / 2 + 3
        let restingCenter = min(max(anchor.x, display.minX + restingInset), display.maxX - restingInset)
        let targetRail = railTarget(in: railArea, restingCenterX: restingCenter)
        let shelfPosition = showsShelfEntry ? FileShelfPlacement.entry(beside: targetRail, visible: display) : nil
        let artworkHeight = petHeight + CGFloat(pet.characterMotion.extraCanvasHeight) * units
        var frame = NSRect(x: anchor.x - flightWidth / 2, y: anchor.y, width: flightWidth, height: artworkHeight)
        if bottom > 0 {
            frame = frame.union(compactMusic ? railArea.insetBy(dx: -5, dy: 0) : railArea)
            if controls && composer == nil && !musicRailPresented && !expanded && !showingLowQuota {
                frame = frame.union(targetRail.insetBy(dx: -19, dy: -8))
            }
        }
        if animate && !oldRail.isEmpty {
            frame = frame.union(oldRail)
        }
        if featuredID != nil {
            frame = frame.union(cards.front).union(cards.back)
            if !cards.extra.isEmpty { frame = frame.union(cards.extra) }
        }
        var noticePosition: (frame: NSRect, right: Bool)?
        if let notice = quotaNotice {
            let noticeSize = NSSize(width: quotaNoticeOverlay.width,
                                    height: notice.isReset ? QuotaNoticeOverlay.resetHeight : QuotaNoticeOverlay.height)
            if notice.isReset, reviewPanel == nil, chatBubble == nil {
                let headTop = anchor.y + petHeight - pet.headInsetPixels * units
                let above = featuredID == nil ? headTop : max(cards.front.maxY, cards.back.maxY, cards.extra.maxY)
                let head = NSRect(x: anchor.x, y: above + 4, width: 0, height: 0)
                var resetFrame = PetPlacement.headFrame(size: noticeSize, pet: head, visible: display)
                if featuredID != nil, resetFrame.intersects(cards.front.union(cards.back)) {
                    resetFrame = QuotaNoticeOverlay.lowFrame(beside: cards.front.union(cards.back),
                                                             width: noticeSize.width, visible: display).frame
                }
                noticePosition = (resetFrame, true)
            } else if showingLowQuota {
                noticePosition = QuotaNoticeOverlay.lowFrame(beside: shelfPosition.map { targetRail.union($0.frame) } ?? targetRail,
                    width: noticeSize.width, visible: display, preferRight: shelfPosition.map { !$0.right } ?? true)
            }
        }
        if let noticePosition { frame = frame.union(noticePosition.frame.insetBy(dx: -5, dy: -5)) }
        if let shelfPosition { frame = frame.union(shelfPosition.frame.insetBy(dx: -5, dy: -5)) }
        let origin = frame.origin
        quotaNoticeDestination = noticePosition.map { ($0.frame.offsetBy(dx: -origin.x, dy: -origin.y), $0.right) }
        fileShelfDestination = shelfPosition.map { ($0.frame.offsetBy(dx: -origin.x, dy: -origin.y), $0.right) }
        fileShelfReferenceRail = targetRail.offsetBy(dx: -origin.x, dy: -origin.y)
        let center = anchor.x - origin.x
        if old != frame { window.setFrame(frame, display: false) }
        pet.frame = NSRect(x: center - size / 2, y: anchor.y - origin.y, width: size, height: artworkHeight)
        headGlass.frame = cards.front.offsetBy(dx: -origin.x, dy: -origin.y)
        headBack.frame = cards.back.offsetBy(dx: -origin.x, dy: -origin.y)
        headBackGlass.frame = headBack.bounds
        extraTaskScroll.frame = cards.extra.offsetBy(dx: -origin.x, dy: -origin.y)
        extraTaskDocument.frame = NSRect(x: 0, y: 0, width: cards.extra.width, height: CGFloat(extraTaskCards.count) * 44)
        renderTaskStack()
        syncHeadVisibility()
        positionReviewCard()
        positionChatBubble()
        repositionOptionsPanel()
        if animate, old != frame {
            // A larger input window changes local coordinates, not the starting
            // screen position of the visible capsule.
            bar.frame = oldRail.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        layoutBar(area: railArea.offsetBy(dx: -origin.x, dy: -origin.y), restingCenterX: restingCenter - origin.x, animate: animate)
        repositionFileShelfPanel()
        repositionConversionPanel()
        positionConversionHint()
    }

    private func syncHeadVisibility() {
        let hidden = featuredID == nil || reviewPanel != nil || chatBubble != nil
        headGlass?.isHidden = hidden
        headBack?.isHidden = hidden || !headStacked || keepsTaskStack
        positionTaskFileResults()
        extraTaskScroll.isHidden = hidden || !headStacked || !keepsTaskStack
        syncTaskClickMonitors()
    }

    private func railTarget(in area: NSRect, restingCenterX: CGFloat) -> NSRect {
        let music = musicRailPresented
        let baseline = area.maxY - min(31, area.height)
        if let composer {
            return NSRect(x: area.minX + 1, y: area.maxY - composer.preferredHeight - 2,
                          width: area.width - 2, height: composer.preferredHeight)
        } else if music && musicExpanded {
            return NSRect(x: area.minX, y: area.minY + 1, width: area.width, height: area.height - 3)
        } else if music {
            let width = compactMusicWidth
            return NSRect(x: area.midX - width / 2, y: baseline + PetPlacement.compactMusicInset,
                          width: width, height: showingLowQuota ? 23 : PetPlacement.compactMusicHeight)
        } else if showingLowQuota && !expanded {
            return NSRect(x: area.midX - 15, y: baseline + 1, width: 30, height: 24)
        } else if controls && !expanded && keepAwake.session != nil {
            return NSRect(x: restingCenterX - 13, y: baseline + 6, width: 26, height: 16)
        }
        return PetPlacement.normalRail(in: area, restingCenterX: restingCenterX, baseline: baseline,
                                      expandedWidth: controls && expanded ? expandedRailWidth : nil)
    }

    private func layoutBar(area: NSRect, restingCenterX: CGFloat, animate: Bool) {
        let typing = composer != nil
        let visible = controls || typing
        let music = musicRailPresented
        let showMusicControls = music && musicExpanded
        let showButtons = controls && expanded && !typing && !music
        let baseline = area.maxY - min(31, area.height)
        let target = railTarget(in: area, restingCenterX: restingCenterX)
        let start = bar.frame
        let oldButtons = railButtons.alphaValue
        let oldEditor = railEditor?.alphaValue ?? 0
        let oldMusic = musicRail.alphaValue
        let buttonsAlpha: CGFloat = showButtons ? 1 : 0
        let editorAlpha: CGFloat = typing ? 1 : 0
        let musicAlpha: CGFloat = music ? 1 : 0
        let showQuota = !enabledQuotaProviders.isEmpty
        if quotaButton.isHidden == showQuota {
            quotaButton.isHidden = !showQuota
            musicRail.needsLayout = true
        }
        quotaButton.hoverEnabled = showQuota && (showButtons || showMusicControls)
        musicRail.acceptsClicks = showMusicControls
        musicRail.compactStatusVisible = keepAwake.session != nil
        musicRail.setPresentation(shown: music, expanded: showMusicControls,
                                  listOpen: showMusicControls && musicQueueOpen,
                                  reduceMotion: pet.reduceMotion)
        if music, !musicOwnsStatus {
            musicRail.installStatus(quotaButton, bell)
            musicOwnsStatus = true
        } else if !music, musicOwnsStatus {
            railButtons.addSubview(quotaButton)
            railButtons.addSubview(bell)
            musicOwnsStatus = false
        }
        if !music {
            quotaButton.frame = railButtonFrame(index: 1)
            bell.frame = railButtonFrame(index: showQuota ? 2 : 1)
            updateButton.frame = railButtonFrame(index: showQuota ? 3 : 2)
        }
        musicGeometry = music ? target.insetBy(dx: -5, dy: -5) : .zero
        musicHover.isHidden = !music
        if musicHover.frame != musicGeometry { musicHover.frame = musicGeometry }
        railEditor?.acceptsClicks = typing
        railHandle.isHidden = !visible || showButtons || showMusicControls || typing
        railHandle.frame = NSRect(x: target.midX - 22, y: baseline + 3, width: 44, height: 24)
        railHandle.setAccessibilityLabel(music ? "展开音乐控制" : "展开桌宠控制栏")
        railHandle.toolTip = music ? "展开音乐控制" : "展开桌宠控制栏"
        normalRailHover.isHidden = !controls || typing || music
        let hoverBounds = showButtons ? target : target.union(railHandle.frame)
        normalRailHover.frame = (animate && !start.isEmpty ? hoverBounds.union(start) : hoverBounds).insetBy(dx: -6, dy: -4)
        let screenFrame = window.convertToScreen(target)
        if visible, animate, railMotion != nil, let pending = railMotionTarget,
           pending == (screenFrame, buttonsAlpha, editorAlpha, musicAlpha) { return }
        railMotion?.invalidate()
        railMotion = nil
        railMotionTarget = nil

        if !visible || !animate || start.isEmpty || (start == target && oldButtons == buttonsAlpha &&
                                                        oldEditor == editorAlpha && oldMusic == musicAlpha) {
            bar.isHidden = !visible
            applyRail(target, buttons: buttonsAlpha, editor: editorAlpha, music: musicAlpha)
            removeRetiredEditor()
            return
        }

        bar.isHidden = false
        let epoch = ProcessInfo.processInfo.systemUptime
        let startScreenFrame = window.convertToScreen(start)
        let normalTransition = !typing && oldEditor == 0 && !music && oldMusic == 0
        let distance = min(1, abs(target.width - start.width) / max(1, expandedRailWidth - PetPlacement.restingRailSize.width))
        let duration: TimeInterval = normalTransition ? GlassMotion.mix(0.12, 0.25, distance)
            : (showMusicControls ? 0.30 : 0.27)
        railMotionTarget = (screenFrame, buttonsAlpha, editorAlpha, musicAlpha)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tick in
            guard let self else { tick.invalidate(); return }
            let t = min(1, CGFloat((ProcessInfo.processInfo.systemUptime - epoch) / duration))
            let shape = normalTransition && !showButtons && oldButtons > 0.08 ? (t - 0.21) / 0.79 : t
            func fade(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
                // Fade old controls before they clip; reveal new controls as the surface opens.
                let p = to < from ? min(1, t / 0.55) : max(0, min(1, (t - 0.25) / 0.65))
                return GlassMotion.mix(from, to, GlassMotion.ease(p))
            }
            let current = self.window.convertFromScreen(GlassMotion.frame(from: startScreenFrame, to: screenFrame,
                                                                           progress: GlassMotion.ease(shape)))
            let normalAlpha: CGFloat
            if buttonsAlpha > oldButtons {
                let reveal = max((t - 0.67) / 0.33, (current.width - target.width + 15) / 15 * t)
                normalAlpha = GlassMotion.mix(oldButtons, buttonsAlpha, GlassMotion.ease(reveal))
            } else {
                normalAlpha = GlassMotion.mix(oldButtons, buttonsAlpha, GlassMotion.ease(t / 0.27))
            }
            self.applyRail(current, buttons: normalAlpha, editor: fade(oldEditor, editorAlpha), music: fade(oldMusic, musicAlpha))
            if self.fileShelfPanel != nil { self.repositionFileShelfPanel() }
            if t >= 1 {
                tick.invalidate()
                self.railMotion = nil
                self.railMotionTarget = nil
                self.removeRetiredEditor()
                self.layoutWindow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        railMotion = timer
    }

    private func applyRail(_ rect: NSRect, buttons: CGFloat, editor: CGFloat, music: CGFloat) {
        if bar.frame != rect { bar.frame = rect }
        setGlassRadius(bar, radius: min(music > 0 ? 29 : 19, rect.height / 2))
        railButtons.frame = NSRect(x: (rect.width - expandedRailWidth) / 2, y: (rect.height - normalRailHeight) / 2,
                                  width: expandedRailWidth, height: normalRailHeight)
        railButtons.alphaValue = buttons
        railButtons.isHidden = buttons <= 0
        railButtons.acceptsClicks = expanded && !musicRailPresented && composer == nil && buttons >= 0.65
        if musicRail.frame != railContent.bounds {
            musicRail.frame = railContent.bounds
            musicRail.needsLayout = true
        }
        let awakeVisible = keepAwake.session != nil && composer == nil && rect.height >= 13
        keepAwakeIcon.isHidden = !awakeVisible
        if awakeVisible {
            let x = music > 0 && musicExpanded ? 13 : music > 0 ? 5 : (rect.width > 50 ? rect.width - 16 : rect.midX - 5)
            let y = music > 0 && musicExpanded ? max(2, rect.height - MusicRailView.headerHeight + 2) : (rect.height - 10) / 2
            keepAwakeIcon.frame = NSRect(x: x, y: y, width: 10, height: 10)
        }
        musicRail.alphaValue = music
        musicRail.isHidden = music <= 0
        if let view = railEditor {
            let width: CGFloat = 332
            let height = view.preferredHeight
            let editorFrame = NSRect(x: (rect.width - width) / 2, y: (rect.height - height) / 2, width: width, height: height)
            if view.frame != editorFrame { view.frame = editorFrame }
            view.alphaValue = editor
        }
        renderQuotaNotice()
        renderFileShelfEntry()
    }

    private func removeRetiredEditor() {
        if composer == nil {
            railEditor?.removeFromSuperview()
            railEditor = nil
        }
    }

    private func configureFileShelf() {
        root.area = { [weak self] in
            guard let self else { return .zero }
            return self.window.convertFromScreen(self.petBodyRect.insetBy(dx: -12, dy: -8))
        }
        root.hoverChanged = { [weak self] hovering, converting, count in
            guard let self else { return }
            let action = converting ? "转换" : "暂存"
            self.showConversionHint(hovering ? (count > 0 ? "\(action) \(count) 项" : "拖入后\(action)") : nil)
            guard self.receivingShelfDrag != hovering else { return }
            self.receivingShelfDrag = hovering
            if hovering { self.stopWander() }
            self.pet.respondToShelf(approaching: hovering, transferring: self.shelfCopyPending, animate: self.canAnimateFileShelf)
        }
        root.receive = { [weak self] pasteboard, converting in
            guard let self else { return false }
            if converting { return self.receiveConversion(pasteboard) }
            let drop = UUID()
            self.shelfDropID = drop
            var saved = 0
            let accepted = self.fileShelf.receive(pasteboard) { [weak self] count in
                guard let self, self.shelfDropID == drop else { return }
                saved += count
                self.showShelfFeedback("已暂存 \(saved) 项")
            }
            self.shelfCopyPending = accepted
            if !accepted { self.showFileShelf(message: "未能接收拖入文件") }
            return accepted
        }
        taskFileResults = TaskFileResults(owner: window, clear: clearPanel)
        taskFileResults.save = { [weak self] urls, completion in self?.fileShelf.add(urls, completion: completion) }
        taskFileResults.preview = { [weak self] url, parent in
            self?.showFileShelfPreview(ShelfFile(id: UUID(), url: url, added: .distantPast), from: parent)
        }
        taskFileResults.closePreview = { [weak self] in
            guard let self, self.fileShelfPreviewOwner === self.taskFileResults.listPanel else { return }
            self.closeFileShelfPreview()
        }
        let hintBody = NSView()
        conversionHintLabel.alignment = .center
        conversionHintLabel.font = .systemFont(ofSize: 11, weight: .medium)
        conversionHintLabel.frame = NSRect(x: 0, y: 4, width: 102, height: 16)
        hintBody.addSubview(conversionHintLabel)
        conversionHint = makeGlass(content: hintBody, radius: 11, clear: clearPanel, textSurface: true, tintStrength: 0)
        conversionHint.alphaValue = 0
        conversionHint.isHidden = true
        root.addSubview(conversionHint)

        let content = NSView()
        fileShelfEntryIcon.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        fileShelfEntryIcon.contentTintColor = .labelColor
        content.addSubview(fileShelfEntryIcon)
        fileShelfEntryGlass = makeGlass(content: content, radius: 12, clear: clearPanel,
                                       textSurface: true, tintStrength: 0, interactiveEffect: false)
        fileShelfSeedGlass = makeGlass(content: NSView(), radius: 10, clear: clearPanel,
                                      textSurface: true, tintStrength: 0, interactiveEffect: false)
        fileShelfNeckGlass = makeGlass(content: NSView(), radius: 3, clear: clearPanel,
                                      textSurface: true, tintStrength: 0, interactiveEffect: false)
        for view in [fileShelfNeckGlass!, fileShelfSeedGlass!, fileShelfEntryGlass!] {
            view.isHidden = true
            if #available(macOS 26.0, *), let group = railGlassContainer as? QuotaGlassRail {
                group.surfaces.addSubview(view)
            } else {
                root.addSubview(view)
            }
        }
        fileShelfButton = NSButton(title: "", target: self, action: #selector(toggleFileShelf))
        fileShelfButton.isBordered = false
        fileShelfButton.isHidden = true
        fileShelfButton.setAccessibilityLabel("文件中转")
        root.addSubview(fileShelfButton)
        fileShelfHover.isHidden = true
        root.addSubview(fileShelfHover)
        fileShelfHover.entered = { [weak self] in
            self?.checkShelfDockHover()
            self?.scheduleFileShelfOpen()
        }
        fileShelfHover.exited = { [weak self] in
            if self?.shelfHoverDismissedArea?.contains(NSEvent.mouseLocation) == false { self?.shelfHoverDismissedArea = nil }
            self?.scheduleFileShelfClose()
            self?.scheduleShelfDockCheck()
            self?.scheduleCollapse()
        }
        fileShelf.didChange = { [weak self] imported in self?.fileShelfChanged(imported: imported) }
        fileShelf.didImport = { [weak self] _ in
            guard let self else { return }
            self.shelfCopyPending = false
            self.pet.respondToShelf(approaching: false, delivered: true, animate: self.canAnimateFileShelf)
        }
        fileShelf.didFail = { [weak self] message in
            guard let self else { return }
            self.shelfCopyPending = false
            self.pet.respondToShelf(approaching: false, animate: self.canAnimateFileShelf)
            self.showFileShelf(message: message)
        }
        scheduleShelfDwellExpiry()
        fileShelf.load()
    }

    private func fileShelfChanged(imported: Bool = false) {
        if imported {
            fileShelfRecentUntil = Date().addingTimeInterval(FileShelfPlacement.receiptVisibilityDuration)
            UserDefaults.standard.set(fileShelfRecentUntil, forKey: Self.shelfDwellKey)
            scheduleShelfDwellExpiry()
        }
        let hasEntry = !fileShelf.files.isEmpty || fileShelf.undoCount > 0
        if fileShelfPreviewOwner === fileShelfPanel, let previewID = fileShelfPreviewID,
           !fileShelf.files.contains(where: { $0.id == previewID }) {
            closeFileShelfPreview()
        }
        if let list = fileShelfList, list.message == nil {
            if hasEntry {
                list.update(files: fileShelf.files, undoCount: fileShelf.undoCount,
                            preserveVisibleRows: fileShelfPinnedFrame != nil || fileShelfPreviewOwner === fileShelfPanel)
                repositionFileShelfPanel(animateResize: true)
            } else {
                shelfEntryWaitingForPanel = true
                closeFileShelf { [weak self] in
                    guard let self else { return }
                    self.shelfEntryWaitingForPanel = false
                    self.fileShelfChanged()
                }
                return
            }
        }
        if !hasEntry && shelfEntryWaitingForPanel { return }
        updateFileShelfEntry(imported: imported)
    }

    private func scheduleShelfDwellExpiry() {
        fileShelfDwellTimer?.invalidate()
        guard fileShelfRecentUntil > Date() else { fileShelfDwellTimer = nil; return }
        let timer = Timer(fire: fileShelfRecentUntil, interval: 0, repeats: false) { [weak self] _ in
            self?.fileShelfDwellTimer = nil
            self?.updateFileShelfEntry()
        }
        timer.tolerance = 1
        fileShelfDwellTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func checkShelfDockHover() {
        fileShelfDockTimer?.invalidate()
        fileShelfDockTimer = nil
        updateFileShelfEntry()
    }

    private func scheduleShelfDockCheck() {
        guard fileShelfTarget == 1, Date() >= fileShelfRecentUntil else { return }
        fileShelfDockTimer?.invalidate()
        let timer = Timer(timeInterval: 0.30, repeats: false) { [weak self] _ in self?.checkShelfDockHover() }
        fileShelfDockTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateFileShelfEntry(imported: Bool = false) {
        guard !shelfEntryWaitingForPanel else { return }
        let visible = FileShelfPlacement.showsEntry(hasFiles: !fileShelf.files.isEmpty, canUndo: fileShelf.undoCount > 0,
            recentUntil: fileShelfRecentUntil, now: Date(), pointerNearby: isPointerNearShelfDock, listOpen: fileShelfPanel != nil)
        let target: CGFloat = visible ? 1 : 0
        guard fileShelfMotion == nil ? fileShelfProgress != target : fileShelfTarget != target else { return }
        fileShelfMotion?.invalidate()
        fileShelfMotion = nil
        fileShelfTarget = target
        fileShelfIsSeparating = imported && target == 1 && fileShelfProgress == 0 && !pet.reduceMotion
        if pet.reduceMotion || !controls || composer != nil {
            fileShelfProgress = target
            layoutWindow()
            return
        }
        let start = fileShelfProgress
        let epoch = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tick in
            guard let self else { tick.invalidate(); return }
            let duration: TimeInterval = self.fileShelfIsSeparating ? 0.60 : max(0.09, 0.25 * abs(target - start))
            let t = self.pet.reduceMotion ? 1 : min(1, (ProcessInfo.processInfo.systemUptime - epoch) / duration)
            self.fileShelfProgress = start + (target - start) * (t * t * (3 - 2 * t))
            self.renderFileShelfEntry()
            if t >= 1 {
                tick.invalidate()
                self.fileShelfMotion = nil
                self.layoutWindow()
            }
        }
        fileShelfMotion = timer
        layoutWindow()
        RunLoop.main.add(timer, forMode: .common)
    }

    private func renderFileShelfEntry() {
        guard let glass = fileShelfEntryGlass else { return }
        guard let destination = fileShelfDestination, fileShelfProgress > 0, !bar.isHidden else {
            fileShelfPresentedFrame = nil
            glass.isHidden = true
            fileShelfSeedGlass.isHidden = true
            fileShelfNeckGlass.isHidden = true
            fileShelfButton.isHidden = true
            fileShelfHover.isHidden = true
            updateRailGlassSpacing()
            return
        }
        let progress = fileShelfProgress
        let displacement = destination.right ? bar.frame.maxX - fileShelfReferenceRail.maxX
                                             : bar.frame.minX - fileShelfReferenceRail.minX
        let presented = destination.frame.offsetBy(dx: displacement, dy: bar.frame.midY - fileShelfReferenceRail.midY)
        let frame = pet.reduceMotion ? presented : FileShelfPlacement.entryFrame(progress: progress, rail: bar.frame,
                        destination: presented, right: destination.right)
        fileShelfPresentedFrame = frame
        glass.isHidden = false
        glass.frame = frame
        glass.alphaValue = fileShelfIsSeparating ? min(1, progress * 2) : progress
        setGlassRadius(glass, radius: frame.width / 2)
        if fileShelfIsSeparating, let link = FileShelfPlacement.connection(progress: progress, rail: bar.frame, drop: frame, right: destination.right) {
            fileShelfSeedGlass.frame = link.seed
            fileShelfNeckGlass.frame = link.neck
            fileShelfSeedGlass.alphaValue = link.opacity
            fileShelfNeckGlass.alphaValue = link.opacity
            setGlassRadius(fileShelfSeedGlass, radius: link.seed.height / 2)
            setGlassRadius(fileShelfNeckGlass, radius: link.neck.height / 2)
            fileShelfSeedGlass.isHidden = false
            fileShelfNeckGlass.isHidden = link.neck.width < 2
        } else {
            fileShelfSeedGlass.isHidden = true
            fileShelfNeckGlass.isHidden = true
        }
        fileShelfEntryIcon.frame = NSRect(x: (frame.width - 14) / 2, y: (frame.height - 14) / 2, width: 14, height: 14)
        fileShelfEntryIcon.alphaValue = GlassMotion.ease((progress - (fileShelfIsSeparating ? 0.50 : 0.27)) / 0.40)
        fileShelfButton.setAccessibilityLabel(fileShelf.files.isEmpty ? "文件中转" : "文件中转，\(fileShelf.files.count) 项")
        fileShelfButton.isHidden = progress < 0.85 || (fileShelf.files.isEmpty && fileShelf.undoCount == 0)
        fileShelfButton.frame = frame
        fileShelfHover.isHidden = fileShelfButton.isHidden
        fileShelfHover.frame = frame.insetBy(dx: -2, dy: -2)
        updateRailGlassSpacing()
    }

    private func updateRailGlassSpacing() {
        if #available(macOS 26.0, *), let group = railGlassContainer as? QuotaGlassRail {
            let quotaMerging = showingLowQuota && quotaNoticeProgress < 0.78
            let shelfMerging = fileShelfIsSeparating && fileShelfDestination != nil && fileShelfProgress > 0 && fileShelfProgress < 0.92
            let spacing: CGFloat = quotaMerging ? 9 : shelfMerging ? 11 : 0
            if group.spacing != spacing { group.spacing = spacing }
        }
    }

    private func scheduleFileShelfOpen() {
        fileShelfCloseTimer?.invalidate()
        fileShelfHoverTimer?.invalidate()
        guard fileShelfPanel == nil, conversionPanel == nil else { return }
        guard shelfHoverDismissedArea?.contains(NSEvent.mouseLocation) != true else { return }
        shelfHoverDismissedArea = nil
        let timer = Timer(timeInterval: 0.17, repeats: false) { [weak self] _ in
            guard let self, self.isPointerOnFileShelf, self.fileShelfPanel == nil, self.conversionPanel == nil,
                  self.shelfHoverDismissedArea == nil, self.showsShelfEntry else { return }
            self.showFileShelf()
        }
        fileShelfHoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func scheduleFileShelfClose() {
        fileShelfHoverTimer?.invalidate()
        fileShelfCloseTimer?.invalidate()
        guard !fileShelfDragging, !shelfDeliveryActive, fileShelfPreviewPanel == nil,
              fileShelfList?.message == nil, fileShelfPanel != nil, !fileShelfClosing else { return }
        let timer = Timer(timeInterval: 0.34, repeats: false) { [weak self] _ in
            guard let self, !self.fileShelfDragging, !self.shelfDeliveryActive, self.fileShelfPreviewPanel == nil,
                  let panel = self.fileShelfPanel else { return }
            let pointer = NSEvent.mouseLocation
            let entry = self.window.convertToScreen(self.fileShelfHover.frame)
            if !entry.contains(pointer), !panel.frame.contains(pointer) { self.closeFileShelf() }
        }
        fileShelfCloseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func toggleFileShelf() {
        if fileShelfPanel != nil && !fileShelfClosing { dismissFileShelfByUser(); return }
        guard showsShelfEntry, conversionPanel == nil else { return }
        shelfHoverDismissedArea = nil
        showFileShelf(focus: true)
    }

    private func dismissFileShelfByUser() {
        let rect = window.convertToScreen(fileShelfHover.frame).insetBy(dx: -4, dy: -4)
        shelfHoverDismissedArea = rect.contains(NSEvent.mouseLocation) ? rect : nil
        closeFileShelf()
    }

    @objc private func stashClipboard() {
        guard !recordingClipboardShortcut else { return }
        guard let item = ClipboardShelfItem.read(.general) else {
            showFileShelf(message: "剪贴板里没有可暂存的文字或图片")
            return
        }
        fileShelf.addClipboardItem(item) { [weak self] file in
            self?.showShelfFeedback("已暂存") { [weak self] in self?.fileShelf.remove(file) }
        }
    }

    @objc private func configureClipboardShortcut() {
        optionsPanel?.close()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "剪贴板暂存快捷键"
            alert.informativeText = "按下新组合键，再点保存。"
            var candidate = self.clipboardHotKey.shortcut ?? ClipboardShelfShortcut.load() ?? .standard
            let display = NSTextField(labelWithString: candidate.display)
            display.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
            display.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
            display.alignment = .center
            alert.accessoryView = display
            alert.addButton(withTitle: "保存")
            alert.addButton(withTitle: "停用")
            alert.addButton(withTitle: "取消")
            self.recordingClipboardShortcut = true
            let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.window === alert.window, !event.modifierFlags.intersection([.control, .command]).isEmpty else {
                    return event
                }
                if let key = ClipboardShelfShortcut.capture(event) {
                    candidate = key
                    display.stringValue = key.display
                }
                return nil
            }
            defer {
                if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
                self.recordingClipboardShortcut = false
            }
            NSApp.activate(ignoringOtherApps: true)
            while true {
                let choice = alert.runModal()
                guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
                let requested: ClipboardShelfShortcut? = choice == .alertFirstButtonReturn ? candidate : nil
                if self.clipboardHotKey.set(requested) {
                    ClipboardShelfShortcut.save(requested)
                    return
                }
                alert.informativeText = "这组键无法注册，请试一个其他组合。"
            }
        }
    }

    private func showFileShelf(message: String? = nil, focus: Bool = false) {
        fileShelfCloseTimer?.invalidate()
        fileShelfMessageTimer?.invalidate()
        fileShelfHoverTimer?.invalidate()
        if fileShelfClosing && !fileShelfCloseCallbacks.isEmpty { return }
        if fileShelfPanel == nil {
            let list = FileShelfListView(frame: .zero)
            list.deliveryBusy = shelfDeliveryActive
            list.makeDrag = { [weak self] file, batch in
                guard let self else { return nil }
                let drag = FileShelfDrag(file: file)
                drag.completed = { [weak self] in self?.fileShelf.take($0, batch: batch) }
                return drag
            }
            list.dragTracking = { [weak self] dragging in
                self?.fileShelfDragging = dragging
                if !dragging { self?.scheduleFileShelfClose() }
            }
            list.remove = { [weak self] in self?.fileShelf.remove($0) }
            list.sizeChanged = { [weak self] in self?.repositionFileShelfPanel(animateResize: true) }
            list.undo = { [weak self] in self?.fileShelf.undoTake() }
            list.dismiss = { [weak self] in self?.dismissFileShelfByUser() }
            list.deliver = { [weak self] action, files, anchor in self?.deliverShelfFiles(action, files: files, anchor: anchor) }
            list.preview = { [weak self] in self?.showFileShelfPreview($0) }
            list.selectionChanged = { [weak self] file in
                guard let self, self.fileShelfPreviewPanel != nil, self.fileShelfPreviewOwner === self.fileShelfPanel,
                      let file else { return }
                self.showFileShelfPreview(file)
            }
            list.menuTracking = { [weak self] tracking in
                self?.fileShelfDragging = tracking
                if !tracking { self?.scheduleFileShelfClose() }
            }
            let body = NSView()
            body.addSubview(list)
            let surface = makeGlass(content: body, radius: 16, clear: clearPanel, textSurface: true,
                                    tintStrength: 0, interactiveEffect: false)
            let content = NSView()
            surface.autoresizingMask = [.width, .height]
            content.addSubview(surface)
            let hover = MusicRailHoverRegion()
            hover.autoresizingMask = [.width, .height]
            hover.entered = { [weak self] in
                guard let self else { return }
                self.fileShelfPinnedFrame = self.fileShelfPanel?.frame
                self.fileShelfCloseTimer?.invalidate()
            }
            hover.exited = { [weak self] in
                self?.fileShelfPinnedFrame = nil
                self?.scheduleFileShelfClose()
            }
            content.addSubview(hover)
            let panel = FloatingGlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                           backing: .buffered, defer: false)
            panel.keyAllowed = true
            panel.onCancel = { [weak self] in
                guard let self else { return }
                if self.fileShelfPreviewPanel != nil { self.closeFileShelfPreview() }
                else { self.dismissFileShelfByUser() }
            }
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.hasShadow = false
            panel.level = window.level
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.contentView = content
            panel.filePanelMotion = AnchoredFilePanelMotion(panel: panel, surface: surface, body: list, keepsBodySize: true) { [weak self] in
                self?.fileShelfAnchorOnScreen()
            }
            fileShelfPanel = panel
            fileShelfList = list
        }
        guard let panel = fileShelfPanel, let list = fileShelfList else { return }
        let reversing = fileShelfClosing
        fileShelfClosing = false
        list.update(files: fileShelf.files, undoCount: fileShelf.undoCount, message: message)
        repositionFileShelfPanel()
        if reversing || !panel.isVisible {
            revealFilePanel(panel, from: window, reduceMotion: pet.reduceMotion) { [weak self, weak panel] in
                guard let self, let panel, self.fileShelfPanel === panel, !self.fileShelfClosing else { return }
                if focus { panel.makeKey(); self.fileShelfList?.focusFileList() }
            }
            monitorFileShelfOutsideClicks()
        } else if focus {
            panel.makeKey()
            list.focusFileList()
        }
        if message != nil {
            let timer = Timer(timeInterval: 2.2, repeats: false) { [weak self] _ in self?.closeFileShelf() }
            fileShelfMessageTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func fileShelfAnchorOnScreen() -> NSRect {
        window.convertToScreen(fileShelfPresentedFrame ?? fileShelfDestination?.frame ?? bar.frame)
    }

    private func deliverShelfFiles(_ action: ShelfDelivery.Action, files: [ShelfFile], anchor: NSView) {
        guard !shelfDeliveryActive, let panel = fileShelfPanel, anchor.window === panel else { return }
        shelfDeliveryActive = true
        fileShelfList?.deliveryBusy = true
        fileShelfCloseTimer?.invalidate()
        if action == .airDrop {
            let urls = files.map(\.url)
            guard !urls.isEmpty, urls.allSatisfy(FileShelfStorage.isFile) else { finishShelfDelivery("文件已不可用"); return }
            guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
                finishShelfDelivery("隔空投送暂不可用")
                return
            }
            service.delegate = self
            shelfAirDropService = service
            service.perform(withItems: urls)
            return
        }
        if action == .share {
            let urls = files.map(\.url).filter(FileShelfStorage.isFile)
            guard !urls.isEmpty else { finishShelfDelivery("文件已不可用"); return }
            let picker = NSSharingServicePicker(items: urls)
            picker.delegate = self
            shelfSharingPicker = picker
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            return
        }
        if action == .zip {
            let dialog = NSSavePanel()
            dialog.title = "打包暂存文件"
            dialog.allowedContentTypes = [.zip]
            dialog.nameFieldStringValue = files.count == 1 ? "\((files[0].name as NSString).deletingPathExtension).zip" : "暂存文件.zip"
            panel.makeKey()
            dialog.beginSheetModal(for: panel) { [weak self] response in
                guard let self else { return }
                guard response == .OK, let destination = dialog.url else { self.finishShelfDelivery(); return }
                let replacing = FileManager.default.fileExists(atPath: destination.path)
                ShelfDelivery.worker.async { [weak self] in
                    let message: String
                    do { try ShelfDelivery.zip(files, to: destination, replacing: replacing); message = "已存为 ZIP" }
                    catch { message = "未能生成 ZIP" }
                    DispatchQueue.main.async { [weak self] in self?.finishShelfDelivery(message) }
                }
            }
            return
        }
        ShelfDelivery.worker.async { [weak self] in
            let count = (try? FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true))
                .flatMap { try? ShelfDelivery.copy(files, to: $0) } ?? 0
            DispatchQueue.main.async { [weak self] in
                let message = count == files.count ? "已复制 \(count) 项到下载"
                    : (count > 0 ? "已复制 \(count)/\(files.count) 项到下载" : "未能复制到下载")
                self?.finishShelfDelivery(message)
            }
        }
    }

    private func finishShelfDelivery(_ message: String? = nil) {
        shelfDeliveryActive = false
        fileShelfList?.deliveryBusy = false
        if let message { showShelfFeedback(message) }
        scheduleFileShelfClose()
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard sharingServicePicker === shelfSharingPicker else { return }
        shelfSharingPicker = nil
        finishShelfDelivery()
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        guard sharingService === shelfAirDropService else { return }
        shelfAirDropService = nil
        finishShelfDelivery("隔空投送完成")
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        guard sharingService === shelfAirDropService else { return }
        shelfAirDropService = nil
        finishShelfDelivery((error as? CocoaError)?.code == .userCancelled ? nil : "隔空投送未成功")
    }

    private func repositionFileShelfPanel(animateResize: Bool = false) {
        guard !fileShelfClosing, let panel = fileShelfPanel, let list = fileShelfList, let visible = petScreen?.visibleFrame else { return }
        guard showsShelfEntry || list.message != nil else { closeFileShelf(); return }
        let entry = fileShelfAnchorOnScreen()
        let inset = size * (pet.character == .jiyingying ? 0.26 : 0.17)
        var target = FileShelfPlacement.list(size: list.size, entry: entry, pet: petBodyRect.insetBy(dx: inset, dy: 0),
                                             right: fileShelfDestination?.right ?? false, visible: visible)
        if let pinned = fileShelfPinnedFrame, !pet.dragging, visible.contains(pinned) {
            target.origin.x = min(max(visible.minX + 6, pinned.minX), visible.maxX - target.width - 6)
            target.origin.y = min(max(visible.minY + 6, pinned.maxY - target.height), visible.maxY - target.height - 6)
            fileShelfPinnedFrame = target
        } else { fileShelfPinnedFrame = nil }
        if fileShelfResizeTarget == target { return }
        if panel.frame != target {
            if animateResize && panel.isVisible && !panel.ignoresMouseEvents && !pet.reduceMotion && target.size != panel.frame.size {
                fileShelfResizeTarget = target
                NSAnimationContext.runAnimationGroup {
                    $0.duration = 0.19
                    $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    panel.animator().setFrame(target, display: true)
                } completionHandler: { [weak self] in
                    if self?.fileShelfResizeTarget == target { self?.fileShelfResizeTarget = nil }
                }
            } else {
                fileShelfResizeTarget = nil
                panel.setFrame(target, display: true)
            }
        }
        repositionFileShelfPreview()
    }

    private func closeFileShelf(completion: (() -> Void)? = nil) {
        guard let panel = fileShelfPanel else { completion?(); return }
        if let completion { fileShelfCloseCallbacks.append(completion) }
        guard !fileShelfClosing else { return }
        fileShelfClosing = true
        if fileShelfPreviewOwner === fileShelfPanel { closeFileShelfPreview() }
        fileShelfHoverTimer?.invalidate()
        fileShelfCloseTimer?.invalidate()
        fileShelfMessageTimer?.invalidate()
        fileShelfPinnedFrame = nil
        fileShelfResizeTarget = nil
        shelfClickMonitors.forEach(NSEvent.removeMonitor)
        shelfClickMonitors.removeAll()
        dismissFilePanel(panel, reduceMotion: pet.reduceMotion) { [weak self, weak panel] in
            guard let self, let panel, self.fileShelfPanel === panel else { return }
            self.fileShelfPanel = nil
            self.fileShelfList = nil
            self.fileShelfClosing = false
            let callbacks = self.fileShelfCloseCallbacks
            self.fileShelfCloseCallbacks.removeAll()
            callbacks.forEach { $0() }
            self.scheduleShelfDockCheck()
        }
    }

    private func monitorFileShelfOutsideClicks() {
        guard shelfClickMonitors.isEmpty else { return }
        let types: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: types, handler: { [weak self] event in
            self?.dismissShelfOutsideClick(in: event.window)
            return event
        }) { shelfClickMonitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: types, handler: { [weak self] _ in
            self?.dismissShelfOutsideClick(in: nil)
        }) { shelfClickMonitors.append(global) }
    }

    private func dismissShelfOutsideClick(in source: NSWindow?) {
        guard let panel = fileShelfPanel, !fileShelfClosing, !fileShelfDragging, !shelfDeliveryActive,
              source !== panel, source?.parent !== panel, !isPointerOnFileShelf,
              !panel.frame.contains(NSEvent.mouseLocation), fileShelfPreviewPanel?.frame.contains(NSEvent.mouseLocation) != true else { return }
        closeFileShelf()
    }

    private func showFileShelfPreview(_ file: ShelfFile, from parent: NSWindow? = nil) {
        guard let shelf = parent ?? fileShelfPanel else { return }
        fileShelfCloseTimer?.invalidate()
        if fileShelfPreviewOwner !== shelf { closeFileShelfPreview() }
        fileShelfPreviewID = file.id
        if fileShelfPreviewPanel == nil {
            let preview = FileShelfQuickPreview(frame: .zero)
            preview.close = { [weak self] in self?.closeFileShelfPreview() }
            let body = NSView()
            body.addSubview(preview)
            let surface = makeGlass(content: body, radius: 16, clear: clearPanel, textSurface: true, tintStrength: 0, interactiveEffect: false)
            let host = NSView()
            surface.autoresizingMask = [.width, .height]
            host.addSubview(surface)
            let panel = makeFilePanel(parent: shelf, content: host) { [weak self] in self?.closeFileShelfPreview() }
            panel.filePanelMotion = AnchoredFilePanelMotion(panel: panel, surface: surface, body: preview, keepsBodySize: true) { [weak self, weak shelf] in
                if let self, shelf === self.fileShelfPanel, let id = self.fileShelfPreviewID,
                   let row = self.fileShelfList?.previewAnchor(for: id) { return row }
                return shelf?.frame
            }
            if parent == nil {
                panel.onPreviewKey = { [weak self] event in
                    guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
                    if event.keyCode == 49 { self?.closeFileShelfPreview(); return true }
                    guard [123, 124, 125, 126].contains(event.keyCode) else { return false }
                    if let self, let id = self.fileShelfPreviewID,
                       let file = self.fileShelfList?.previewNeighbor(of: id,
                           direction: [123, 126].contains(event.keyCode) ? -1 : 1) {
                        self.showFileShelfPreview(file)
                    }
                    return true
                }
            }
            fileShelfPreview = preview
            fileShelfPreviewPanel = panel
            fileShelfPreviewOwner = shelf
            repositionFileShelfPreview()
            revealFilePanel(panel, from: shelf, reduceMotion: pet.reduceMotion) { [weak self, weak panel] in
                guard parent == nil, let self, let panel, self.fileShelfPreviewPanel === panel else { return }
                panel.makeKey()
            }
        }
        fileShelfPreview?.show(file)
    }

    private func repositionFileShelfPreview() {
        guard let shelf = fileShelfPreviewOwner, let panel = fileShelfPreviewPanel, let screen = petScreen else { return }
        let frame = PetPlacement.frame(size: NSSize(width: 394, height: 350), pet: shelf.frame, visible: screen.visibleFrame)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    private func closeFileShelfPreview() {
        guard let panel = fileShelfPreviewPanel else { return }
        let returnKeyboard = panel.isKeyWindow && fileShelfPreviewOwner === fileShelfPanel
        dismissFilePanel(panel, reduceMotion: pet.reduceMotion) { [weak self] in
            guard let self, self.fileShelfPreviewPanel == nil, !self.fileShelfClosing else { return }
            if returnKeyboard {
                self.fileShelfPanel?.makeKey()
                self.fileShelfList?.focusFileList()
            }
            self.scheduleFileShelfClose()
        }
        fileShelfPreviewPanel = nil
        fileShelfPreview = nil
        fileShelfPreviewID = nil
        fileShelfPreviewOwner = nil
    }

    private func positionTaskFileResults() {
        guard let overlay = taskFileResults, let headGlass, let screen = petScreen else { return }
        overlay.position(card: window.convertToScreen(headGlass.frame), visible: screen.visibleFrame,
                         blocked: reviewPanel != nil || hasPendingReview || chatBubble != nil || keepsTaskStack,
                         connected: completionCard && !headGlass.isHidden)
        if fileShelfPreviewOwner === overlay.listPanel { repositionFileShelfPreview() }
    }

    private func positionConversionHint() {
        guard let conversionHint, !conversionHint.isHidden else { return }
        let body = window.convertFromScreen(petBodyRect)
        let x = min(max(2, body.midX - 51), max(2, root.bounds.width - 104))
        let y = min(max(2, body.minY - 24), max(2, root.bounds.height - 24))
        conversionHint.frame = NSRect(x: x, y: y, width: 102, height: 22)
    }

    private func showConversionHint(_ text: String?) {
        let show = text != nil
        if let text {
            conversionHintLabel.stringValue = text
            conversionHint.isHidden = false
            positionConversionHint()
        }
        let hint = conversionHint!
        NSAnimationContext.runAnimationGroup {
            $0.duration = pet.reduceMotion ? 0.08 : 0.15
            hint.animator().alphaValue = show ? 1 : 0
        } completionHandler: {
            if !show && hint.alphaValue == 0 { hint.isHidden = true }
        }
    }

    private func showShelfFeedback(_ message: String, undo: (() -> Void)? = nil) {
        guard let screen = petScreen else { return }
        if undo == nil, let feedback = shelfFeedback, let label = feedback.label {
            feedback.timer.invalidate()
            if label.stringValue != message {
                label.stringValue = message
                if !pet.reduceMotion {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.14
                    label.layer?.add(fade, forKey: "receiptCount")
                }
            }
            let width = min(190, max(78, ceil(label.intrinsicContentSize.width) + 24))
            let frame = shelfFeedbackFrame(on: screen, width: width)
            if feedback.panel.frame != frame { feedback.panel.setFrame(frame, display: true) }
            label.frame.size.width = width - 20
            scheduleShelfFeedbackDismiss(panel: feedback.panel, label: label, after: 1.5)
            return
        }
        closeShelfFeedback()
        let content = NSView()
        let label = NSTextField(labelWithString: message)
        label.wantsLayer = true
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.alignment = undo == nil ? .center : .left
        let width = undo == nil ? min(190, max(78, ceil(label.intrinsicContentSize.width) + 24)) : 102
        label.frame = NSRect(x: 10, y: 5, width: undo == nil ? width - 20 : 49, height: 15)
        content.addSubview(label)
        if let undo {
            let button = ShelfFeedbackButton(title: "撤销", target: nil, action: nil)
            button.perform = { [weak self] in
                self?.closeShelfFeedback()
                undo()
            }
            button.frame = NSRect(x: 58, y: 2, width: 39, height: 22)
            content.addSubview(button)
        }
        let panel = makeFilePanel(parent: window, content: makeGlass(content: content, radius: 13, clear: clearPanel,
                                 textSurface: true, tintStrength: 0, interactiveEffect: false)) {}
        panel.keyAllowed = false
        panel.setFrame(shelfFeedbackFrame(on: screen, width: width), display: true)
        revealFilePanel(panel, from: window, reduceMotion: pet.reduceMotion)
        panel.ignoresMouseEvents = undo == nil
        scheduleShelfFeedbackDismiss(panel: panel, label: undo == nil ? label : nil, after: undo == nil ? 1.5 : 5)
    }

    private func shelfFeedbackFrame(on screen: NSScreen, width: CGFloat) -> NSRect {
        let body = petBodyRect
        let visible = screen.visibleFrame.insetBy(dx: 4, dy: 4)
        return NSRect(x: min(max(visible.minX, body.midX - width / 2), visible.maxX - width),
                      y: min(max(visible.minY, body.minY - 27), visible.maxY - 26), width: width, height: 26)
    }

    private func scheduleShelfFeedbackDismiss(panel: FloatingGlassPanel, label: NSTextField?, after delay: TimeInterval) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.closeShelfFeedback() }
        shelfFeedback = (panel, label, timer)
        RunLoop.main.add(timer, forMode: .common)
    }

    private func closeShelfFeedback() {
        guard let feedback = shelfFeedback else { return }
        shelfFeedback = nil
        feedback.timer.invalidate()
        dismissFilePanel(feedback.panel, reduceMotion: pet.reduceMotion)
    }

    private func receiveConversion(_ pasteboard: NSPasteboard) -> Bool {
        guard !conversionPending, conversionPanel == nil else {
            conversionPanel?.orderFrontRegardless()
            return false
        }
        let accepted = ShelfConversionReceiver.receive(pasteboard) { [weak self] input in
            guard let self else { return }
            self.conversionPending = false
            self.shelfCopyPending = false
            self.pet.respondToShelf(approaching: false, animate: self.canAnimateFileShelf)
            guard !input.files.isEmpty else {
                self.showFileShelf(message: "未能接收转换文件")
                return
            }
            self.showConversion(input)
        }
        if accepted { shelfCopyPending = true; conversionPending = true }
        else { showFileShelf(message: "未能接收转换文件") }
        return accepted
    }

    private func showConversion(_ input: ShelfConversionInput) {
        if fileShelfPanel != nil {
            conversionPending = true
            closeFileShelf { [weak self] in
                guard let self else { return }
                self.conversionPending = false
                guard self.conversionPanel == nil else { return }
                self.showConversion(input)
            }
            return
        }
        let content = ShelfConversionView(input)
        content.close = { [weak self] in self?.closeConversion() }
        content.sizeChanged = { [weak self] in self?.repositionConversionPanel(animated: true) }
        content.importFiles = { [weak self] urls, completion in self?.fileShelf.add(urls, completion: completion) }
        content.finished = { [weak self, weak content] _ in
            guard let self, self.conversionView === content else { return }
            self.closeConversion { [weak self] in self?.showFileShelf() }
        }
        let body = NSView()
        body.addSubview(content)
        let surface = makeGlass(content: body, radius: 16, clear: clearPanel, textSurface: true, tintStrength: 0, interactiveEffect: false)
        let host = NSView()
        surface.autoresizingMask = [.width, .height]
        host.addSubview(surface)
        let hover = MusicRailHoverRegion()
        hover.autoresizingMask = [.width, .height]
        host.addSubview(hover)
        let panel = makeFilePanel(parent: window, content: host) { [weak self] in self?.closeConversion() }
        panel.filePanelMotion = AnchoredFilePanelMotion(panel: panel, surface: surface, body: content, keepsBodySize: true) { [weak self] in
            self?.fileShelfAnchorOnScreen()
        }
        hover.entered = { [weak self, weak panel] in self?.conversionPinnedOrigin = panel?.frame.origin }
        hover.exited = { [weak self] in self?.conversionPinnedOrigin = nil }
        conversionView = content
        conversionPanel = panel
        repositionConversionPanel()
        revealFilePanel(panel, from: window, reduceMotion: pet.reduceMotion)
    }

    private func repositionConversionPanel(animated: Bool = false) {
        guard let panel = conversionPanel, let content = conversionView, let screen = petScreen else { return }
        let visible = screen.visibleFrame
        let body = petBodyRect
        let capsule = bar.isHidden ? NSRect(x: body.midX, y: body.minY, width: 1, height: 1) : window.convertToScreen(bar.frame)
        let anchor = FileShelfPlacement.entry(beside: capsule, visible: visible)
        let entry = fileShelfDestination.map { window.convertToScreen($0.frame) } ?? anchor.frame
        let right = fileShelfDestination?.right ?? anchor.right
        var target = FileShelfPlacement.list(size: content.preferredSize, entry: entry, pet: body, right: right, visible: visible)
        if let pin = conversionPinnedOrigin, !pet.dragging, visible.contains(pin) {
            target.origin.x = min(max(visible.minX + 6, pin.x), visible.maxX - target.width - 6)
            target.origin.y = min(max(visible.minY + 6, pin.y), visible.maxY - target.height - 6)
            conversionPinnedOrigin = target.origin
        } else { conversionPinnedOrigin = nil }
        guard panel.frame != target else { return }
        if animated, panel.isVisible, !pet.reduceMotion {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.20
                $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        } else { panel.setFrame(target, display: true) }
    }

    private func closeConversion(completion: (() -> Void)? = nil) {
        guard let panel = conversionPanel else { completion?(); return }
        conversionPanel = nil
        conversionPinnedOrigin = nil
        conversionView = nil
        dismissFilePanel(panel, reduceMotion: pet.reduceMotion, completion: completion)
    }

    private func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        expanded = value
        if composer == nil && !musicRailPresented { layoutWindow(animateRail: true) }
    }

    private func scheduleCollapse() {
        collapseTimer?.invalidate()
        guard expanded else { return }
        let timer = Timer(timeInterval: 0.42, repeats: false) { [weak self] _ in
            guard let self, self.composer == nil,
                  !self.isPointerOnFileShelf,
                  !self.normalRailHover.frame.contains(self.window.convertPoint(fromScreen: NSEvent.mouseLocation)) else { return }
            self.setExpanded(false)
        }
        RunLoop.main.add(timer, forMode: .common)
        collapseTimer = timer
    }

    @objc private func expandControls() {
        if musicRailPresented { expandMusicRail(); return }
        holdCollapsedUntilExit = false
        collapseTimer?.invalidate()
        setExpanded(true)
    }

    private func railButtonFrame(index: Int) -> NSRect {
        NSRect(x: 5 + 28 * index, y: 2, width: 28, height: 24)
    }

    private var compactMusicWidth: CGFloat {
        (showingLowQuota ? 62 : PetPlacement.compactMusicWidth) + (keepAwake.session == nil ? 0 : 16)
    }

    private func buildBar(in root: NSView) {
        railContent = NSView()
        railContent.wantsLayer = true
        railContent.layer?.masksToBounds = true
        let buttons = RailButtons(frame: NSRect(x: 0, y: 0, width: expandedRailWidth, height: normalRailHeight))
        railButtons = buttons
        railContent.addSubview(buttons)
        musicRail.isHidden = true
        musicRail.alphaValue = 0
        railContent.addSubview(musicRail)
        musicHover.isHidden = true
        root.addSubview(musicHover)
        normalRailHover.isHidden = true
        root.addSubview(normalRailHover)
        normalRailHover.entered = { [weak self] in
            guard let self else { return }
            if !self.holdCollapsedUntilExit, !self.isPointerOnFileShelf {
                self.collapseTimer?.invalidate()
                self.setExpanded(true)
            }
            self.checkShelfDockHover()
        }
        normalRailHover.exited = { [weak self] in
            self?.holdCollapsedUntilExit = false
            self?.scheduleCollapse()
            self?.scheduleShelfDockCheck()
        }
        musicHover.entered = { [weak self] in
            self?.expandMusicRail()
            self?.checkShelfDockHover()
        }
        musicHover.exited = { [weak self] in
            self?.scheduleMusicCollapse()
            self?.scheduleShelfDockCheck()
        }
        musicRail.hoverGeometryChanged = { [weak self] in self?.scheduleMusicCollapse() }
        musicRail.queueViewportChanged = { [weak self] in self?.scheduleMusicArtwork() }
        musicRail.toggleQueue = { [weak self] in self?.toggleMusicQueue() }
        musicRail.openNativeQueue = { [weak self] in
            guard let self else { return }
            if self.musicQueueSnapshot == .permissionRequired { self.musicQueueReader.showAccessibilitySettings() }
            else { self.musicQueueReader.showInMusic() }
        }
        musicRail.perform = { [weak self] in self?.musicMonitor.perform($0) }
        bar = makeGlass(content: railContent, radius: 14, clear: clearPanel, textSurface: true,
                        tintStrength: 0, interactiveEffect: false)
        if #available(macOS 26.0, *) {
            let group = QuotaGlassRail(bar: bar)
            group.frame = root.bounds
            railGlassContainer = group
            root.addSubview(group)
        } else {
            root.addSubview(bar)
        }
        quotaNoticeOverlay = QuotaNoticeOverlay(clear: clearPanel)
        railContent.addSubview(quotaNoticeOverlay.railRing, positioned: .above, relativeTo: nil)
        keepAwakeIcon.image = GlassMetrics.symbol("moon.fill", label: "保持唤醒", size: 10)
        keepAwakeIcon.contentTintColor = .labelColor
        keepAwakeIcon.imageScaling = .scaleProportionallyDown
        keepAwakeIcon.isHidden = true
        keepAwakeIcon.toolTip = "正在保持 Mac 唤醒"
        railContent.addSubview(keepAwakeIcon, positioned: .above, relativeTo: nil)
        railHandle = NSButton(title: "", target: self, action: #selector(expandControls))
        railHandle.isBordered = false
        railHandle.setAccessibilityLabel("展开桌宠控制栏")
        railHandle.toolTip = "展开桌宠控制栏"
        root.addSubview(railHandle)
        func icon(_ symbol: String, _ label: String, _ action: Selector, _ index: Int) -> NSButton {
            let image = GlassMetrics.symbol(symbol, label: label, size: symbol == "bell" ? 13 : 14)
            let button = NSButton(image: image ?? NSImage(), target: self, action: action)
            button.isBordered = false
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.frame = railButtonFrame(index: index)
            buttons.addSubview(button)
            return button
        }
        pencil = icon("square.and.pencil", "快捷输入", #selector(showDraft), 0)
        quotaButton = QuotaButton(frame: railButtonFrame(index: 1))
        quotaButton.target = self
        quotaButton.action = #selector(cycleQuotaDisplay)
        quotaButton.setAccessibilityHelp("点击切换额度来源，右键刷新额度。")
        let quotaMenu = NSMenu()
        let refresh = quotaMenu.addItem(withTitle: "刷新当前额度", action: #selector(refreshQuota), keyEquivalent: "")
        refresh.target = self
        quotaButton.menu = quotaMenu
        quotaButton.onHover = { [weak self] in
            guard let self else { return }
            self.refreshVisibleQuotas()
        }
        buttons.addSubview(quotaButton)
        bell = icon("bell", "Codex 活动", #selector(showActivity), 2)
        updateButton = icon("arrow.down.circle", "下载新版", #selector(downloadUpdate), 3)
        updateButton.isHidden = true
    }

    private func musicPlaybackChanged() {
        let playback = musicMonitor.playback
        let hadMusic = musicTrackID != nil
        let oldTrack = musicTrackID
        let oldSource = musicSourceID
        let leaving = hadMusic && playback == nil
        musicTrackID = playback?.trackID
        musicSourceID = playback?.playlistID
        if oldTrack != musicTrackID, let id = musicTrackID { musicMissingArtwork.remove(id) }
        if !hadMusic && playback != nil {
            let mouse = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            musicExpanded = musicRailPresented && !isPointerOnFileShelf && (expanded || normalRailHover.frame.contains(mouse))
            expanded = false
        }
        if oldSource != musicSourceID { musicSourceTracks = []; musicSourceLookupID = nil }
        if leaving {
            musicExpanded = false
            closeMusicQueue()
            musicArtworkTimer?.invalidate()
            musicArtworkTimer = nil
            musicCollapseTimer?.invalidate()
            musicArtwork.removeAllObjects()
            musicMissingArtwork.removeAll()
        }
        musicRail.updatePlayback(playback) { [weak self] id in
            self?.musicArtwork.object(forKey: id as NSString)
        }
        if leaving || (!hadMusic && playback != nil) || oldSource != musicSourceID {
            layoutWindow(animateRail: true)
            if !hadMusic, musicExpanded,
               !musicGeometry.contains(window.convertPoint(fromScreen: NSEvent.mouseLocation)) {
                scheduleMusicCollapse()
            }
        }
        if musicExpanded && musicRailPresented {
            if oldTrack != musicTrackID || oldSource != musicSourceID { refreshMusicQueue() }
            if oldTrack != musicTrackID { scheduleMusicArtwork() }
        }
    }

    private func expandMusicRail() {
        guard musicRailPresented, !pet.dragging, !isPointerOnFileShelf else { return }
        musicCollapseTimer?.invalidate()
        guard !musicExpanded else { return }
        musicExpanded = true
        layoutWindow(animateRail: true)
        scheduleMusicArtwork()
    }

    private func scheduleMusicCollapse() {
        musicCollapseTimer?.invalidate()
        guard musicExpanded, !musicRail.isScrubbing else { return }
        let timer = Timer(timeInterval: 0.26, repeats: false) { [weak self] _ in
            guard let self, !self.musicRail.isScrubbing,
                  !self.musicGeometry.contains(self.window.convertPoint(fromScreen: NSEvent.mouseLocation)) else { return }
            self.musicExpanded = false
            self.closeMusicQueue()
            self.layoutWindow(animateRail: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        musicCollapseTimer = timer
    }

    private func toggleMusicQueue() {
        if musicQueueOpen {
            closeMusicQueue()
        } else {
            guard musicRailPresented && musicExpanded else { return }
            musicQueueOpen = true
            let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in self?.refreshMusicQueue() }
            timer.tolerance = 0.4
            RunLoop.main.add(timer, forMode: .common)
            musicQueuePoll = timer
            refreshMusicQueue(openIfNeeded: true)
        }
        layoutWindow(animateRail: true)
    }

    private func closeMusicQueue() {
        guard musicQueueOpen else { return }
        musicQueueOpen = false
        musicQueuePoll?.invalidate()
        musicQueuePoll = nil
        musicQueueGeneration = UUID()
        musicQueueSnapshot = nil
        musicRail.setQueue(nil)
    }

    private func refreshMusicQueue(openIfNeeded: Bool = false) {
        guard musicQueueOpen, musicRailPresented, !readingMusicQueue, let playback = musicMonitor.playback else { return }
        let generation = musicQueueGeneration
        let track = musicTrackID
        let source = musicSourceID
        readingMusicQueue = true
        musicQueueReader.read(playback: playback, openIfNeeded: openIfNeeded) { [weak self] snapshot in
            guard let self else { return }
            self.readingMusicQueue = false
            guard self.musicQueueOpen else { return }
            guard generation == self.musicQueueGeneration, track == self.musicTrackID, source == self.musicSourceID else {
                self.refreshMusicQueue()
                return
            }
            if case .upcoming = snapshot { self.lastQueueRead = Date() }
            if case .empty = snapshot { self.lastQueueRead = Date() }
            self.refreshDiagnostics()
            guard snapshot != self.musicQueueSnapshot else { return }
            let oldHeight = self.musicRail.height(showList: true)
            self.musicQueueSnapshot = snapshot
            self.musicRail.setQueue(snapshot, sourceTracks: self.musicSourceTracks)
            if self.musicRail.height(showList: true) != oldHeight { self.layoutWindow(animateRail: true) }
            self.scheduleMusicArtwork()
            if !snapshot.entries.isEmpty { self.loadMusicArtworkIndex() }
        }
    }

    private func loadMusicArtworkIndex() {
        guard let id = musicSourceID, let track = musicTrackID, musicSourceLookupID != id else { return }
        musicSourceLookupID = id
        musicMonitor.fetchPlaylist(id: id, around: track) { [weak self] source in
            guard let self, self.musicSourceID == id else { return }
            self.musicSourceTracks = source?.tracks ?? []
            if self.musicQueueOpen {
                self.musicRail.setQueue(self.musicQueueSnapshot, sourceTracks: self.musicSourceTracks)
                self.scheduleMusicArtwork()
            }
        }
    }

    private func scheduleMusicArtwork() {
        musicArtworkTimer?.invalidate()
        guard musicExpanded, musicRailPresented else { return }
        let timer = Timer(timeInterval: 0.14, repeats: false) { [weak self] _ in self?.loadMusicArtwork() }
        RunLoop.main.add(timer, forMode: .common)
        musicArtworkTimer = timer
    }

    private func loadMusicArtwork() {
        guard !musicArtworkLoading, musicExpanded, musicRailPresented, let current = musicMonitor.playback else { return }
        var seen = Set<String>()
        let ids = ([current.trackID] + musicRail.queueArtworkIDs).filter {
            seen.insert($0).inserted && !musicMissingArtwork.contains($0) &&
                musicArtwork.object(forKey: $0 as NSString) == nil
        }
        let requested = Array(ids.prefix(6))
        guard !requested.isEmpty else { return }
        musicArtworkLoading = true
        musicMonitor.fetchArtwork(trackIDs: requested, playlistID: current.playlistID) { [weak self] images in
            guard let self else { return }
            self.musicArtworkLoading = false
            if self.musicSourceID == current.playlistID, self.musicTrackID != nil {
                for (id, image) in images {
                    self.musicArtwork.setObject(image, forKey: id as NSString, cost: 96 * 96 * 4)
                }
                if self.musicMissingArtwork.count >= 256 { self.musicMissingArtwork.removeAll(keepingCapacity: true) }
                if self.musicTrackID == current.trackID {
                    self.musicMissingArtwork.formUnion(requested.filter { images[$0] == nil })
                }
                self.musicRail.updateArtwork(for: Set(images.keys))
            }
            self.scheduleMusicArtwork()
        }
    }

    private func updateDownloadButton(_ state: GitHubUpdater.State) {
        let visible = state.label != nil
        let changed = updateButton.isHidden == visible
        updateButton.isHidden = !visible
        updateButton.isEnabled = state.acceptsClick
        updateButton.toolTip = state.label
        updateButton.setAccessibilityLabel(state.label)
        let symbol: String
        switch state {
        case .downloaded: symbol = "folder"
        case .retry: symbol = "exclamationmark.circle"
        default: symbol = "arrow.down.circle"
        }
        updateButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: state.label)
        if changed, expanded, composer == nil { layoutWindow(animateRail: true) }
    }

    @MainActor @objc private func downloadUpdate() { updater.activate() }
    @MainActor @objc private func checkForUpdate() { updater.check(manual: true) }

    func checkStatus() {
        scanCompanionTasks()
        for provider in visibleQuotaProviders where provider == .antigravity || provider == .gemini {
            if provider != .gemini || AXIsProcessTrusted() { readAssistantQuota(provider) }
        }
        presentNextQuotaNotice()
        guard !isReading else { return }
        isReading = true
        let stamp = Date()
        let process = codexProcess
        let launchedAt = process?.launchDate ?? (process == nil ? nil : stamp.addingTimeInterval(-7200))
        let revision = sourceRevision
        readQueue.async { [weak self, reader] in
            let result = Result { try reader.read(launchedAt: launchedAt) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sourceRevision == revision else { return }
                self.apply(result, stamp: stamp, running: process != nil)
                self.updateNativeApproval(process: process)
            }
        }
    }

    private func apply(_ result: Result<ActivitySnapshot, Error>, stamp: Date, running: Bool) {
        isReading = false
        let wasRunning = self.running
        self.running = running
        let previous = activity
        let previousLabel = stateText
        switch result {
        case .success(var snapshot):
            if !snapshot.catalogAvailable {
                let known = Dictionary(uniqueKeysWithValues: previous.chats.map { ($0.id, $0) })
                for index in snapshot.chats.indices {
                    let row = snapshot.chats[index]
                    if let prior = known[row.id] {
                        snapshot.chats[index] = ChatActivity(id: row.id, title: prior.title, turn: row.turn,
                                                             stage: row.stage, isChatGPTWork: prior.isChatGPTWork)
                    }
                }
                let visibleIDs = Set(snapshot.chats.map(\.id))
                snapshot.chats.append(contentsOf: previous.chats.filter { !visibleIDs.contains($0.id) }.map {
                    ChatActivity(id: $0.id, title: $0.title, turn: nil, isChatGPTWork: $0.isChatGPTWork)
                })
            }
            if snapshot.turnsAvailable && running {
                trackStartingTurns(snapshot.working, previously: previous.working)
                checkActiveQuota(snapshot, at: stamp)
            }
            if snapshot.turnsAvailable, running, wasRunning, let lastRead {
                let since = max(Int64(lastRead.timeIntervalSince1970) - 1, Int64(stamp.timeIntervalSince1970) - 120)
                let old = Dictionary(uniqueKeysWithValues: previous.chats.map { ($0.id, $0.turn) })
                let ended = snapshot.chats.compactMap { chat -> Turn? in
                    guard let turn = chat.turn, turn.status != .inProgress, turn.ended >= since,
                          old[chat.id].flatMap({ $0 }) != turn else { return nil }
                    return turn
                }
                if !ended.isEmpty {
                    if panelController?.page != .activity || panel?.isVisible != true {
                        unread.formUnion(ended.map(\.id))
                        if unread.count > 99 { unread = Set(unread.prefix(99)) }
                    }
                    let terminal = ended.first(where: { $0.status != .completed }) ?? ended[0]
                    for turn in ended where turn.status == .failed {
                        if let chat = snapshot.chats.first(where: { $0.turn?.id == turn.id }) {
                            postTaskNotification(id: "failed-" + turn.id, title: "Codex 任务失败", chatID: chat.id)
                        }
                    }
                    for turn in ended where turn.status == .completed {
                        guard let chat = snapshot.chats.first(where: { $0.turn?.id == turn.id }) else { continue }
                        completionInbox.record(FinishedTaskReminder(turnID: turn.id, chatID: chat.id, title: chat.title,
                            finishedAt: Date(timeIntervalSince1970: TimeInterval(turn.ended))))
                        loadCompletionFiles(chatID: chat.id, title: chat.title, historyID: snapshot.reviewThreadAliases[chat.id],
                                            turnID: turn.id)
                    }
                    for turn in ended where turn.id != terminal.id || turn.status != .completed {
                        trackedQuotas.removeValue(forKey: turn.id)
                    }
                    if let chat = snapshot.chats.first(where: { $0.turn?.id == terminal.id }) {
                        outcome = (terminal.status == .completed ? 8 : 5, stamp, chat)
                        completionFiles = []
                        if terminal.status == .completed {
                            trackCompletedTurn(terminal, rollout: snapshot.quotaRollouts[chat.id])
                        }
                    }
                }
            }
            available = snapshot.turnsAvailable
            activity = snapshot
            if snapshot.turnsAvailable { lastRead = stamp }
        case .failure:
            available = false
        }
        if !available {
            stateText = activity.chats.isEmpty ? "读不到本机活动 · 可选择数据文件夹" : "实时状态暂不可读 · 显示最近对话"
        } else if !running { stateText = "Codex 未运行 · 显示最近对话" }
        else if !activity.catalogAvailable { stateText = "标题暂不可读 · 显示任务状态" }
        else if activity.working.isEmpty { stateText = "暂无进行中的任务" }
        else { stateText = "\(activity.working.count) 个任务进行中" }
        // Subscribe to a few recent chats before the turn projection catches up.
        if running, case .success = result {
            let activeIDs = activity.working.map(\.id)
            let activeSet = Set(activeIDs)
            let waitingIDs = Set(pendingItems.map { $0.id.chatID }).subtracting(activeSet).sorted()
            let recent = activity.chats.lazy.filter { !activeSet.contains($0.id) && !waitingIDs.contains($0.id) }
                .prefix(2).map(\.id)
            reviewBridge.watch(activeIDs + waitingIDs + recent, aliases: activity.reviewThreadAliases)
        } else if !running {
            reviewBridge.watch([])
        }
        maintainReviewConnection()
        keepAwake.observe(available: available, running: running, chats: activity.chats)
        updateProvidersForActivity()
        updateProgress()
        refreshAnimation()
        if activity != previous || stateText != previousLabel { updatePanel() }
        updateIndicators()
        if activity.pendingNotices != previous.pendingNotices || (!activity.pendingNotices.isEmpty && wasRunning != running) {
            reviewChanged()
        }
    }

    private func trackStartingTurns(_ current: [ChatActivity], previously: [ChatActivity]) {
        let oldIDs = Set(previously.compactMap { $0.turn?.id })
        let started = current.compactMap(\.turn).filter { !oldIDs.contains($0.id) }
        guard !started.isEmpty else { return }
        for turn in started {
            trackedQuotas[turn.id] = TrackedQuota(baseline: cachedQuota(before: turn))
        }
    }

    private func cachedQuota(before turn: Turn) -> QuotaSnapshot? {
        let start = Date(timeIntervalSince1970: Double(turn.started))
        return quotaStore.snapshot.flatMap { (0...300).contains(start.timeIntervalSince($0.observedAt)) ? $0 : nil }
    }

    private func checkActiveQuota(_ snapshot: ActivitySnapshot, at stamp: Date) {
        let working = snapshot.working
        guard !working.isEmpty, stamp.timeIntervalSince(lastActiveQuotaCheck) >= 15 else { return }
        lastActiveQuotaCheck = stamp
        let inputs = working.prefix(4).compactMap { chat -> (turn: Turn, url: URL)? in
            guard let turn = chat.turn, let url = snapshot.quotaRollouts[chat.id] else { return nil }
            return (turn, url)
        }
        let revision = sourceRevision
        readQueue.async { [weak self] in
            let samples = inputs.map { ($0.turn.id, TurnQuotaReadings.read(at: $0.url, turn: $0.turn)) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sourceRevision == revision else { return }
                for (id, readings) in samples {
                    guard var tracked = self.trackedQuotas[id] else { continue }
                    if let before = readings.before, tracked.baseline.map({ $0.observedAt < before.observedAt }) ?? true {
                        tracked.baseline = before
                    }
                    if tracked.firstRecorded == nil { tracked.firstRecorded = readings.first }
                    self.trackedQuotas[id] = tracked
                }
                if let latest = samples.compactMap({ $0.1.latest }).max(by: { $0.observedAt < $1.observedAt }) {
                    self.quotaStore.useRecorded(latest)
                }
                if self.running, !self.activity.working.isEmpty { self.quotaStore.refreshIfStale() }
            }
        }
    }

    private func trackCompletedTurn(_ turn: Turn, rollout: URL?) {
        let tracked = trackedQuotas.removeValue(forKey: turn.id)
        let cached = cachedQuota(before: turn)
        let revision = sourceRevision
        completedQuota = CompletedQuota(turnID: turn.id, snapshot: quotaStore.snapshot, estimated: nil,
                                         partial: false, isLoading: true, isStale: true)
        readQueue.async { [weak self] in
            let readings = rollout.map { TurnQuotaReadings.read(at: $0, turn: turn) } ?? TurnQuotaReadings()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sourceRevision == revision, self.outcome?.chat.turn?.id == turn.id else { return }
                let baseline = [tracked?.baseline, readings.before, cached].compactMap { $0 }.max { $0.observedAt < $1.observedAt }
                let first = [tracked?.firstRecorded, readings.first].compactMap { $0 }.min { $0.observedAt < $1.observedAt }
                if let latest = readings.latest {
                    self.quotaStore.useRecorded(latest)
                    if baseline != nil || first.map({ $0.observedAt < latest.observedAt }) == true {
                        self.finishQuota(for: turn.id, with: latest, baseline: baseline, first: first)
                        return
                    }
                }
                self.quotaStore.refresh(afterCurrent: true) { [weak self] snapshot in
                    guard let self, self.sourceRevision == revision else { return }
                    self.finishQuota(for: turn.id, with: snapshot ?? readings.latest, baseline: baseline, first: first)
                }
            }
        }
    }

    private func finishQuota(for id: String, with snapshot: QuotaSnapshot?, baseline: QuotaSnapshot?, first: QuotaSnapshot?) {
        guard outcome?.chat.turn?.id == id else { return }
        let full = baseline.flatMap { snapshot?.estimatedConsumption(since: $0) }
        let partial = first.flatMap { snapshot?.estimatedConsumption(since: $0) }
        completedQuota = CompletedQuota(turnID: id, snapshot: snapshot ?? quotaStore.snapshot, estimated: full ?? partial,
                                         partial: full == nil && partial != nil, isLoading: false, isStale: snapshot == nil)
        updateProgress()
    }

    private func loadCompletionFiles(chatID: String, title: String, historyID: String?, turnID: String) {
        let reader = self.reader
        let revision = sourceRevision
        readQueue.async { [weak self] in
            let files = reader.deliveryFiles(chatID: chatID, historyID: historyID, turnID: turnID)
            guard !files.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sourceRevision == revision else { return }
                if self.outcome?.chat.id == chatID, self.outcome?.chat.turn?.id == turnID {
                    self.completionFiles = files
                    self.updateProgress()
                }
                self.taskFileResults.add(turnID: turnID, title: title, files: files)
                self.completionInbox.setFiles(files, for: turnID)
                if let controller = self.panelController { self.refreshInbox(controller) }
            }
        }
    }

    private func updateProgress() {
        let wasVisible = featuredID != nil
        let wasStacked = headStacked
        let oldCount = extraTaskCards.count
        let wasCompletion = completionCard
        completionCard = false
        var quotaText: String?
        var completionToken: String?
        var companionFinished: CompanionTask?
        var companionPrompt: PendingTaskReminder.ID?
        let active = activeCards
        let external = freshCompanionCompletion
        let pending = combinedReviews.first
        if let pending {
            featuredID = pending.thread
            let title = activity.chats.first { $0.id == pending.thread }?.title ?? "Codex"
            let question = pending.isQuestion
            head.set(title: title, phase: question ? "等待回答" : "等待审批",
                     symbol: question ? "questionmark.circle" : "checkmark.shield", extra: max(0, active.count - 1))
        } else if let waiting = companionTasks.first(where: \.needsAttention) {
            featuredID = waiting.id
            head.set(title: waiting.title, phase: waiting.phase, symbol: waiting.agent.symbol, extra: max(0, active.count - 1))
            if waiting.state == .approval || waiting.state == .question {
                companionPrompt = .init(chatID: waiting.id, question: waiting.state == .question)
            }
        } else if available, running, let outcome, Date().timeIntervalSince(outcome.time) < TaskCompletionNotice.visibleDuration,
                  !active.contains(where: { $0.id == outcome.chat.id && $0.turn?.id != outcome.chat.turn?.id }),
                  (external?.time ?? .distantPast) <= outcome.time || !active.isEmpty {
            featuredID = outcome.chat.id
            let status = outcome.chat.turn?.status
            let phase = status == .completed ? "任务完成" : (status?.label ?? "任务已结束")
            if let quota = completedQuota, quota.turnID == outcome.chat.turn?.id {
                if let window = quota.estimated?.window ?? quota.snapshot?.preferred {
                    let consumption = quota.isLoading ? "统计中" : quota.estimated.map {
                        (quota.partial ? "已记录约耗" : "期间约耗") + "\($0.percent)%"
                    } ?? "缺少可比读数"
                    let windowLabel = window.minutes == 300 ? "5h" : window.label
                    quotaText = (quota.isStale ? "上次" : "") + "\(windowLabel)余\(window.remaining)% · " + consumption
                } else { quotaText = quota.isLoading ? "额度读取中" : "额度不可用" }
            }
            head.set(title: outcome.chat.title, phase: phase,
                     symbol: outcome.chat.turn?.status.symbol ?? "checkmark.circle", extra: active.count)
            completionCard = status == .completed
            completionToken = outcome.chat.turn?.id
        } else if active.isEmpty, let external {
            featuredID = external.task.id
            companionFinished = external.task
            completionCard = true
            completionToken = external.token
            head.set(title: external.task.title, phase: "任务完成", symbol: "checkmark.circle", extra: 0)
        } else if let chat = active.first {
            featuredID = chat.id
            head.set(title: chat.title, phase: companionTask(chat.id)?.phase ?? chat.activePhase,
                     symbol: "waveform.path", extra: active.count - 1)
        } else { featuredID = nil }
        headStacked = active.filter { $0.id != featuredID }.count > 0 && featuredID != nil
        if !headStacked {
            tasksExpanded = false
            taskStackProgress = 0
            taskStackMotion?.invalidate()
            taskStackMotion = nil
        }
        head.setCompletion(completionCard, quota: quotaText, files: companionFinished == nil ? completionFiles : [])
        if let companionFinished { head.setProviderIcon(companionFinished.agent.icon, includingCompletion: true) }
        else { head.setProviderIcon(featuredID.flatMap { companionTask($0)?.agent.icon } ?? ProviderIcon.codex) }
        refreshExtraTaskCards(active)
        if wasVisible != (featuredID != nil) || wasStacked != headStacked || oldCount != extraTaskCards.count || wasCompletion != completionCard { layoutWindow() }
        else { syncHeadVisibility() }
        if let companionPrompt, window.isVisible, !headGlass.isHidden,
           soundedCompanionPrompts.insert(companionPrompt).inserted {
            noticeSounds.play(companionPrompt.question ? .question : .approval)
        }
        if completionCard, reviewPanel == nil, chatBubble == nil, let turn = completionToken,
           completionTurnShown != turn {
            completionTurnShown = turn
            emphasizeCompletion()
            if window.isVisible { noticeSounds.play(.complete) }
        }
    }

    private func emphasizeCompletion() {
        guard !pet.reduceMotion else { return }
        headGlass.wantsLayer = true
        let arrival = CAKeyframeAnimation(keyPath: "transform.translation.y")
        arrival.values = [-4, 0]
        arrival.keyTimes = [0, 1]
        arrival.duration = 0.26
        arrival.timingFunction = CAMediaTimingFunction(name: .easeOut)
        headGlass.layer?.add(arrival, forKey: "completionArrival")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.72
        fade.toValue = 1
        fade.duration = 0.22
        headGlass.layer?.add(fade, forKey: "completionFade")
        head.flashCompletion()
    }

    var hasPendingReview: Bool { companionAwaiting || !combinedReviews.isEmpty }

    private var taskMotionActive: Bool { hasPendingReview || !activeCards.isEmpty }

    func refreshAnimation() {
        guard let pet else { return }
        let pendingReview = hasPendingReview
        let working = !activeCards.isEmpty
        if pendingReview || working {
            preview = nil
            packPreviewUntil = nil
            // A hover that occurs during a task should not play a greeting
            // after the task ends while the pointer is still there.
            if pet.hovered { pet.characterGreetedOnHover = true }
        }
        if !pendingReview { approvalAnimationStarted = nil }
        let songPlaying = musicMonitor.state == .playingSong
        if !songPlaying { jiyingSong = nil }
        let currentPreview = preview.flatMap { Date() < $0.until ? $0.row : nil }
        let codexOutcome = outcome.flatMap { value in
            available && running && Date().timeIntervalSince(value.time) < (value.row == 8 ? 10.1 : 4) ? value.row : nil
        }
        var currentOutcome = codexOutcome
        var completedTurn = outcome?.chat.turn?.id
        if !working, !pendingReview, !pet.dragging, currentPreview == nil, let external = freshCompanionCompletion,
           codexOutcome == nil || external.time >= (outcome?.time ?? .distantPast) {
            let now = Date()
            if companionAnimation?.token != external.token { companionAnimation = (external.token, now) }
            if let started = companionAnimation?.started, now.timeIntervalSince(started) < 10.1 {
                currentOutcome = 8
                completedTurn = external.token
            }
        }
        if pet.isPlayingShelfAction {
            if currentOutcome != 8, canAnimateFileShelf { return }
            pet.stopShelfAction()
        }
        if let pack = pet.character.pack {
            if pet.dragging { stopWander(); packPreviewUntil = nil; return }
            if pendingReview {
                stopWander()
                if approvalAnimationStarted == nil {
                    approvalAnimationStarted = ProcessInfo.processInfo.systemUptime
                    pet.playPack(pet.reduceMotion || pack.clip(.blocked) == nil ? .wait : .blocked, force: true)
                } else if pet.packMotion != .blocked { pet.playPack(.wait) }
                return
            }
            if working { stopWander(); pet.playPack(.work); return }
            if let packPreviewUntil, Date() < packPreviewUntil { return }
            if currentOutcome == 8, let id = completedTurn, characterCompletionTurn != id {
                characterCompletionTurn = id
                stopWander()
                pet.playPack(.complete, force: true)
                return
            }
            if pet.packMotion == .complete && !pet.reduceMotion { return }
            if pet.hovered && !pet.characterGreetedOnHover && !pet.isGreetingCoolingDown, pack.clip(.greet) != nil {
                stopWander()
                pet.characterGreetedOnHover = true
                pet.playPack(.greet)
                return
            }
            if pet.packMotion == .greet && !pet.reduceMotion { return }
            if songPlaying { stopWander(); pet.playPack(.sing); return }
            if wanderTimer != nil {
                if mayWander { return }
                stopWander()
            }
            pet.playPack(.idle)
            if mayWander && Date() >= wanderNext, pack.clip(.left) != nil, pack.clip(.right) != nil { startWander() }
            return
        }
        if pet.character == .jiyingying {
            if pet.dragging { stopWander(); preview = nil; return }
            if pendingReview {
                stopWander()
                if approvalAnimationStarted == nil {
                    approvalAnimationStarted = ProcessInfo.processInfo.systemUptime
                    pet.playCharacter(pet.reduceMotion ? .wait : .blocked, force: true)
                } else if pet.characterMotion != .blocked {
                    pet.playCharacter(.wait)
                }
                return
            }
            if working {
                stopWander()
                let seated = pet.characterMotion == .blocked || pet.characterMotion == .wait
                pet.playCharacter(.work, from: seated ? (JiyingMotion.work.loop?.lowerBound ?? 0) : 0)
                return
            }
            if currentPreview != nil { return }
            if pet.characterMotion == .lift && pet.characterInOutro { return }
            if currentOutcome == 8, let turn = completedTurn, characterCompletionTurn != turn {
                characterCompletionTurn = turn
                stopWander()
                if !pet.reduceMotion { pet.playCharacter(.complete); return }
            }
            if pet.characterMotion == .complete { return }
            if pet.characterMotion.isGreeting {
                if pet.hovered { pet.characterGreetedOnHover = true }
                return
            }
            if pet.hovered && !pet.isGreetingCoolingDown && !pet.characterGreetedOnHover && !pet.reduceMotion {
                stopWander()
                pet.characterGreetedOnHover = true
                pet.playCharacter(JiyingMotion.randomGreeting())
                return
            }
            if wanderTimer != nil {
                if !mayWander { stopWander() } else { return }
            }
            if songPlaying && !pet.reduceMotion {
                let playing = pet.characterMotion
                let motion = jiyingSong ?? (playing.isSinging ? playing : JiyingMotion.randomSong())
                jiyingSong = motion
                let end = motion.loop?.upperBound ?? motion.frameCount
                let restart = pet.characterInOutro && playing == motion
                pet.playCharacter(motion, from: restart ? min(pet.frameIndex, end - 1) : 0)
                return
            }
            if pet.characterMotion.isSinging {
                pet.endCharacterMotion(from: pet.frameIndex)
                return
            }
            if pet.characterInOutro { return }
            if pet.characterMotion.isIdleAction && canPlayCharacterIdle { return }
            pet.playCharacter(.idle)
            if idleSlide != nil { return }
            if mayWander && Date() >= wanderNext { startWander() }
            else if canPlayCharacterIdle { prepareCharacterIdle() }
            return
        }
        let decision = chooseAnimation(dragging: pet.dragging, pendingReview: pendingReview,
            hovered: pet.hovered && !pet.characterGreetedOnHover, greetingCoolingDown: pet.isGreetingCoolingDown,
            preview: currentPreview, working: working,
            outcome: currentOutcome, musicPlaying: songPlaying)
        switch decision {
        case .dragging: stopWander(); return
        case .review:
            stopWander()
            let now = ProcessInfo.processInfo.systemUptime
            if approvalAnimationStarted == nil { approvalAnimationStarted = now }
            let elapsed = now - (approvalAnimationStarted ?? now)
            pet.setRow(approvalAnimationRow(elapsed: elapsed))
            return
        case .greeting:
            stopWander()
            if pet.row != 4 || pet.idleVariant != nil { pet.setRow(4) }
            return
        default: break
        }
        if wanderTimer != nil {
            if !mayWander { stopWander() } else { return }
        }
        switch decision {
        case .preview(let row), .outcome(let row): pet.setRow(row)
        case .working: pet.setRow(7)
        case .singing: if !pet.isReturningCarry { pet.playSinging() }
        case .idle:
            pet.stopSinging()
            if pet.isEndingSong { return }
            pet.setRow(0)
            if mayWander && Date() >= wanderNext && pet.idleVariant == nil { startWander() } else { pet.maybeIdle() }
        case .dragging, .review, .greeting: break
        }
    }

    @objc func updateMotion() {
        pet.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if pet.reduceMotion && railMotion != nil { layoutWindow() }
        if pet.reduceMotion && reviewReveal != nil { positionReviewCard() }
        configureCursorTimer()
    }

    func configureCursorTimer() {
        cursorPoll?.invalidate()
        cursorPoll = nil
        if follow && pet.character == .dragon && !pet.reduceMotion {
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.updateCursor() }
            timer.tolerance = 0.04
            RunLoop.main.add(timer, forMode: .common)
            cursorPoll = timer
        }
        updateCursor()
    }

    func updateCursor() {
        guard follow, pet.character == .dragon, !pet.reduceMotion, !pet.hovered, !pet.dragging, pet.row == 0 else {
            if pet.look != nil { pet.look = nil; pet.needsDisplay = true }
            return
        }
        let p = NSEvent.mouseLocation, frame = window.frame
        let angle = atan2(p.x - frame.midX, p.y - frame.midY)
        let index = (Int((angle / (Double.pi / 8)).rounded()) + 16) % 16
        if pet.look != index { pet.look = index; pet.needsDisplay = true }
    }

    private func updateIndicators() {
        observePendingReminders()
        let hasPending = !pendingItems.isEmpty || companionAwaiting
        let hasUnread = !unread.isEmpty
        // A disconnected bridge is not an activity or a pending request.
        let image = hasPending || hasUnread ? "bell.badge.fill" : "bell"
        if bell.image?.accessibilityDescription != image {
            bell.image = GlassMetrics.symbol(image, label: image)
        }
        bell.contentTintColor = hasPending ? .labelColor : (hasUnread ? .controlAccentColor : .labelColor)
        let note = hasPending ? "Codex 活动 · 有待处理请求" : (hasUnread ? "Codex 活动 · \(unread.count) 条新结果" : "Codex 活动")
        bell.toolTip = note
        bell.setAccessibilityLabel(note)
        if let panel, panel.isVisible, let controller = panelController, controller.page == .activity {
            refreshInbox(controller)
            if controller.setApprovalNotice(approvalConnectionNotice) {
                panel.setFrame(panelFrame(for: controller.preferredContentSize), display: true)
            }
        }
    }

    private func reminderID(_ review: LiveReview) -> PendingTaskReminder.ID {
        .init(chatID: review.thread, question: review.isQuestion)
    }

    private func observePendingReminders() {
        let reviews = combinedReviews
        let keys = Set(reviews.map(presentationKey))
        let fresh = reviews.filter { !observedReviewKeys.contains(presentationKey($0)) }
        let now = Date()
        if fresh.contains(where: { !$0.isQuestion }) { lastApprovalEvent = now }
        if fresh.contains(where: \.isQuestion) { lastQuestionEvent = now }
        observedReviewKeys = keys
        let grouped = Dictionary(grouping: reviews, by: reminderID)
        for (id, group) in grouped {
            reminderSources[id] = Set(group.map { review -> ReminderSource in
                if review.method == LiveReview.permissionHookMethod { return .hook }
                if review.owner == "macOS" { return .native }
                if review.method == LiveReview.noticeMethod { return .activity }
                return .ipc
            })
        }
        let pending = grouped.values.compactMap { group -> PendingTaskReminder? in
            guard let review = group.first(where: \.canRespondInPet) ?? group.first else { return nil }
            let title = activity.chats.first(where: { $0.id == review.thread })?.title ?? "Codex"
            return PendingTaskReminder(id: reminderID(review), title: title, reason: review.presentationTitle,
                                       canRespond: review.canRespondInPet, remindAt: nil)
        }.sorted { ($0.title, $0.id.chatID, $0.id.question ? 1 : 0) < ($1.title, $1.id.chatID, $1.id.question ? 1 : 0) }
        let resolved = !available || !running ? Set<String>() : Set(activity.chats.compactMap { chat in
            chat.turn.map { $0.status != .inProgress } == true ? chat.id : nil
        })
        let result = pendingInbox.observe(pending, resolvedChats: resolved, reliable: { id in
            guard self.running, let sources = self.reminderSources[id] else { return false }
            return sources.allSatisfy { source in
                switch source {
                case .activity: return self.available && self.reviewConnectionWanted
                case .native: return self.nativeApproval.hasCurrentReviewState(for: id.chatID)
                case .hook: return self.permissionHook.ready
                case .ipc: return self.reviewBridge.hasCurrentReviewState(for: id.chatID)
                }
            }
        }, at: now)
        for item in result.alerts {
            let matching = reviews.filter { reminderID($0) == item.id }.map(presentationKey)
            shownReviewKeys.removeAll { matching.contains($0) }
        }
        pendingItems = result.items
        let liveIDs = Set(pendingItems.map(\.id))
        soundedReviewPrompts.formIntersection(liveIDs)
        reminderSources = reminderSources.filter { liveIDs.contains($0.key) }
        for item in result.alerts {
            let kind = item.id.question ? "question" : "approval"
            postTaskNotification(id: "\(kind)-\(item.id.chatID)",
                                 title: item.id.question ? "Codex 有提问待回答" : "Codex 有审批待处理",
                                 chatID: item.id.chatID)
        }
        removeResolvedNotifications(active: Set(pendingItems.map { ($0.id.question ? "question-" : "approval-") + $0.id.chatID }))
        refreshDiagnostics()
    }

    private func refreshInbox(_ controller: ActivityPanel) {
        controller.updateInbox(pending: pendingItems, finished: completionInbox.recent)
    }

    private func snoozeReminder(_ id: PendingTaskReminder.ID) {
        pendingInbox.snooze(id, until: Date().addingTimeInterval(600))
        soundedReviewPrompts.remove(id)
        let notification = (id.question ? "question-" : "approval-") + id.chatID
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notification])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notification])
        notificationChats.removeValue(forKey: notification)
        scheduleReminderWake()
        updateIndicators()
    }

    private func scheduleReminderWake() {
        reminderTimer?.invalidate()
        reminderTimer = nil
        guard let next = pendingInbox.nextWake else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.updateIndicators()
            self.scheduleReminderWake()
            self.presentPendingReview()
        }
        reminderTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func postTaskNotification(id: String, title: String, chatID: String) {
        guard notificationsEnabled, CodexLinks.chat(chatID) != nil else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "点击打开对应的 Codex 对话。"
        content.userInfo = ["chatID": chatID]
        if !id.hasPrefix("failed-") { notificationChats[id] = chatID }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { _ in }
    }

    private func removeResolvedNotifications(active: Set<String>) {
        let removed = notificationChats.keys.filter { !active.contains($0) }
        guard !removed.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: removed)
        center.removeDeliveredNotifications(withIdentifiers: removed)
        for key in removed { notificationChats.removeValue(forKey: key) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["chatID"] as? String
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let id, let link = CodexLinks.chat(id) {
            DispatchQueue.main.async { [weak self] in self?.handOff(link) }
        }
        completionHandler()
    }

    private var approvalConnectionNotice: String? {
        guard !available, running, reviewConnectionWanted, !reviewAvailable else { return nil }
        return reviewStatus
    }

    private var displayedChats: [ChatActivity] {
        available ? activity.chats : activity.chats.map { ChatActivity(id: $0.id, title: $0.title, turn: nil) }
    }

    private func updatePanel() {
        guard let panel, let controller = panelController, controller.page == .activity, panel.isVisible else { return }
        controller.update(displayedChats, note: stateText, companionTasks: companionTasks)
        panel.setFrame(panelFrame(for: controller.preferredContentSize), display: true)
    }

    private func refreshExtraTaskCards(_ active: [ChatActivity]) {
        let others = keepsTaskStack ? active.filter { $0.id != featuredID } : []
        taskStackOrder = others.map(\.id)
        let ids = Set(others.map(\.id))
        for id in Array(extraTaskCards.keys) where !ids.contains(id) {
            extraTaskCards.removeValue(forKey: id)?.1.removeFromSuperview()
        }
        for task in others {
            if extraTaskCards[task.id] == nil {
                let card = ProcessCapsule(frame: .zero)
                card.onOpen = { [weak self] in self?.openTaskCard(task.id) }
                card.contextMenu = { [weak self] in self?.awakeMenu(for: task.id) }
                let glass = makeGlass(content: card, radius: 19, clear: clearPanel, textSurface: true,
                                      tintStrength: 0, interactiveEffect: false)
                extraTaskDocument.addSubview(glass)
                extraTaskCards[task.id] = (card, glass)
            }
            guard let (card, glass) = extraTaskCards[task.id] else { continue }
            let companion = companionTask(task.id)
            card.set(title: task.title, phase: companion?.phase ?? task.activePhase, symbol: "waveform.path", extra: 0)
            card.setProviderIcon(companion?.agent.icon ?? ProviderIcon.codex)
            glass.alphaValue = 0
        }
        renderTaskStack()
    }

    private func renderTaskStack() {
        guard !taskStackOrder.isEmpty else { return }
        let above = extraTaskScroll.frame.midY >= headGlass.frame.midY
        let count = taskStackOrder.count
        for (index, id) in taskStackOrder.enumerated() {
            guard let glass = extraTaskCards[id]?.1 else { continue }
            let slot = above ? index : count - 1 - index
            let p = GlassMotion.taskReveal(taskStackProgress, index: index, count: count)
            let travel = CGFloat(index * 44 + 41)
            let offset = (above ? -travel : travel) * (1 - p)
            glass.frame = NSRect(x: 0, y: CGFloat(slot * 44) + offset, width: extraTaskScroll.bounds.width, height: 38)
            glass.alphaValue = p
        }
    }

    private func setTaskPickerExpanded(_ value: Bool) {
        guard value != tasksExpanded, !value || headStacked else { return }
        taskStackMotion?.invalidate()
        taskStackMotion = nil
        tasksExpanded = value
        let target: CGFloat = value ? 1 : 0
        if pet.reduceMotion {
            taskStackProgress = target
            updateProgress()
            layoutWindow()
            return
        }
        let from = taskStackProgress
        updateProgress()
        layoutWindow()
        if from == 0 && value {
            let above = extraTaskScroll.frame.midY >= headGlass.frame.midY
            let maxY = max(0, extraTaskDocument.bounds.height - extraTaskScroll.contentView.bounds.height)
            extraTaskScroll.contentView.scroll(to: NSPoint(x: 0, y: above ? 0 : maxY))
            extraTaskScroll.reflectScrolledClipView(extraTaskScroll.contentView)
        }
        let start = ProcessInfo.processInfo.systemUptime
        let duration = max(0.09, 0.26 * abs(target - from))
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] tick in
            guard let self else { tick.invalidate(); return }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
            self.taskStackProgress = GlassMotion.mix(from, target, t)
            self.renderTaskStack()
            if t >= 1 {
                tick.invalidate()
                self.taskStackMotion = nil
                if !value {
                    self.updateProgress()
                    self.layoutWindow()
                }
            }
        }
        taskStackMotion = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func syncTaskClickMonitors() {
        guard tasksExpanded, !extraTaskScroll.isHidden, window.isVisible else {
            taskClickMonitors.forEach(NSEvent.removeMonitor)
            taskClickMonitors.removeAll()
            return
        }
        guard taskClickMonitors.isEmpty else { return }
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mouseDown, handler: { [weak self] event in
            if let self, !self.clickedTaskCard(event) {
                // Let the original target receive its click before resizing the pet window.
                DispatchQueue.main.async { [weak self] in self?.setTaskPickerExpanded(false) }
            }
            return event
        }) { taskClickMonitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mouseDown, handler: { [weak self] _ in
            self?.setTaskPickerExpanded(false)
        }) { taskClickMonitors.append(global) }
    }

    private func clickedTaskCard(_ event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        func containsClick(_ view: NSView) -> Bool {
            view.visibleRect.contains(view.convert(event.locationInWindow, from: nil))
        }
        return containsClick(headGlass) || extraTaskCards.values.contains { containsClick($0.1) }
    }

    private func panelFrame(for size: NSSize) -> NSRect {
        let display = petScreen?.visibleFrame ?? window.frame
        return PetPlacement.frame(size: size, pet: petBodyRect, visible: display)
    }

    private func show(_ page: ActivityPanel.Page) {
        if let panel, panel.isVisible, panelController?.page == page {
            panel.close()
            return
        }
        closeComposer()
        panel?.close()
        let controller = ActivityPanel(page)
        controller.didChooseChat = { [weak self] id in self?.openTaskCard(id) }
        controller.didSwitchToDraft = { [weak self] in self?.composerMode = .task; self?.showDraft() }
        controller.didOpenCodex = { [weak self] in self?.openCodex() }
        controller.didOpenApprovals = { [weak self] _ in self?.showReview() }
        controller.didChoosePending = { [weak self] id in
            guard let self else { return }
            if let review = self.combinedReviews.first(where: { self.reminderID($0) == id && $0.canRespondInPet }) {
                self.presentReview(automatically: false, request: review)
            } else if let link = CodexLinks.chat(id.chatID) { self.handOff(link) }
        }
        controller.didSnoozePending = { [weak self] id in self?.snoozeReminder(id) }
        controller.taskActions = { [weak self] id in self?.awakeMenu(for: id) }
        controller.didResize = { [weak self, weak controller] animated in
            guard let self, let controller, self.panelController === controller, let panel = self.panel else { return }
            let target = self.panelFrame(for: controller.preferredContentSize)
            guard target != panel.frame else { return }
            if animated && !self.pet.reduceMotion {
                NSAnimationContext.runAnimationGroup {
                    $0.duration = 0.19
                    $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    panel.animator().setFrame(target, display: true)
                }
            } else { panel.setFrame(target, display: true) }
        }
        controller.didRequestFiles = { [weak self, weak controller] request in
            guard let self else { return }
            let reader = self.reader
            let revision = self.sourceRevision
            self.readQueue.async { [weak self, weak controller] in
                let files = reader.recentDeliveryFiles()
                DispatchQueue.main.async { [weak self, weak controller] in
                    guard let self, let controller, self.panelController === controller else { return }
                    controller.receiveFiles(self.sourceRevision == revision ? files : [], request: request)
                }
            }
        }
        controller.didRequestHandoffFiles = { [weak self, weak controller] id, request in
            guard let self else { return }
            let reader = self.reader
            let revision = self.sourceRevision
            let alias = self.activity.reviewThreadAliases[id]
            self.readQueue.async { [weak self, weak controller] in
                let files = reader.handoffFiles(chatID: id, historyID: alias)
                DispatchQueue.main.async { [weak self, weak controller] in
                    guard let self, let controller, self.panelController === controller else { return }
                    controller.receiveHandoffFiles(self.sourceRevision == revision ? files : [], request: request)
                }
            }
        }
        let content = controller.view
        if page == .activity {
            unread.removeAll()
            controller.update(displayedChats, note: stateText, companionTasks: companionTasks)
            refreshInbox(controller)
            controller.setApprovalNotice(approvalConnectionNotice)
            updateIndicators()
        }
        let fit = controller.preferredContentSize
        content.frame = NSRect(origin: .zero, size: fit)
        let floating = FloatingGlassPanel(contentRect: panelFrame(for: fit),
                                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floating.isReleasedWhenClosed = false
        floating.isOpaque = false
        floating.backgroundColor = .clear
        floating.hasShadow = true
        floating.level = .floating
        floating.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        floating.contentView = makeGlass(content: content, radius: 21, clear: clearPanel, textSurface: true,
                                        transparencyScale: page == .activity ? 0.9 : 1)
        floating.delegate = self
        floating.title = page == .activity ? "Codex 活动" : "原版 Mini"
        panel = floating
        panelController = controller
        floating.makeKeyAndOrderFront(nil)

    }

    @objc private func refreshQuota() {
        refreshVisibleQuotas(explicit: true)
    }

    @objc private func cycleQuotaDisplay() {
        let providers = visibleQuotaProviders
        let current = providers.count == 1 ? (providers.first ?? quotaProvider) : quotaProvider
        guard let next = current.nextEnabled(in: enabledQuotaProviders), next != current else { return }
        chooseQuotaDisplay(next)
    }

    private func refreshVisibleQuotas(explicit: Bool = false) {
        let providers = visibleQuotaProviders
        for provider in providers {
            switch provider {
            case .codex:
                if explicit { quotaStore.refresh() }
            case .deepseek:
                if explicit || (deepSeekBalance.snapshot.map { Date().timeIntervalSince($0.observedAt) >= 60 } ?? true) {
                    deepSeekBalance.refresh(allowAuthorization: explicit)
                }
            case .antigravity, .gemini:
                readAssistantQuota(provider, explicit: explicit, openUsagePage: providers.count == 1)
            }
        }
    }

    private func updateProvidersForActivity() {
        let providers = visibleQuotaProviders
        guard providers != quotaProvidersOnButton else { return }
        updateQuotaButton()
        if providers.count > 1 && providers.contains(.codex) { quotaStore.refreshIfStale() }
        refreshVisibleQuotas()
    }

    @objc private func endDeepSeekBalanceAccess() { deepSeekBalance.endSessionAccess() }

    private func refreshSelectedAssistantQuota(explicit: Bool = false) {
        guard enabledQuotaProviders.contains(quotaProvider) else { return }
        switch quotaProvider {
        case .codex: break
        case .deepseek: deepSeekBalance.refresh()
        case .antigravity, .gemini: readAssistantQuota(quotaProvider, explicit: explicit)
        }
    }

    private func updateQuotaButton() {
        guard let quotaButton else { return }
        let providers = visibleQuotaProviders
        quotaProvidersOnButton = providers
        if providers.count > 1 {
            let now = Date()
            let indicators: [QuotaButton.Indicator] = providers.map { provider in
                if provider == .codex {
                    let windows = quotaStore.snapshot?.windows ?? []
                    let periods = [300, 10_080].compactMap { minutes in windows.first { $0.minutes == minutes } }
                        .map { window in
                            QuotaButton.Indicator.Period(label: window.label,
                                remaining: window.unlimited == true ? nil : window.remaining,
                                reset: window.resetCountdown(at: now))
                        }
                    let note = periods.isEmpty ? (quotaStore.isRefreshing ? "正在读取…" : "暂不可用")
                        : (quotaStore.isRestoredSnapshot || quotaStore.failed ? "上次读数" : nil)
                    return .init(provider: provider, periods: periods, note: note)
                }
                let focused = assistantQuota[provider]?.featured ?? []
                let periods = focused.prefix(2).map { window in
                    QuotaButton.Indicator.Period(label: window.title, remaining: window.unlimited ? nil : window.remaining,
                                                reset: QuotaButton.assistantReset(window, at: now))
                }
                let status = loadingAssistantQuota.contains(provider) ? "正在读取…"
                    : (provider == .gemini ? "请打开用量页"
                       : assistantQuotaStatus[provider] == "请打开已登录的 Antigravity" ? "请打开 Antigravity" : "额度暂不可读")
                let note = periods.isEmpty ? status : (assistantQuotaStatus[provider] != nil ? "上次读数" : nil)
                return .init(provider: provider, periods: periods, note: note)
            }
            quotaButton.updateMultiple(indicators)
            return
        }
        guard let provider = providers.first else { return }
        switch provider {
        case .deepseek:
            quotaButton.updateDeepSeek(snapshot: deepSeekBalance.snapshot, refreshing: deepSeekBalance.refreshing,
                                        error: deepSeekBalance.error, restored: deepSeekBalance.restored,
                                        needsAuthorization: deepSeekBalance.needsAuthorization)
        case .codex:
            quotaButton.update(snapshot: quotaStore.snapshot, refreshing: quotaStore.isRefreshing,
                                failed: quotaStore.failed, restored: quotaStore.isRestoredSnapshot)
        case .antigravity, .gemini:
            quotaButton.updateAssistant(provider: provider, quota: assistantQuota[provider],
                                         loading: loadingAssistantQuota.contains(provider), status: assistantQuotaStatus[provider])
        }
    }

    private func browserTargets() -> [(pid: pid_t, url: URL?)] {
        let lead = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return BrowserReadings.browsers.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { !$0.isTerminated }.sorted { ($0.processIdentifier == lead ? 0 : 1) < ($1.processIdentifier == lead ? 0 : 1) }
            .map { ($0.processIdentifier, $0.bundleURL) }
    }

    private func readAssistantQuota(_ provider: QuotaProvider, explicit: Bool = false, openUsagePage: Bool = true) {
        guard !loadingAssistantQuota.contains(provider) else { return }
        let delay: TimeInterval = provider == .gemini ? 20 : 60
        guard explicit || Date().timeIntervalSince(assistantQuotaAttempt[provider] ?? .distantPast) >= delay else { return }
        assistantQuotaAttempt[provider] = Date()
        loadingAssistantQuota.insert(provider)
        updateQuotaButton()
        func finish(_ quota: AssistantQuota?, status: String? = nil) {
            if let quota { assistantQuota[provider] = quota }
            assistantQuotaStatus[provider] = status
            loadingAssistantQuota.remove(provider)
            if visibleQuotaProviders.contains(provider) { updateQuotaButton() }
        }
        if provider == .antigravity {
            guard let instance = NSRunningApplication.runningApplications(withBundleIdentifier: AntigravityReadings.bundleID)
                .first(where: { !$0.isTerminated }), let application = instance.bundleURL else {
                finish(nil, status: "请打开已登录的 Antigravity")
                return
            }
            let pid = instance.processIdentifier
            antigravityQuota.read(application: application, pid: pid, explicit: explicit) { [weak self] quota in
                guard let self else { return }
                self.assistantQueue.async {
                    let reading = quota ?? BrowserReadings.antigravityQuota(pid: pid)
                    DispatchQueue.main.async {
                        finish(reading, status: reading == nil ? "请在 Antigravity 打开模型设置中的「查看用量」后重试" : nil)
                    }
                }
            }
        } else {
            guard AXIsProcessTrusted() else {
                finish(nil, status: "点击打开用量页并设置辅助功能")
                if explicit && openUsagePage {
                    NSWorkspace.shared.open(BrowserReadings.usagePage)
                    requestAccessibility()
                }
                return
            }
            let targets = browserTargets()
            assistantQueue.async { [weak self] in
                let quota = BrowserReadings.scan(apps: targets, quotaOnly: true).quota
                DispatchQueue.main.async {
                    guard self != nil else { return }
                    finish(quota, status: quota == nil ? "请在浏览器选中已登录的 Gemini 用量页" : nil)
                    if quota == nil && explicit && openUsagePage && self?.visibleQuotaProviders == [.gemini] {
                        NSWorkspace.shared.open(BrowserReadings.usagePage)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            guard let self, self.visibleQuotaProviders == [.gemini] else { return }
                            self.assistantQuotaAttempt[.gemini] = nil
                            self.readAssistantQuota(.gemini)
                        }
                    }
                }
            }
        }
    }

    private func companionTask(_ id: String) -> CompanionTask? { companionTasks.first { $0.id == id } }

    private func openTaskCard(_ id: String) {
        let completed = freshCompanionCompletion?.task
        guard let task = companionTask(id) ?? (completed?.id == id ? completed : nil) else {
            if let link = CodexLinks.chat(id) { handOff(link) }
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        if let app = task.application, let url = task.url {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, _ in }
        } else if let app = task.application {
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, _ in }
        } else if task.agent == .dsh, let url = URL(string: "http://127.0.0.1:3080") {
            NSWorkspace.shared.open(url)
        } else if let url = task.url { NSWorkspace.shared.open(url) }
        panel?.close()
    }

    private func scanCompanionTasks() {
        guard !scanningCompanions, Date().timeIntervalSince(lastCompanionScan) >= 4 else { return }
        lastCompanionScan = Date()
        let antigravity = followsCompanion(.antigravity)
            ? NSRunningApplication.runningApplications(withBundleIdentifier: AntigravityReadings.bundleID)
                .first(where: { !$0.isTerminated }) : nil
        let app = antigravity?.bundleURL
        let start = antigravity?.launchDate
        let pid = antigravity?.processIdentifier
        let browsers = followsCompanion(.gemini) && AXIsProcessTrusted() ? browserTargets() : []
        antigravityQuotaOpen = antigravity != nil
        if browsers.isEmpty { geminiQuotaOpen = false }
        updateProvidersForActivity()
        let dsh = followsCompanion(.dsh)
            ? NSRunningApplication.runningApplications(withBundleIdentifier: DSHNativeReadings.bundleID)
                .first(where: { !$0.isTerminated }) : nil
        let dshApplication = dsh?.bundleURL
        let dshStart = dsh?.launchDate
        let file = followsCompanion(.dsh) ? dshEventFile : nil
        guard app != nil || !browsers.isEmpty || dshApplication != nil || file != nil || !companionTasks.isEmpty else { return }
        scanningCompanions = true
        let version = companionScanVersion
        assistantQueue.async { [weak self, dshNative] in
            var tasks = app.map { AntigravityReadings.tasks(application: $0, launchedAt: start, includeCompletions: true) } ?? []
            let antigravityActive = tasks.filter(\.isActive)
            if let app, let pid, antigravityActive.isEmpty || !antigravityActive.contains(where: \.needsAttention),
               let visible = BrowserReadings.antigravityControls(pid: pid, application: app),
               visible.needsAttention || antigravityActive.isEmpty {
                if visible.needsAttention && antigravityActive.count == 1, let prior = antigravityActive.first,
                   let index = tasks.firstIndex(of: prior) {
                    tasks[index] = .init(agent: .antigravity, key: prior.key, title: prior.title, state: visible.state, application: app)
                } else if antigravityActive.isEmpty {
                    tasks.append(visible)
                }
            }
            let gemini = browsers.isEmpty ? nil : BrowserReadings.scan(apps: browsers, quotaOnly: false, includeCompletions: true)
            if let gemini { tasks += gemini.tasks }
            let geminiOpen = gemini?.isOpen ?? false
            let dshTasks = dshNative.tasks(application: dshApplication, launchedAt: dshStart, includeCompletions: true)
            if let file {
                let bridge = DSHReadings.tasks(file: file, includeCompletions: true).map { task -> CompanionTask in
                    var task = task
                    task.application = dshApplication
                    return task
                }
                let bridgeKeys = Set(bridge.map(\.key))
                tasks += bridge + dshTasks.filter { !bridgeKeys.contains($0.key) }
            } else { tasks += dshTasks }
            tasks.sort { ($0.needsAttention ? 0 : 1, $0.agent.rawValue, $0.id) < ($1.needsAttention ? 0 : 1, $1.agent.rawValue, $1.id) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanningCompanions = false
                if version != self.companionScanVersion { self.scanCompanionTasks(); return }
                self.geminiQuotaOpen = geminiOpen
                let active = tasks.filter(\.isActive)
                let finished = CompanionTask.newlyCompleted(tasks, after: self.companionTasks)
                guard active != self.companionTasks || !finished.isEmpty else {
                    self.updateProvidersForActivity()
                    return
                }
                self.companionTasks = active
                let waitingIDs = Set(active.filter(\.needsAttention).map(\.id))
                self.soundedCompanionPrompts = self.soundedCompanionPrompts.filter { waitingIDs.contains($0.chatID) }
                if let task = finished.first {
                    self.companionCompletion = (task, Date(), "companion:" + UUID().uuidString)
                }
                self.updateProvidersForActivity()
                self.updateProgress()
                self.refreshAnimation()
                self.updateIndicators()
                self.updatePanel()
            }
        }
    }

    private func configureDSHEvents() {
        optionsPanel?.close()
        let panel = NSOpenPanel()
        panel.title = "选择 DeepSeek Harness 桥接事件"
        panel.message = "选取现有 dsh-pet-bridge 写出的 dsh*.jsonl 文件。"
        panel.prompt = "连接"
        panel.allowedContentTypes = [UTType(filenameExtension: "jsonl") ?? .plainText]
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(url.path, forKey: "dshEventFile")
            UserDefaults.standard.set(true, forKey: "monitorAgent.dsh")
            self.companionScanVersion += 1
            self.lastCompanionScan = .distantPast
            self.scanCompanionTasks()
        }
    }

    private func observeQuotaNotices() {
        let now = Date()
        if let snapshot = quotaStore.snapshot {
            let notices = quotaNoticeTracker.observe(snapshot, at: now,
                notify: !quotaStore.isRestoredSnapshot && showsCodexQuota)
            for notice in notices {
                // Keep only the newest reading of each period while a bubble is waiting.
                quotaNoticeQueue.removeAll { $0.notice.period == notice.period && $0.notice.isReset == notice.isReset }
                quotaNoticeQueue.append((notice, now.addingTimeInterval(45)))
            }
        }
        scheduleQuotaResetCheck()
        presentNextQuotaNotice()
    }

    private func scheduleQuotaResetCheck() {
        quotaResetTimer?.invalidate()
        quotaResetTimer = nil
        guard showsCodexQuota, !quotaStore.isRefreshing else { return }
        let now = Date()
        let dates = quotaResetSchedule.dates(in: quotaStore.snapshot, at: now)
        guard let next = dates.values.min() else { return }
        let timer = Timer(fire: max(next, now), interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.quotaResetTimer = nil
            guard self.showsCodexQuota else { return }
            let now = Date()
            let current = self.quotaResetSchedule.dates(in: self.quotaStore.snapshot, at: now)
            if self.quotaResetSchedule.markAttempts(for: current, at: now) {
                self.quotaStore.refresh()
            } else { self.scheduleQuotaResetCheck() }
        }
        timer.tolerance = 1
        quotaResetTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func presentNextQuotaNotice() {
        guard quotaNotice == nil, showsCodexQuota, window?.isVisible == true, !pet.dragging else { return }
        let now = Date()
        quotaNoticeQueue.removeAll { $0.expires <= now }
        guard let pending = quotaNoticeQueue.firstIndex(where: { entry in
            entry.notice.isReset ? reviewPanel == nil && chatBubble == nil : controls && composer == nil
        }) else { return }
        let notice = quotaNoticeQueue.remove(at: pending).notice
        quotaNotice = notice
        quotaNoticeProgress = pet.reduceMotion ? 1 : 0
        quotaNoticeOpacity = 1
        let overlay = quotaNoticeOverlay!
        overlay.set(notice)
        if #available(macOS 26.0, *), !notice.isReset, let group = railGlassContainer as? QuotaGlassRail {
            group.surfaces.addSubview(overlay.glass)
        } else {
            overlay.passiveHost.frame = root.bounds
            root.addSubview(overlay.passiveHost)
            overlay.passiveHost.addSubview(overlay.glass)
        }
        if !notice.isReset { quotaButton.noticeAccent = (notice.period, notice.accent) }
        layoutWindow(animateRail: !notice.isReset)
        animateQuotaNotice(entering: true)
        switch notice.kind {
        case .reset: noticeSounds.play(.quotaReset)
        case .low(let threshold, _):
            noticeSounds.play(threshold == 5 ? .quotaCritical : .quotaLow)
        }
    }

    private func animateQuotaNotice(entering: Bool) {
        quotaNoticeMotion?.invalidate()
        let reset = quotaNotice?.isReset == true
        let duration: TimeInterval = entering ? (reset ? 0.34 : 0.62)
            : (pet.reduceMotion ? 0.14 : (reset ? 0.28 : 0.36))
        let start = ProcessInfo.processInfo.systemUptime
        func finish(_ owner: AppDelegate) {
            owner.quotaNoticeMotion = nil
            if entering {
                let hold = Timer(timeInterval: 4.5, repeats: false) { [weak owner] _ in
                    owner?.quotaNoticeHold = nil
                    owner?.animateQuotaNotice(entering: false)
                }
                owner.quotaNoticeHold = hold
                RunLoop.main.add(hold, forMode: .common)
            } else { owner.finishQuotaNotice() }
        }
        if pet.reduceMotion && entering {
            quotaNoticeProgress = 1
            renderQuotaNotice()
            finish(self)
            return
        }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let progress = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
            if entering { self.quotaNoticeProgress = self.pet.reduceMotion ? 1 : progress }
            else {
                let state = QuotaNoticeExit.presentation(at: progress, isReset: reset, reduceMotion: self.pet.reduceMotion)
                self.quotaNoticeProgress = state.progress
                self.quotaNoticeOpacity = state.opacity
            }
            self.renderQuotaNotice()
            if progress >= 1 {
                timer.invalidate()
                finish(self)
            }
        }
        quotaNoticeMotion = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func renderQuotaNotice() {
        guard let overlay = quotaNoticeOverlay else { return }
        guard let notice = quotaNotice, let destination = quotaNoticeDestination else {
            overlay.glass.isHidden = true
            overlay.railRing.isHidden = true
            return
        }
        let collapsed = showingLowQuota && (musicRailPresented ? !musicExpanded : !expanded)
        overlay.railRing.isHidden = !collapsed
        if collapsed {
            let x = musicRailPresented ? (destination.right ? railContent.bounds.maxX - 16 : 2)
                                       : railContent.bounds.midX - 8
            overlay.railRing.frame = NSRect(x: x, y: railContent.bounds.midY - 8, width: 16, height: 16)
            overlay.railRing.alphaValue = quotaNoticeOpacity
        }
        updateRailGlassSpacing()
        overlay.glass.isHidden = false
        overlay.render(notice, destination: destination.frame, rail: bar.frame, right: destination.right,
                       progress: quotaNoticeProgress, opacity: quotaNoticeOpacity)
    }

    private func finishQuotaNotice() {
        let low = quotaNotice?.isReset == false
        quotaNotice = nil
        quotaNoticeMotion?.invalidate()
        quotaNoticeMotion = nil
        quotaNoticeHold?.invalidate()
        quotaNoticeHold = nil
        quotaNoticeOverlay.glass.removeFromSuperview()
        quotaNoticeOverlay.passiveHost.removeFromSuperview()
        updateRailGlassSpacing()
        quotaButton.noticeAccent = nil
        layoutWindow(animateRail: low)
        presentNextQuotaNotice()
    }

    private func reviewCardFrame(for size: NSSize) -> NSRect {
        PetPlacement.headFrame(size: size, pet: petHeadRect, visible: petScreen?.visibleFrame ?? window.frame)
    }

    private func positionReviewCard() {
        guard let controller = reviewPanel, let panel else { return }
        var frame = reviewCardFrame(for: controller.preferredContentSize)
        if let reveal = reviewReveal {
            let progress = CGFloat((ProcessInfo.processInfo.systemUptime - reveal.start) / 0.24)
            if progress >= 1 || pet.reduceMotion {
                reveal.timer.invalidate()
                reviewReveal = nil
            } else {
                let remaining = 1 - progress * progress * (3 - 2 * progress)
                let bottom = petScreen?.visibleFrame.minY ?? frame.minY - 10
                frame.origin.y = max(bottom, frame.minY - 10 * remaining)
            }
        }
        if frame != panel.frame { panel.setFrame(frame, display: frame.size != panel.frame.size) }
    }

    private func reviewChanged() {
        let reviews = combinedReviews
        let shouldCloseNotice = reviews.isEmpty && reviewPanel?.showingReadOnlyNotice == true
        refreshAnimation()
        if !reviews.isEmpty { dismissChatBubble() }
        if shouldCloseNotice { panel?.close() }
        if !reviews.isEmpty || reviewSuccessRevision == nil {
            if reviewDismiss != nil { shownSuccessRevision = nil }
            reviewDismiss?.invalidate()
            reviewDismiss = nil
            panel?.alphaValue = 1
        }
        reviewPanel?.onAccessibilitySettings = wantsNativeApprovalPermission ? { [weak self] in self?.openAccessibilitySettings() } : nil
        reviewPanel?.update(reviews, enabled: reviewAvailable, status: reviewStatus)
        if reviewPanel != nil { layoutWindow() }
        if head != nil { updateProgress() }
        updateIndicators()
        if reviewPanel != nil {
            rememberShownReviews(reviews, playSound: panel?.isVisible == true)
            positionReviewCard()
            if reviews.isEmpty, let revision = reviewSuccessRevision,
               revision != shownSuccessRevision, let current = panel {
                shownSuccessRevision = revision
                reviewDismiss?.invalidate()
                let timer = Timer(timeInterval: 2.5, repeats: false) { [weak self, weak current] _ in
                    guard let self, let current, self.panel === current, self.reviewPanel != nil,
                          self.combinedReviews.isEmpty, self.reviewSuccessRevision == revision else { return }
                    if self.pet.reduceMotion { current.close(); return }
                    let start = ProcessInfo.processInfo.systemUptime
                    let origin = current.frame.origin
                    let fade = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak current] tick in
                        guard let self, let current, self.panel === current, self.combinedReviews.isEmpty,
                              self.reviewSuccessRevision == revision else { tick.invalidate(); return }
                        let p = min(1, CGFloat((ProcessInfo.processInfo.systemUptime - start) / 0.22))
                        let eased = p * p * (3 - 2 * p)
                        current.alphaValue = 1 - eased
                        current.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - 8 * eased))
                        if p >= 1 { tick.invalidate(); current.close() }
                    }
                    self.reviewDismiss = fade
                    RunLoop.main.add(fade, forMode: .common)
                }
                reviewDismiss = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        } else {
            presentPendingReview()
        }
    }

    private func rememberShownReviews(_ reviews: [LiveReview], playSound: Bool) {
        let keys = reviews.map(presentationKey)
        // A refresh can temporarily remove a pending request before it reappears.
        shownReviewKeys.removeAll { keys.contains($0) }
        shownReviewKeys.append(contentsOf: keys)
        if shownReviewKeys.count > 96 { shownReviewKeys.removeFirst(shownReviewKeys.count - 96) }
        var firstNewPrompt: PendingTaskReminder.ID?
        for review in reviews {
            let id = reminderID(review)
            guard !pendingInbox.isSnoozed(id), soundedReviewPrompts.insert(id).inserted else { continue }
            if firstNewPrompt == nil { firstNewPrompt = id }
        }
        if playSound, let firstNewPrompt {
            noticeSounds.play(firstNewPrompt.question ? .question : .approval)
        }
    }

    private func presentPendingReview() {
        guard window.isVisible, reviewPanel == nil, !pet.dragging,
              let review = combinedReviews.first(where: {
                  !pendingInbox.isSnoozed(reminderID($0)) && !shownReviewKeys.contains(presentationKey($0))
              }) else { return }
        panel?.close()
        presentReview(automatically: true, request: review)
    }

    private func presentationKey(_ review: LiveReview) -> String {
        let turn = review.payload["turnId"] as? String ?? ""
        return review.owner + ":" + turn + ":" + review.key
    }

    @objc private func showReview() { presentReview(automatically: false) }

    private func presentReview(automatically: Bool, thread: String? = nil, request: LiveReview? = nil) {
        let selection = request ?? combinedReviews.first(where: { $0.thread == thread })
        if reviewPanel != nil, panel?.isVisible == true {
            if let selection {
                reviewPanel?.focusReview(selection)
                reviewPanel?.update(combinedReviews, enabled: reviewAvailable, status: reviewStatus)
                positionReviewCard()
            }
            if !automatically {
                panel?.keyAllowed = true
                panel?.makeKeyAndOrderFront(nil)
            }
            return
        }
        if !automatically {
            closeComposer()
            panel?.close()
            setExpanded(true)
        }
        let controller = ReviewPanel()
        controller.onAccessibilitySettings = wantsNativeApprovalPermission ? { [weak self] in self?.openAccessibilitySettings() } : nil
        controller.threadTitle = { [weak self] id in self?.activity.chats.first { $0.id == id }?.title ?? "" }
        controller.onConnect = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(true, forKey: "reviewConnectionEnabled")
            self.lastReviewConnectAttempt = nil
            self.maintainReviewConnection()
            self.updateNativeApproval(process: self.codexProcess)
        }
        controller.onClose = { [weak self] in self?.panel?.close() }
        controller.onSnooze = { [weak self] review in
            guard let self else { return }
            self.snoozeReminder(self.reminderID(review))
            self.panel?.close()
        }
        controller.onOpenNative = { [weak self] id in
            if let id, let link = CodexLinks.chat(id) { self?.handOff(link) }
            else { self?.openCodex() }
        }
        controller.onDecision = { [weak self] review, decision in
            guard let self else { return }
            if review.method == LiveReview.nativeApprovalMethod { self.nativeApproval.submit(review, decision: decision) }
            else if review.method == LiveReview.permissionHookMethod { self.permissionHook.submit(review, decision: decision) }
            else { self.reviewBridge.submit(review, decision: decision) }
        }
        controller.canSubmitDecision = { [weak self] review in
            ![LiveReview.nativeApprovalMethod, LiveReview.nativeQuestionMethod].contains(review.method) ||
                self?.nativeApproval.canSubmit(review) == true
        }
        controller.onAnswers = { [weak self] review, answers in
            guard let self else { return }
            if review.method == LiveReview.nativeQuestionMethod {
                if review.acceptsAnswers(answers), let answer = answers.values.first { self.nativeApproval.submit(review, decision: answer) }
            } else {
                self.reviewBridge.submit(review, answers: answers)
            }
        }
        controller.onRefresh = { [weak self] in self?.reviewChanged() }
        let reviews = combinedReviews
        if let selection { controller.focusReview(selection) }
        controller.update(reviews, enabled: reviewAvailable, status: reviewStatus)
        let content = controller.view
        content.frame.size = controller.preferredContentSize
        let floating = FloatingGlassPanel(contentRect: reviewCardFrame(for: controller.preferredContentSize),
                                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floating.isReleasedWhenClosed = false
        floating.isOpaque = false
        floating.backgroundColor = .clear
        floating.hasShadow = true
        floating.hidesOnDeactivate = false
        floating.becomesKeyOnlyIfNeeded = true
        floating.animationBehavior = .none
        floating.level = .floating
        floating.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let surface = makeGlass(content: content, radius: 19, clear: clearPanel, textSurface: true,
                                tintStrength: 0.28, interactiveEffect: false)
        let host = NSView(frame: NSRect(origin: .zero, size: controller.preferredContentSize))
        surface.frame = host.bounds
        surface.autoresizingMask = [.width, .height]
        host.addSubview(surface)
        floating.contentView = host
        floating.delegate = self
        floating.title = "审批与提问"
        floating.keyAllowed = !automatically || composer == nil
        panel = floating
        reviewPanel = controller
        reviewGlass = surface
        layoutWindow()
        syncHeadVisibility()
        if !pet.reduceMotion {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tick in
                guard let self else { tick.invalidate(); return }
                self.positionReviewCard()
            }
            reviewReveal = (ProcessInfo.processInfo.systemUptime, timer)
            positionReviewCard()
            RunLoop.main.add(timer, forMode: .common)
        }
        window.addChildWindow(floating, ordered: .above)
        if automatically { floating.orderFrontRegardless() }
        else { floating.makeKeyAndOrderFront(nil) }
        let shown = selection.map { selected in [selected] + reviews.filter { $0.key != selected.key } } ?? reviews
        rememberShownReviews(shown, playSound: automatically)
    }

    private var reviewConnectionWanted: Bool {
        UserDefaults.standard.object(forKey: "reviewConnectionEnabled") as? Bool ?? true
    }

    private var wantsNativeApprovalPermission: Bool {
        NativeApprovalBridge.enabled && reviewConnectionWanted && !reviewBridge.isReady && !nativeApproval.trusted
    }

    private func maintainReviewConnection() {
        guard running, reviewConnectionWanted, !reviewBridge.isEnabled else { return }
        if let lastReviewConnectAttempt, Date().timeIntervalSince(lastReviewConnectAttempt) < 10 { return }
        lastReviewConnectAttempt = Date()
        let root = ActivityReader.local().root
        reviewBridge.start(path: root.appendingPathComponent("ipc/ipc.sock").path)
    }

    private func updateNativeApproval(process: NSRunningApplication?) {
        nativeApproval.update(process: process, chats: activity.chats, aliases: activity.reviewThreadAliases,
                              notices: activity.pendingNotices, confirmedAnswers: activity.confirmedQuestionAnswers,
                              active: reviewConnectionWanted)
    }

    @objc private func disconnectReview() {
        UserDefaults.standard.set(false, forKey: "reviewConnectionEnabled")
        reviewBridge.stop()
        updateNativeApproval(process: codexProcess)
    }

    @objc private func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    func windowDidResignKey(_ notification: Notification) {
        if let previous = notification.object as? FloatingGlassPanel, previous === petMenuPanel { previous.close() }
        if let previous = notification.object as? FloatingGlassPanel, previous === optionsPanel { previous.close() }
        if let previous = notification.object as? FloatingGlassPanel, previous === panel, reviewPanel == nil,
           panelController?.handoffSavePanelOpen != true, previous.attachedSheet == nil { previous.close() }
        if let previous = notification.object as? FloatingGlassPanel, previous === window, composer != nil { closeComposer() }
    }

    func windowWillClose(_ notification: Notification) {
        if let previous = notification.object as? FloatingGlassPanel, previous === petMenuPanel {
            petMenuPanel = nil
            petMenuClickMonitors.forEach(NSEvent.removeMonitor)
            petMenuClickMonitors.removeAll()
        }
        if let previous = notification.object as? FloatingGlassPanel, previous === optionsPanel {
            optionsPanel = nil
            optionsPage = nil
            settingsView = nil
            diagnosticsView = nil
        }
        if let previous = notification.object as? FloatingGlassPanel, previous === panel {
            let wasReview = reviewPanel != nil
            if reviewPanel != nil { window.removeChildWindow(previous) }
            reviewReveal?.timer.invalidate()
            reviewReveal = nil
            reviewDismiss?.invalidate()
            reviewDismiss = nil
            panel = nil
            panelController = nil
            reviewPanel = nil
            reviewGlass = nil
            if wasReview { layoutWindow() }
            syncHeadVisibility()
            scheduleCollapse()
            DispatchQueue.main.async { [weak self] in self?.presentPendingReview() }
            if wasReview, composerMode == .chat, let reply = lastChatReply, combinedReviews.isEmpty { showChatBubble(reply) }
        }
    }

    private func activeChatController() -> PetChat {
        if let chatController { return chatController }
        let id = pet.character.rawValue
        let name = pet.character.title
        let controller = PetChat(personaLoader: { PetPersona.text(for: id, name: name) })
        chatController = controller
        return controller
    }

    private func sendChat(_ text: String) {
        let controller = activeChatController()
        controller.onState = { [weak self] message, busy in
            guard let self else { return }
            self.composer?.setChatBusy(busy)
            if !busy && !message.isEmpty && self.composerMode == .chat { self.showChatBubble(message) }
        }
        controller.onPartial = { [weak self] partial in
            guard let self, !partial.isEmpty else { return }
            self.lastChatReply = partial
            if self.composerMode == .chat && !self.chatBubbleDismissed { self.showChatBubble(partial) }
        }
        controller.onReply = { [weak self] reply in
            guard let self else { return }
            if self.chatDraft == self.chatSubmitted {
                self.chatDraft = ""
                self.chatDraftSelection = NSRange(location: 0, length: 0)
                if self.composerMode == .chat { self.composer?.restoreDraft("") }
            }
            self.lastChatReply = reply
            if self.composerMode == .chat && !self.chatBubbleDismissed { self.showChatBubble(reply) }
        }
        controller.onSuccess = { [weak self] in
            guard let self, self.showsDeepSeekBalance else { return }
            self.deepSeekBalance.refresh()
        }
        chatSubmitted = text
        chatBubbleDismissed = false
        dismissChatBubble()
        _ = controller.sendMessage(text)
    }

    private func chatBubbleFrame(for size: NSSize) -> NSRect {
        PetPlacement.headFrame(size: size, pet: petHeadRect, visible: petScreen?.visibleFrame ?? window.frame)
    }

    private func showChatBubble(_ text: String) {
        guard !text.isEmpty, reviewPanel == nil, combinedReviews.isEmpty, window != nil else { return }
        if chatBubble != nil, let chatBubbleText {
            if chatBubbleText.string != text {
                chatBubbleText.string = text
                chatBubbleText.scrollToEndOfDocument(nil)
            }
            return
        }
        dismissChatBubble()
        let size = NSSize(width: 272, height: 112)
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        let close = NSButton(title: "×", target: self, action: #selector(closeChatBubble))
        close.isBordered = false
        close.frame = NSRect(x: size.width - 26, y: size.height - 27, width: 20, height: 20)
        close.autoresizingMask = [.minXMargin, .minYMargin]
        close.setAccessibilityLabel("关闭闲聊回复")
        content.addSubview(close)
        let scroll = NSScrollView(frame: NSRect(x: 10, y: 10, width: size.width - 35, height: size.height - 20))
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let body = NSTextView(frame: NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: scroll.contentSize.height))
        body.isEditable = false
        body.isSelectable = true
        body.drawsBackground = false
        body.font = .systemFont(ofSize: 12)
        body.textColor = .labelColor
        body.isVerticallyResizable = true
        body.textContainer?.widthTracksTextView = true
        body.string = text
        chatBubbleText = body
        scroll.documentView = body
        content.addSubview(scroll)
        let bubble = FloatingGlassPanel(contentRect: chatBubbleFrame(for: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bubble.isReleasedWhenClosed = false
        bubble.keyAllowed = false
        bubble.isOpaque = false
        bubble.backgroundColor = .clear
        bubble.hasShadow = true
        bubble.level = .floating
        bubble.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        bubble.contentView = makeGlass(content: content, radius: 19, clear: clearPanel, textSurface: true)
        chatBubble = bubble
        syncHeadVisibility()
        window.addChildWindow(bubble, ordered: .above)
        bubble.orderFrontRegardless()
    }
    private func positionChatBubble() {
        guard let bubble = chatBubble else { return }
        let frame = chatBubbleFrame(for: bubble.frame.size)
        if frame != bubble.frame { bubble.setFrame(frame, display: false) }
    }
    private func dismissChatBubble() {
        guard let bubble = chatBubble else { return }
        chatBubble = nil
        chatBubbleText = nil
        window?.removeChildWindow(bubble)
        bubble.close()
        if headGlass != nil { syncHeadVisibility() }
    }
    @objc private func closeChatBubble() {
        chatBubbleDismissed = true
        lastChatReply = nil
        dismissChatBubble()
    }

    @objc func showActivity() { show(.activity); checkStatus() }
    @objc func showDraft() {
        if let composer {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(composer.editor)
            return
        }
        panel?.close()
        if composerMode == .chat { activeChatController().prewarm() }
        let view = railEditor ?? InlineComposer(draft: draft)
        view.setMode(composerMode)
        view.setChatBusy(chatController?.isBusy == true)
        view.restoreDraft(composerMode == .chat ? chatDraft : draft,
                          selection: composerMode == .chat ? chatDraftSelection : taskDraftSelection)
        view.didChange = { [weak self, weak view] text in
            guard let self, self.composer === view else { return }
            if self.composerMode == .chat { self.chatDraft = text } else { self.draft = text }
            if self.railEditor?.frame.height != self.composer?.preferredHeight { self.layoutWindow(animateRail: true) }
        }
        view.didSubmit = { [weak self, weak view] text in
            guard let self, self.composer === view else { return }
            if self.composerMode == .chat { self.sendChat(text) }
            else if let link = CodexLinks.draft(text) { self.handOff(link, submittedDraft: text) }
        }
        view.didSwitchMode = { [weak self, weak view] next in
            guard let self, let view, self.composer === view else { return }
            self.rememberComposerDraft(view)
            self.composerMode = next
            if next == .chat {
                self.activeChatController().prewarm()
            } else { self.chatController?.releaseIfIdle() }
            view.setMode(next)
            view.restoreDraft(next == .chat ? self.chatDraft : self.draft,
                              selection: next == .chat ? self.chatDraftSelection : self.taskDraftSelection)
            if next == .task { self.dismissChatBubble() }
            else if let reply = self.lastChatReply { self.showChatBubble(reply) }
            self.layoutWindow(animateRail: true)
            self.window.makeFirstResponder(view.editor)
        }
        view.didStopChat = { [weak self] in self?.chatController?.cancel() }
        view.didCancel = { [weak self, weak view] in
            if self?.composer === view { self?.closeComposer() }
        }
        if railEditor == nil {
            view.alphaValue = 0
            railContent.addSubview(view)
            railEditor = view
        }
        composer = view
        closeMusicQueue()
        layoutWindow(animateRail: true)
        window.keyAllowed = true
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view.editor)
    }

    private func rememberComposerDraft(_ view: InlineComposer) {
        let selection = view.editor.selectedRange()
        if view.mode == .chat {
            chatDraft = view.editor.string
            chatDraftSelection = selection
        } else {
            draft = view.editor.string
            taskDraftSelection = selection
        }
    }

    private func closeComposer(saveDraft: Bool = true) {
        guard let composer else { return }
        if saveDraft { rememberComposerDraft(composer) }
        self.composer = nil
        chatController?.releaseIfIdle()
        dismissChatBubble()
        window.keyAllowed = false
        if window.isKeyWindow { window.resignKey() }
        holdCollapsedUntilExit = true
        expanded = false
        layoutWindow(animateRail: true)
        if !normalRailHover.frame.contains(window.convertPoint(fromScreen: NSEvent.mouseLocation)) {
            holdCollapsedUntilExit = false
        }
        DispatchQueue.main.async { [weak self] in self?.presentPendingReview() }
    }
    @objc func showNative() { show(.native) }
    @objc func toggleControls() {
        closeComposer()
        panel?.close()
        controls.toggle()
        if !controls {
            expanded = false
            musicExpanded = false
            closeFileShelf()
            closeMusicQueue()
        }
        UserDefaults.standard.set(controls, forKey: "controls")
        layoutWindow()
    }

    private var codexURL: URL? {
        // Prefer the normal installation if a test copy shares its bundle identifier.
        let installed = URL(fileURLWithPath: "/Applications/ChatGPT.app", isDirectory: true)
        if Bundle(url: installed)?.bundleIdentifier == codexID { return installed }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: codexID)
    }

    private var codexProcess: NSRunningApplication? {
        guard let target = codexURL?.resolvingSymlinksInPath().standardizedFileURL.path else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).filter { !$0.isTerminated }
        return apps.first { $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target }
            ?? apps.first
    }

    private func handOff(_ link: URL, submittedDraft: String? = nil) {
        guard let url = codexURL else { showOpenError(); return }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        options.createsNewApplicationInstance = false
        let openedPanel = panel
        NSWorkspace.shared.open([link], withApplicationAt: url, configuration: options) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if error != nil { self.showOpenError(); return }
                if let submittedDraft, self.draft == submittedDraft {
                    self.draft = ""
                    self.taskDraftSelection = NSRange(location: 0, length: 0)
                    if self.composer?.mode == .task { self.closeComposer(saveDraft: false) }
                }
                if self.panel === openedPanel { self.panel?.close() }
            }
        }
    }

    private func showOpenError() {
        let alert = NSAlert()
        alert.messageText = "无法打开 Codex"
        alert.informativeText = "请确认 ChatGPT 桌面应用已安装，然后重试。"
        alert.runModal()
    }

    @objc func openCodex() {
        panel?.close()
        if let app = codexProcess { app.activate(options: []) }
        else if let url = codexURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
                if error != nil { DispatchQueue.main.async { self?.showOpenError() } }
            }
        } else { showOpenError() }
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        for (page, title, symbol) in [(0, "大小…", "arrow.up.left.and.arrow.down.right"),
                                      (5, "角色切换…", "person.crop.circle"), (1, "动作展示…", "play.circle")] {
            let item = menu.addItem(withTitle: title, action: #selector(showOptionsPage(_:)), keyEquivalent: "")
            item.tag = page
            item.image = GlassMetrics.symbol(symbol)
        }
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: "桌宠设置…", action: #selector(showOptionsPage(_:)), keyEquivalent: "")
        settings.tag = 7
        settings.image = GlassMetrics.symbol("gearshape")
        let quota = menu.addItem(withTitle: "额度来源…", action: #selector(showOptionsPage(_:)), keyEquivalent: "")
        quota.tag = 10
        quota.image = GlassMetrics.symbol("gauge.with.dots.needle.50percent")
        addAwakeActions(to: menu, for: nil)
        menu.addItem(withTitle: "恢复位置", action: #selector(resetPosition), keyEquivalent: "").image = GlassMetrics.symbol("scope")
        menu.addItem(.separator())
        if AppEdition.supportURL != nil {
            menu.addItem(withTitle: "支持开发者…", action: #selector(openDeveloperSupport), keyEquivalent: "")
                .image = GlassMetrics.symbol("heart")
        }
        menu.addItem(withTitle: "退出 Perch", action: #selector(quit), keyEquivalent: "").image = GlassMetrics.symbol("power")
        for item in menu.items where item.action != nil && item.target == nil { item.target = self }
        return menu
    }

    @objc private func openDeveloperSupport() {
        if let url = AppEdition.supportURL { NSWorkspace.shared.open(url) }
    }

    private func awakeMenu(for chatID: String?) -> NSMenu? {
        guard chatID != nil else { return nil }
        let menu = NSMenu()
        addAwakeActions(to: menu, for: chatID)
        return menu
    }

    private func addAwakeActions(to menu: NSMenu, for chatID: String?) {
        if keepAwake.session != nil {
            let item = menu.addItem(withTitle: "结束保持唤醒", action: #selector(stopKeepAwake), keyEquivalent: "")
            item.target = self
            item.image = GlassMetrics.symbol("moon.fill", label: "保持唤醒中")
        } else {
            let item = menu.addItem(withTitle: "保持唤醒 30 分钟", action: #selector(startTimedAwake), keyEquivalent: "")
            item.target = self
            item.image = GlassMetrics.symbol("moon", label: "保持唤醒")
            if let chatID, available, running, activity.working.contains(where: { $0.id == chatID }) {
                let task = menu.addItem(withTitle: "陪跑到任务结束", action: #selector(startTaskAwake(_:)), keyEquivalent: "")
                task.representedObject = chatID
                task.target = self
            }
        }
    }

    @objc private func startTimedAwake() {
        if !keepAwake.start(.timed(until: Date().addingTimeInterval(1800))) { showShelfFeedback("未能保持唤醒") }
    }

    @objc private func startTaskAwake(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        startTaskAwake(chatID: id)
    }

    private func startTaskAwake(chatID id: String) {
        guard available, running,
              let turn = activity.working.first(where: { $0.id == id })?.turn else { return }
        if !keepAwake.start(.task(chatID: id, turnID: turn.id)) { showShelfFeedback("未能保持唤醒") }
    }

    @objc private func stopKeepAwake() { keepAwake.stop() }

    private func approvalsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "在 Codex 按 ⌘⌥A 查找待处理对话", action: nil, keyEquivalent: "")
        if available && running {
            for chat in activity.working.prefix(7) {
                let item = menu.addItem(withTitle: chat.title, action: #selector(openApprovalThread(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = chat.id
            }
            if !activity.working.isEmpty { menu.addItem(.separator()) }
        }
        let app = menu.addItem(withTitle: "打开 Codex", action: #selector(openCodex), keyEquivalent: "")
        app.target = self
        return menu
    }

    @objc private func openApprovalThread(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String, let link = CodexLinks.chat(id) { handOff(link) }
    }

    private var mayWander: Bool {
        let hasRecentOutcome = available && running && (outcome.map { Date().timeIntervalSince($0.time) < ($0.row == 8 ? 10.1 : 4) } ?? false)
        return wanderEnabled && !receivingShelfDrag && fileShelfPanel == nil && conversionPanel == nil &&
            taskFileResults?.listPanel == nil &&
            !pet.reduceMotion && !pet.dragging && !pet.hovered && composer == nil && optionsPanel?.isVisible != true &&
            panel?.isVisible != true && chatBubble?.isVisible != true && !hasPendingReview && activeCards.isEmpty &&
            !hasRecentOutcome && musicMonitor.state != .playingSong && (preview == nil || Date() >= preview!.until)
    }
    @objc private func toggleWander() {
        wanderEnabled.toggle(); UserDefaults.standard.set(wanderEnabled, forKey: "wanderEnabled")
        if !wanderEnabled { stopWander() }
    }
    func stopWander(completed: Bool = false) {
        guard let timer = wanderTimer else { return }
        timer.invalidate(); wanderTimer = nil
        wanderNext = Date().addingTimeInterval(Double.random(in: 45...90))
        if !pet.dragging {
            if pet.character == .jiyingying, let travel = pet.characterMotion.travel {
                if !completed {
                    if Double(pet.frameIndex) < travel.movingFrames.lowerBound {
                        pet.restartCharacterIdle()
                    } else {
                        pet.endCharacterMotion(from: max(pet.frameIndex, travel.landingFrame))
                    }
                }
            } else if pet.character.pack != nil {
                pet.playPack(.idle)
            } else {
                pet.setRow(0)
            }
            savePosition()
        }
    }
    private func startWander() {
        guard mayWander, wanderTimer == nil else { return }
        let centre = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) ?? window.screen ?? NSScreen.main
        let isJiying = pet.character == .jiyingying
        let ink = JiyingMotion.wanderInk
        let scale = size / 384
        let footprint = isJiying
            ? NSRect(x: petAnchor.x + ink.minX * scale, y: petAnchor.y + ink.minY * scale,
                     width: ink.width * scale, height: ink.height * scale)
            : window.frame
        guard let visible = screen?.visibleFrame,
              let plan = PetWanderPlan.make(origin: footprint.origin, size: footprint.size, visible: visible,
                                            angle: Double.random(in: 0...(2 * .pi)), distance: CGFloat.random(in: 25...48))
        else { wanderNext = Date().addingTimeInterval(45); return }
        let left = plan.delta.x < 0
        let motion = isJiying ? JiyingMotion.randomTravel(left: left) : nil
        let travel = motion?.travel
        let distanceScale = travel?.distanceScale ?? 1
        let dx = plan.delta.x * distanceScale, dy = plan.delta.y * distanceScale
        let duration = motion.map { Double($0.frameCount) / 24 } ?? plan.duration
        if let motion {
            pet.playCharacter(motion, left: motion == .run && left, repeatLoop: false)
        } else if pet.character.pack != nil {
            pet.playPack(left ? .left : .right)
        } else {
            pet.setRow(left ? 2 : 1)
        }
        let origin = window.frame.origin
        let started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.mayWander else { self?.stopWander(); return }
            let elapsed = max(0, ProcessInfo.processInfo.systemUptime - started)
            let t = min(1, elapsed / duration)
            let eased = travel?.progress(elapsed: elapsed) ?? (t * t * (3 - 2 * t))
            self.window.setFrameOrigin(NSPoint(x: origin.x + dx * eased, y: origin.y + dy * eased))
            if t >= 1 { self.stopWander(completed: true); self.refreshAnimation() }
        }
        timer.tolerance = 0.01; wanderTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func toggleMusic() {
        if musicMonitor.enabled { musicMonitor.stop(); UserDefaults.standard.set(false, forKey: "musicSingingEnabled") }
        else { UserDefaults.standard.set(true, forKey: "musicSingingEnabled"); musicMonitor.start() }
        refreshAnimation()
    }

    private func setQuotaSource(_ provider: QuotaProvider, enabled: Bool) {
        let wasShowingQuota = !enabledQuotaProviders.isEmpty
        if enabled { enabledQuotaProviders.insert(provider) }
        else { enabledQuotaProviders.remove(provider) }
        let disabled = QuotaProvider.allCases.filter { !enabledQuotaProviders.contains($0) }.map(\.rawValue)
        UserDefaults.standard.set(disabled, forKey: Self.disabledQuotaKey)
        quotaSelectionPreview?.timer.invalidate()
        quotaSelectionPreview = nil
        closeQuotaComparison()
        if !showsCodexQuota {
            quotaNoticeQueue.removeAll()
            if quotaNotice != nil { finishQuotaNotice() }
        }
        scheduleQuotaResetCheck()
        updateProvidersForActivity()
        if wasShowingQuota != !enabledQuotaProviders.isEmpty { layoutWindow(animateRail: true) }
    }

    private func chooseQuotaDisplay(_ provider: QuotaProvider) {
        closeQuotaComparison()
        UserDefaults.standard.set(provider.rawValue, forKey: quotaDisplayKey)
        quotaSelectionPreview?.timer.invalidate()
        let preview = Timer(timeInterval: 8, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.quotaSelectionPreview = nil
            self.updateProvidersForActivity()
        }
        quotaSelectionPreview = (preview, openedQuotaProviders)
        RunLoop.main.add(preview, forMode: .common)
        updateQuotaButton()
        if !showsCodexQuota {
            quotaNoticeQueue.removeAll()
            if quotaNotice != nil { finishQuotaNotice() }
        }
        scheduleQuotaResetCheck()
        refreshSelectedAssistantQuota(explicit: quotaProvider == .antigravity)
    }

    @objc private func showQuotaComparison() {
        optionsPanel?.close()
        optionsPanel = nil
        guard let quotaButton, let bar else { return }
        closeQuotaComparison()
        quotaSelectionPreview?.timer.invalidate()
        quotaSelectionPreview = nil
        var candidates = Set(automaticQuotaProviders.filter { $0 != .deepseek })
        candidates.insert(.codex)
        if assistantQuota[.antigravity] != nil || quotaProvider == .antigravity
            || NSRunningApplication.runningApplications(withBundleIdentifier: AntigravityReadings.bundleID)
                .contains(where: { !$0.isTerminated }) {
            candidates.insert(.antigravity)
        }
        if assistantQuota[.gemini] != nil || quotaProvider == .gemini { candidates.insert(.gemini) }
        candidates.formIntersection(enabledQuotaProviders)
        if candidates.count < 2 { candidates.formUnion(comparableQuotaProviders.prefix(2)) }
        let providers = comparableQuotaProviders.filter(candidates.contains)
        guard providers.count > 1 else { return }
        let timer = Timer(timeInterval: 12, repeats: false) { [weak self] _ in self?.closeQuotaComparison() }
        quotaComparison = (providers, timer)
        RunLoop.main.add(timer, forMode: .common)
        updateQuotaButton()
        quotaButton.showComparison(anchoredTo: bar.isHidden ? pet : bar)
        refreshVisibleQuotas(explicit: true)
    }

    private func closeQuotaComparison() {
        guard let comparison = quotaComparison else { return }
        comparison.timer.invalidate()
        quotaComparison = nil
        quotaButton?.dismissComparison()
        updateProvidersForActivity()
    }

    @objc private func editPersona() {
        optionsPanel?.close(); optionsPanel = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let characterID = self.pet.character.rawValue
            let name = self.pet.character.title
            let key = PetPersona.key(for: characterID)
            let alert = NSAlert(); alert.messageText = "设置\(name)人设"
            alert.informativeText = "只用于\(name)的闲聊，从下一条消息起生效。"
            alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "恢复默认"); alert.addButton(withTitle: "取消")
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 230))
            scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .bezelBorder
            let editor = NSTextView(frame: scroll.bounds); editor.isRichText = false
            editor.font = .systemFont(ofSize: 13); editor.string = PetPersona.text(for: characterID, name: name)
            editor.textContainerInset = NSSize(width: 8, height: 8)
            editor.isVerticallyResizable = true; editor.autoresizingMask = [.width]
            editor.textContainer?.widthTracksTextView = true; scroll.documentView = editor
            alert.accessoryView = scroll
            NSApp.activate(ignoringOtherApps: true)
            while true {
                let choice = alert.runModal()
                if choice == .alertFirstButtonReturn {
                    let text = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty || text.count > 6000 {
                        alert.informativeText = "人设需要 1 至 6000 个字符，请调整后保存。"; continue
                    }
                    UserDefaults.standard.set(text, forKey: key)
                } else if choice == .alertSecondButtonReturn {
                    UserDefaults.standard.removeObject(forKey: key)
                }
                break
            }
        }
    }

    @objc private func configureDeepSeekKey() {
        optionsPanel?.close(); optionsPanel = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert(); alert.messageText = "DeepSeek API Key"
            alert.informativeText = "密钥保存在 macOS 钥匙串，仅用于 DeepSeek 闲聊和余额查询。"
            alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "移除密钥"); alert.addButton(withTitle: "取消")
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
            field.placeholderString = "输入或粘贴 DeepSeek API Key"
            alert.accessoryView = field
            NSApp.activate(ignoringOtherApps: true)
            while true {
                let choice = alert.runModal()
                guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { break }
                do {
                    if choice == .alertFirstButtonReturn {
                        let key = try DeepSeekKeychain.save(field.stringValue)
                        self.deepSeekBalance.useSavedKey(key)
                    } else {
                        try DeepSeekKeychain.remove()
                        self.deepSeekBalance.clear()
                    }
                    field.stringValue = ""
                    self.chatController?.cancel()
                    if self.showsDeepSeekBalance { self.deepSeekBalance.refresh() }
                    break
                } catch {
                    alert.informativeText = (error is DeepSeekError) ? "请输入有效的 API Key。" : "无法保存到钥匙串，请检查钥匙串权限后重试。"
                }
            }
        }
    }

    @objc private func showOptionsPage(_ sender: NSMenuItem) {
        let page = sender.tag
        DispatchQueue.main.async { [weak self] in self?.presentOptionsPage(page) }
    }
    private func presentOptionsPage(_ page: Int, fromSettings: Bool = false) {
        optionsPanel?.close(); optionsPanel = nil
        optionsPage = page
        if page == 1 { showAnimationCategories(); return }
        if page == 8 { showConnectionCheck(fromSettings: fromSettings); return }
        if page == 9 { showExternalAgents(fromSettings: fromSettings); return }
        if page == 7 {
            let content = TabbedGlassPanel(title: "桌宠设置", categories: ["外观", "行为", "数据"], tab: settingsTab)
            content.changeTab = { [weak self] tab in
                guard let self, (0...2).contains(tab), self.settingsTab != tab else { return }
                self.settingsTab = tab
                self.refreshSettings(switchingTabs: true)
            }
            content.dismiss = { [weak self] in self?.optionsPanel?.close() }
            settingsView = content
            content.update(settingsRows())
            openOptionsPanel(content, size: tabbedPanelSize(for: content), interactive: false)
            return
        }
        switch page {
        case 2:
            let shortcut = clipboardHotKey.shortcut.map { "（" + $0.display + "）" } ?? ""
            let view = settingsList(title: "数据管理", fromSettings: fromSettings)
            view.update([
                .init(title: "立即刷新", symbol: "arrow.clockwise", accessory: "arrow.clockwise") { [weak self] in self?.refreshSource() },
                .init(title: "选择本机数据文件夹…", symbol: "folder", opensPage: true) { [weak self] in self?.chooseSource() },
                .init(title: "使用自动检测", symbol: "scope", accessory: "arrow.uturn.backward") { [weak self] in self?.resetSource() },
                .init(title: "配置 DeepSeek API Key…", symbol: "key", opensPage: true) { [weak self] in self?.configureDeepSeekKey() },
                .init(title: "暂存剪贴板内容", symbol: "clipboard", detail: shortcut.isEmpty ? nil : shortcut,
                      accessory: "arrow.down.to.line") { [weak self] in self?.stashClipboard() },
                .init(title: "设置剪贴板快捷键…", symbol: "keyboard", opensPage: true) { [weak self] in self?.configureClipboardShortcut() }
            ])
            openOptionsPanel(view, size: tabbedPanelSize(for: view), interactive: false)
            return
        case 10:
            let view = settingsList(title: "额度来源", fromSettings: fromSettings)
            view.update(quotaSourceRows(for: view))
            openOptionsPanel(view, size: tabbedPanelSize(for: view), interactive: false)
            return
        case 4:
            let view = settingsList(title: "闲聊设置", fromSettings: fromSettings)
            view.update([.init(title: "设置\(pet.character.title)人设…", symbol: "text.bubble", opensPage: true) { [weak self] in self?.editPersona() }])
            openOptionsPanel(view, size: tabbedPanelSize(for: view), interactive: false)
            return
        case 5:
            let view = settingsList(title: "角色形象", fromSettings: fromSettings)
            view.maximumVisibleRows = 8
            view.update(characterSettingsRows())
            openOptionsPanel(view, size: tabbedPanelSize(for: view), interactive: false)
            return
        case 0, 6:
            break
        default:
            return
        }
        let visible = petScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let width: CGFloat = min(236, max(120, visible.width - 20))
        let navigationHeight: CGFloat = fromSettings ? 31 : 0
        let height: CGFloat = 52
        let outer = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        if page == 6 {
            let slider = NSSlider(value: GlassTransparency.value, minValue: 0, maxValue: 1,
                                  target: self, action: #selector(adjustGlassTransparency(_:)))
            slider.frame = NSRect(x: 46, y: 14, width: width - 92, height: 24)
            slider.isContinuous = true
            slider.setAccessibilityLabel("玻璃透明度")
            outer.addSubview(slider)
            for (title, x) in [("更实", 12 as CGFloat), ("更透", width - 36)] {
                let label = NSTextField(labelWithString: title)
                label.font = .systemFont(ofSize: 11)
                label.textColor = .secondaryLabelColor
                label.frame = NSRect(x: x, y: 19, width: 25, height: 14)
                outer.addSubview(label)
            }
        } else {
            let range = pet.character.sizeRange
            let slider = NSSlider(value: Double(size), minValue: range.lowerBound, maxValue: range.upperBound,
                                  target: self, action: #selector(resizeSlider(_:)))
            slider.isContinuous = true; slider.frame = NSRect(x: 14, y: 14, width: width - 28, height: 24)
            slider.setAccessibilityLabel("桌宠大小"); outer.addSubview(slider)
        }
        let body: NSView
        let panelSize = NSSize(width: width, height: height + navigationHeight)
        if navigationHeight > 0 {
            body = NSView(frame: NSRect(origin: .zero, size: panelSize))
            body.addSubview(outer)
            if fromSettings {
                let back = NSButton(title: "", target: self, action: #selector(returnToSettings))
                back.isBordered = false
                back.image = GlassMetrics.symbol("chevron.left", label: "返回桌宠设置", size: 11)
                back.toolTip = "返回桌宠设置"
                back.setAccessibilityLabel("返回桌宠设置")
                back.frame = NSRect(x: 9, y: height + 4, width: 24, height: 23)
                body.addSubview(back)
            }
            let title = NSTextField(labelWithString: page == 6 ? "玻璃透明度" : "调整大小")
            let leading: CGFloat = fromSettings ? 39 : 14
            title.font = GlassMetrics.heading
            title.frame = NSRect(x: leading, y: height + 7, width: width - leading - 11, height: 17)
            body.addSubview(title)
        } else { body = outer }
        openOptionsPanel(body, size: panelSize, interactive: false)
    }

    @objc private func returnToSettings() { presentOptionsPage(7) }

    private func settingsList(title: String, fromSettings: Bool) -> TabbedGlassPanel {
        let view = TabbedGlassPanel(title: title)
        view.dismiss = { [weak self] in self?.optionsPanel?.close() }
        if fromSettings { view.goBack = { [weak self] in self?.returnToSettings() } }
        return view
    }

    private func quotaSourceRows(for view: TabbedGlassPanel) -> [TabbedGlassPanel.Row] {
        var rows = QuotaProvider.allCases.map { provider in
            TabbedGlassPanel.Row(title: provider.title, symbol: "chart.bar.xaxis", isOn: enabledQuotaProviders.contains(provider)) {
                [weak self, weak view] enabled in
                guard let self, let view else { return }
                self.setQuotaSource(provider, enabled: enabled)
                view.update(self.quotaSourceRows(for: view))
            }
        }
        rows.append(.init(title: "并排查看额度", symbol: "rectangle.split.2x1", accessory: "arrow.up.right.square",
                          enabled: comparableQuotaProviders.count > 1) { [weak self] in self?.showQuotaComparison() })
        return rows
    }

    private func characterSettingsRows() -> [TabbedGlassPanel.Row] {
        var rows = characterChoices.map { character in
            TabbedGlassPanel.Row(title: character.title, symbol: "person.crop.circle",
                                 accessory: character == pet.character ? "checkmark" : nil) { [weak self] in
                guard let self else { return }
                self.optionsPanel?.close()
                self.activateCharacter(character)
            }
        }
        rows.append(.init(title: "导入角色包…", symbol: "square.and.arrow.down", opensPage: true) { [weak self] in
            self?.optionsPanel?.close(); self?.chooseCharacterPack()
        })
        rows.append(.init(title: "角色导入教程…", symbol: "book", accessory: "arrow.up.right.square") { [weak self] in
            self?.optionsPanel?.close(); self?.showCharacterImportGuide()
        })
        rows.append(.init(title: "删除角色…", symbol: "trash", opensPage: true, enabled: characterChoices.count > 1) { [weak self] in
            self?.optionsPanel?.close(); self?.chooseCharacterToDelete()
        })
        if let pack = pet.character.pack {
            rows.append(.init(title: "当前角色资料与预览…", symbol: "info.circle", opensPage: true) { [weak self] in
                self?.optionsPanel?.close(); self?.showCharacterPackInfo(pack)
            })
        }
        if !Self.bundledCharacters.allSatisfy(characterChoices.contains) {
            rows.append(.init(title: "恢复内置角色", symbol: "arrow.uturn.backward") { [weak self] in
                self?.optionsPanel?.close(); self?.restoreBundledCharacters()
            })
        }
        return rows
    }

    private func showAnimationCategories() {
        let content = TabbedGlassPanel(title: "动作展示", categories: AnimationPreviewCategory.allCases.map(\.title),
                                       tab: previewCategory.rawValue)
        content.maximumVisibleRows = 6
        content.dismiss = { [weak self] in self?.optionsPanel?.close() }
        content.changeTab = { [weak self, weak content] tab in
            guard let self, let content, let category = AnimationPreviewCategory(rawValue: tab), category != self.previewCategory else { return }
            self.previewCategory = category
            content.update(self.animationPreviewRows(), switchingTabs: true)
            if let panel = self.optionsPanel {
                let display = (self.petScreen?.visibleFrame ?? self.window.frame).insetBy(dx: 8, dy: 8)
                let size = self.tabbedPanelSize(for: content)
                let x = min(max(display.minX, panel.frame.minX), display.maxX - size.width)
                let y = min(max(display.minY, panel.frame.maxY - size.height), display.maxY - size.height)
                self.resizeOptionsPanel(panel, to: NSRect(origin: NSPoint(x: x, y: y), size: size), animated: true)
            }
        }
        content.update(animationPreviewRows())
        openOptionsPanel(content, size: tabbedPanelSize(for: content), interactive: false)
    }

    private func animationPreviewRows() -> [TabbedGlassPanel.Row] {
        previewCategory.items(for: pet.character).map { item in
            .init(title: item.title, symbol: "play.circle") { [weak self] in self?.previewAnimation(tag: item.tag) }
        }
    }

    private func tabbedPanelSize(for view: TabbedGlassPanel) -> NSSize {
        let visible = petScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        return PetPlacement.fit(NSSize(width: 250, height: view.preferredHeight), in: visible, margin: 10)
    }

    private func refreshSettings(switchingTabs: Bool = false) {
        guard let settingsView, let panel = optionsPanel else { return }
        settingsView.update(settingsRows(), switchingTabs: switchingTabs)
        resizeOptionsPanel(panel, to: panelFrame(for: tabbedPanelSize(for: settingsView)), animated: switchingTabs)
    }

    private func resizeOptionsPanel(_ panel: FloatingGlassPanel, to target: NSRect, animated: Bool) {
        guard panel.frame != target else { return }
        if animated && !pet.reduceMotion {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.18
                $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        } else { panel.setFrame(target, display: true) }
    }

    private func showExternalAgents(fromSettings: Bool) {
        let menu = settingsList(title: "外部任务联动", fromSettings: fromSettings)
        menu.update(externalAgentRows(for: menu))
        openOptionsPanel(menu, size: tabbedPanelSize(for: menu), interactive: false)
    }

    private func externalAgentRows(for menu: TabbedGlassPanel) -> [TabbedGlassPanel.Row] {
        var rows = CompanionAgent.allCases.map { agent in
            let enabled = followsCompanion(agent)
            let detail = enabled && agent == .dsh ? (dshEventFile == nil ? "原生会话" : "含桥接") : nil
            return TabbedGlassPanel.Row(title: agent.title, symbol: agent.symbol, isOn: enabled, detail: detail) { [weak self, weak menu] selected in
                guard let self, let menu, selected != self.followsCompanion(agent) else { return }
                UserDefaults.standard.set(selected, forKey: "monitorAgent." + agent.rawValue)
                self.companionScanVersion += 1
                self.lastCompanionScan = .distantPast
                self.scanCompanionTasks()
                menu.update(self.externalAgentRows(for: menu))
                if let panel = self.optionsPanel, self.optionsPage == 9 {
                    self.resizeOptionsPanel(panel, to: self.panelFrame(for: self.tabbedPanelSize(for: menu)), animated: false)
                }
                if selected && agent == .gemini && !AXIsProcessTrusted() { self.requestAccessibility() }
            }
        }
        if followsCompanion(.gemini) && !AXIsProcessTrusted() {
            rows.append(.init(title: "授权 Gemini 网页读取", symbol: "accessibility", accessory: "arrow.up.right.square") { [weak self] in self?.requestAccessibility() })
        }
        rows.append(.init(title: dshEventFile == nil ? "选择 DSH 桥接文件" : "更换 DSH 桥接文件",
                          symbol: "folder", opensPage: true) { [weak self] in self?.configureDSHEvents() })
        return rows
    }

    private func showConnectionCheck(fromSettings: Bool) {
        let content = TabbedGlassPanel(title: "连接自检与授权", categories: ["连接状态", "首次授权"], tab: diagnosticsTab)
        content.changeTab = { [weak self] index in
            guard let self, self.diagnosticsTab != index else { return }
            self.diagnosticsTab = index
            self.refreshDiagnostics(animated: true)
        }
        content.dismiss = { [weak self] in self?.optionsPanel?.close() }
        if fromSettings { content.goBack = { [weak self] in self?.returnToSettings() } }
        diagnosticsView = content
        diagnosticsSignature = ""
        refreshDiagnostics()
        let visible = petScreen?.visibleFrame ?? window.frame
        let width = max(120, min(352, visible.width - 20))
        let size = NSSize(width: width, height: min(tabbedPanelSize(for: content).height, visible.height - 20))
        openOptionsPanel(content, size: size, interactive: false)
        checkNotificationAuthorization()
    }

    private func refreshDiagnostics(animated: Bool = false) {
        guard let content = diagnosticsView else { return }
        typealias Row = TabbedGlassPanel.Row
        func time(_ date: Date?) -> String { date?.formatted(date: .omitted, time: .shortened) ?? "未收到" }
        let axEnabled = AXIsProcessTrusted()
        let musicRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
        let musicStatus = !musicMonitor.enabled ? "未启用" : !musicRunning ? "音乐未运行" :
            musicMonitor.automationDenied ? "自动化未授权" :
            musicMonitor.state == .unavailable ? "暂不可读" : time(musicMonitor.lastSuccessfulRead)
        let notificationsStatus: String
        switch notificationAuthorization {
        case .denied: notificationsStatus = "系统已拒绝"
        case .authorized, .provisional: notificationsStatus = notificationsEnabled ? "已开启" : "已关闭"
        case .notDetermined: notificationsStatus = "未授权"
        default: notificationsStatus = "正在检查"
        }
        let rows: [Row]
        if diagnosticsTab == 0 {
            let codex = codexURL == nil ? "未安装" : !running ? "未运行" : !available ? "活动暂不可读" : "读取于 " + time(lastRead)
            let approvals: String
            if !reviewConnectionWanted { approvals = "未开启" }
            else if pendingItems.contains(where: { !$0.id.question && $0.canRespond && !$0.unconfirmed }) { approvals = "可在桌宠处理" }
            else if pendingItems.contains(where: { !$0.id.question && !$0.unconfirmed }) { approvals = "请回 Codex 处理" }
            else if reviewBridge.isReady { approvals = "本机连接已就绪" }
            else if permissionHook.ready { approvals = "Hook 已就绪" }
            else if nativeReviewAvailable { approvals = "桌面审批已就绪" }
            else if wantsNativeApprovalPermission { approvals = "需要辅助功能授权" }
            else if running && available { approvals = "活动已连接 · 请在 Codex 审批" }
            else { approvals = "审批连接不可用" }
            let questions = pendingItems.contains { $0.id.question && $0.canRespond } ? "可在桌宠回答" :
                pendingItems.contains { $0.id.question && !$0.unconfirmed } ? "请回 Codex 回答" : "最近 " + time(lastQuestionEvent)
            rows = [
                Row(title: "Codex 活动", symbol: "waveform.path", detail: codex) { [weak self] in self?.checkStatus() },
                Row(title: "审批 · " + time(lastApprovalEvent), symbol: "checkmark.shield", detail: approvals, opensPage: true) { [weak self] in self?.explainConnection(.approval) },
                Row(title: "提问 · " + time(lastQuestionEvent), symbol: "questionmark.circle", detail: questions, opensPage: true) { [weak self] in self?.explainConnection(.question) },
                Row(title: "Apple Music", symbol: "music.note", detail: musicStatus, opensPage: true) { [weak self] in self?.explainConnection(.music) },
                Row(title: "待播队列", symbol: "list.bullet", detail: musicQueueSnapshot == .permissionRequired ? "需要辅助功能" : "最近 " + time(lastQueueRead),
                    opensPage: true) { [weak self] in self?.explainConnection(.queue) },
                Row(title: "重新检查", symbol: "arrow.clockwise") { [weak self] in
                    self?.lastReviewConnectAttempt = nil
                    self?.checkStatus()
                    self?.updateNativeApproval(process: self?.codexProcess)
                    self?.musicMonitor.refresh()
                    self?.checkNotificationAuthorization()
                }
            ]
        } else {
            let notifications: Row
            if notificationAuthorization == .authorized || notificationAuthorization == .provisional {
                notifications = Row(title: "系统任务通知", symbol: "bell", isOn: notificationsEnabled) { [weak self] enabled in
                    guard let self, enabled != self.notificationsEnabled else { return }
                    self.toggleTaskNotifications()
                }
            } else {
                notifications = Row(title: "系统任务通知", symbol: "bell", detail: notificationsStatus,
                                    accessory: "arrow.up.right.square") { [weak self] in self?.toggleTaskNotifications() }
            }
            rows = [
                Row(title: "辅助功能", symbol: "accessibility", detail: axEnabled ? "已授权" : "可选 · 桌面审批和队列",
                    accessory: "arrow.up.right.square") { [weak self] in self?.requestAccessibility() },
                Row(title: "Apple Music 自动化", symbol: "music.note", detail: musicStatus,
                    accessory: "arrow.up.right.square") { [weak self] in self?.requestMusicAutomation() },
                notifications
            ]
        }
        let signature = String(diagnosticsTab) + notificationsStatus + rows.map { $0.title + "|" + ($0.detail ?? "") }.joined(separator: "\n")
        guard diagnosticsSignature != signature else { return }
        diagnosticsSignature = signature
        content.update(rows, switchingTabs: animated)
        if let panel = optionsPanel, optionsPage == 8 {
            let visible = petScreen?.visibleFrame ?? window.frame
            let size = NSSize(width: panel.frame.width, height: min(tabbedPanelSize(for: content).height, visible.height - 20))
            resizeOptionsPanel(panel, to: panelFrame(for: size), animated: animated)
        }
    }

    private enum DiagnosticTopic { case approval, question, music, queue }

    private func explainConnection(_ topic: DiagnosticTopic) {
        let alert = NSAlert()
        switch topic {
        case .approval:
            alert.messageText = "Codex 审批"
            alert.informativeText = "收到审批后会记下时间。桌宠能匹配到操作按钮时可在桌宠处理，只有提示时可点击返回对应对话。连接状态不能证明每种审批都能接收。"
        case .question:
            alert.messageText = "Codex 提问"
            alert.informativeText = "需要真实对话发出提问才会更新接收时间。桌宠能识别到可提交的选项时会显示按钮，其余请在对应 Codex 对话里回答。"
        case .music:
            alert.messageText = "Apple Music 自动化"
            alert.informativeText = "先打开 macOS「音乐」，再到「首次授权」点击 Apple Music 自动化。桌宠会查询播放状态来触发系统询问。"
        case .queue:
            alert.messageText = "Apple Music 待播队列"
            alert.informativeText = "播放一首歌后打开胶囊的待播列表，那里会尝试读取实际顺序。读取不到时，某些情况下可通过辅助功能读取「音乐」的待播侧栏。"
        }
        optionsPanel?.close()
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
    }

    private func requestMusicAutomation() {
        let request: () -> Void = { [weak self] in
            guard let self else { return }
            if self.musicMonitor.enabled { self.musicMonitor.retryAutomation() }
            else { self.toggleMusic() }
            self.refreshDiagnostics()
        }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
            if musicMonitor.automationDenied {
                openPrivacySettings("Privacy_Automation")
            }
            request()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                guard error == nil else { return }
                DispatchQueue.main.async(execute: request)
            }
        }
    }

    private func openPrivacySettings(_ section: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + section) else { return }
        NSWorkspace.shared.open(url)
    }

    private func checkNotificationAuthorization() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                self?.notificationAuthorization = status
                self?.refreshDiagnostics()
            }
        }
    }

    private func toggleTaskNotifications() {
        if notificationsEnabled {
            UserDefaults.standard.set(false, forKey: "taskSystemNotifications")
            removeResolvedNotifications(active: [])
            refreshDiagnostics()
            return
        }
        if notificationAuthorization == .denied,
           let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                if granted { UserDefaults.standard.set(true, forKey: "taskSystemNotifications") }
                self?.checkNotificationAuthorization()
            }
        }
    }

    private func settingsRows() -> [TabbedGlassPanel.Row] {
        typealias Row = TabbedGlassPanel.Row
        func toggle(_ title: String, _ icon: String, _ enabled: Bool, detail: String? = nil,
                    _ change: @escaping (Bool) -> Void) -> Row {
            Row(title: title, symbol: icon, isOn: enabled, detail: detail, change: change)
        }
        func page(_ title: String, _ icon: String, _ id: Int, detail: String? = nil) -> Row {
            Row(title: title, symbol: icon, detail: detail, opensPage: true) { [weak self] in
                self?.presentOptionsPage(id, fromSettings: true)
            }
        }
        switch settingsTab {
        case 0:
            return [toggle("显示胶囊控制栏", "capsule", controls) { [weak self] enabled in
                        guard let self, self.controls != enabled else { return }
                        self.toggleControls()
                        self.refreshSettings()
                    },
                    toggle("清透玻璃", "circle.lefthalf.filled", clearPanel) { [weak self] enabled in
                        guard let self, self.clearPanel != enabled else { return }
                        self.toggleGlass()
                        self.refreshSettings()
                    },
                    page("玻璃透明度", "slider.horizontal.3", 6)]
        case 1:
            var rows = [toggle("自主移动", "figure.walk", wanderEnabled) { [weak self] enabled in
                guard let self, self.wanderEnabled != enabled else { return }
                self.toggleWander()
                self.refreshSettings()
            }]
            if pet.character == .dragon {
                rows.append(toggle("鼠标方向跟随", "cursorarrow", follow) { [weak self] enabled in
                    guard let self, self.follow != enabled else { return }
                    self.toggleFollow()
                    self.refreshSettings()
                })
            }
            rows.append(toggle("随 Apple Music 唱歌", "music.note", musicMonitor.enabled,
                               detail: musicMonitor.enabled && musicMonitor.state == .unavailable ? "连接不可用" : nil) { [weak self] enabled in
                guard let self, self.musicMonitor.enabled != enabled else { return }
                self.toggleMusic()
                self.refreshSettings()
            })
            rows.append(toggle("提示音", "speaker.wave.2", noticeSounds.enabled) { [weak self] enabled in
                guard let self else { return }
                self.noticeSounds.enabled = enabled
                self.refreshSettings()
            })
            if available && running, let id = activity.working.first?.id, keepAwake.session == nil {
                rows.append(Row(title: "陪跑到任务结束", symbol: "moon") { [weak self] in
                    self?.startTaskAwake(chatID: id)
                    self?.refreshSettings()
                })
            }
            return rows
        default:
            var rows = [page("连接自检与授权", "stethoscope", 8),
                        page("外部任务联动", "link", 9),
                        page("额度来源", "chart.bar.xaxis", 10, detail: "\(enabledQuotaProviders.count) 个开启"),
                        page("数据管理", "externaldrive", 2),
                        page("闲聊设置", "bubble.left", 4)]
            if NativeApprovalBridge.enabled && !nativeApproval.trusted {
                rows.append(Row(title: "开启审批辅助功能权限", symbol: "checkmark.shield") { [weak self] in self?.openAccessibilitySettings() })
            }
            if reviewBridge.isEnabled || (NativeApprovalBridge.enabled && reviewConnectionWanted) {
                rows.append(Row(title: "断开本机审批连接", symbol: "link") { [weak self] in self?.disconnectReview(); self?.refreshSettings() })
            }
            rows.append(Row(title: "检查更新", symbol: "arrow.down.circle") { [weak self] in
                self?.optionsPanel?.close()
                DispatchQueue.main.async { [weak self] in self?.checkForUpdate() }
            })
            return rows
        }
    }

    private func openOptionsPanel(_ body: NSView, size: NSSize, interactive: Bool) {
        body.frame = NSRect(origin: .zero, size: size)
        let floating = FloatingGlassPanel(contentRect: panelFrame(for: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floating.isReleasedWhenClosed = false; floating.isOpaque = false; floating.backgroundColor = .clear; floating.hasShadow = true
        floating.level = .floating; floating.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        if body is TabbedGlassPanel || optionsPage == 10 {
            floating.contentView = makeCommandGlass(content: body, clear: clearPanel)
        } else {
            floating.contentView = makeGlass(content: body, radius: 16, clear: clearPanel, textSurface: true,
                                             tintStrength: 0, interactiveEffect: interactive)
        }
        floating.onCancel = { [weak floating] in floating?.close() }; floating.delegate = self; optionsPanel = floating
        showOptionsWindow(floating)
    }

    private func showOptionsWindow(_ floating: FloatingGlassPanel) {
        floating.makeKeyAndOrderFront(nil)
        if !pet.reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.55
            fade.toValue = 1
            fade.duration = 0.16
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            floating.contentView?.layer?.add(fade, forKey: "optionsReveal")
        }
    }

    func showMenu(event: NSEvent, view: NSView) {
        showMenu(at: view.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation)
    }

    private func showMenu(at pointer: NSPoint) {
        if let petMenuPanel, petMenuPanel.isVisible { petMenuPanel.close(); return }
        let menu = makeMenu()
        let content = PetContextMenuView(items: menu.items)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: pointer.x, y: pointer.y, width: 800, height: 600)
        let size = content.frame.size
        let anchor = PetPlacement.menuAnchor(size: size, pointer: pointer, visible: visible)
        let surface = makeCommandGlass(content: content, clear: clearPanel)
        let panel = makeFilePanel(parent: window, content: surface) { [weak self] in self?.petMenuPanel?.close() }
        panel.setFrame(NSRect(x: anchor.x, y: anchor.y - size.height, width: size.width, height: size.height), display: false)
        panel.hasShadow = true
        panel.delegate = self
        panel.onPreviewKey = { [weak content] event in content?.handleKey(event) ?? false }
        content.perform = { [weak panel] item in
            guard let action = item.action else { return }
            panel?.close()
            NSApp.sendAction(action, to: item.target, from: item)
        }
        petMenuPanel = panel
        showOptionsWindow(panel)
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak panel] event in
            if let panel, event.window !== panel { panel.close() }
            return event
        }) { petMenuClickMonitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak panel] _ in panel?.close() }) {
            petMenuClickMonitors.append(global)
        }
    }

    private func activateCharacter(_ next: PetCharacter) {
        guard next != pet.character else { return }
        stopWander()
        let home = idleSlide?.home ?? restingAnchor
        cancelIdleSlideForDrag()
        preview = nil
        packPreviewUntil = nil
        chatController?.onState = nil
        chatController?.cancel()
        chatController = nil
        lastChatReply = nil
        dismissChatBubble()
        composer?.setChatBusy(false)
        let defaults = UserDefaults.standard
        pet.setCharacter(next)
        size = next.savedSize(in: defaults)
        defaults.set(next.rawValue, forKey: "petCharacter")
        layoutWindow(requestedAnchor: home)
        savePosition()
        configureCursorTimer()
        refreshAnimation()
    }

    private func showCharacterImportGuide() {
        if let url = Bundle.main.url(forResource: "Perch-角色包导入教程", withExtension: "md"), NSWorkspace.shared.open(url) { return }
        let alert = NSAlert()
        alert.messageText = "角色包导入"
        alert.informativeText = "角色文件夹内需要 manifest.json 和 idle/000.png。其他动作通过 manifest.json 的 actions 指定，帧文件按 000.png、001.png 顺序编号。每帧为 384 × 416 的透明 PNG。"
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func chooseCharacterToDelete() {
        let choices = characterChoices
        guard !managingCharacter, choices.count > 1 else { return }
        let alert = NSAlert()
        alert.messageText = "选择要删除的角色"
        let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 256, height: 28), pullsDown: false)
        let duplicates = Dictionary(grouping: choices, by: \.title).filter { $0.value.count > 1 }
        for character in choices {
            menu.addItem(withTitle: duplicates[character.title] == nil ? character.title : "\(character.title)（\(character.rawValue)）")
        }
        if let index = choices.firstIndex(of: pet.character) { menu.selectItem(at: index) }
        alert.accessoryView = menu
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, choices.indices.contains(menu.indexOfSelectedItem) else { return }
        deleteCharacter(choices[menu.indexOfSelectedItem])
    }

    private func deleteCharacter(_ character: PetCharacter) {
        guard !managingCharacter, characterChoices.count > 1, characterChoices.contains(character) else { return }
        let pack = character.isBundled ? nil : character.pack
        let alert = NSAlert()
        alert.messageText = "删除「\(character.title)」？"
        alert.informativeText = pack == nil ? "这个内置角色会从角色列表移除，可以用「恢复内置角色」找回。"
            : "桌宠使用的本地角色包会移到废纸篓。你最初导入的文件夹仍可使用。"
        alert.addButton(withTitle: pack == nil ? "从列表移除" : "移到废纸篓")
        alert.addButton(withTitle: "取消")
        alert.buttons[0].hasDestructiveAction = true
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        func removeFromList() {
            characterChoices.removeAll { $0 == character }
            if pet.character == character, let replacement = characterChoices.first {
                activateCharacter(replacement)
            }
        }
        guard let pack else {
            let defaults = UserDefaults.standard
            let hidden = Set(defaults.stringArray(forKey: Self.hiddenCharactersKey) ?? [])
            defaults.set(hidden.union([character.rawValue]).sorted(), forKey: Self.hiddenCharactersKey)
            removeFromList()
            return
        }
        managingCharacter = true
        characterManagementQueue.async { [weak self] in
            let result = Result { try pack.moveToTrash() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.managingCharacter = false
                switch result {
                case .success: removeFromList()
                case .failure(let error):
                    let failure = NSAlert()
                    failure.messageText = "无法删除角色包"
                    failure.informativeText = error.localizedDescription
                    failure.runModal()
                }
            }
        }
    }

    private func restoreBundledCharacters() {
        UserDefaults.standard.removeObject(forKey: Self.hiddenCharactersKey)
        characterChoices = Self.bundledCharacters + characterChoices.filter { !$0.isBundled }
    }

    private func chooseCharacterPack() {
        guard !managingCharacter else { return }
        let open = NSOpenPanel()
        open.title = "导入角色包"
        open.message = "请选择直接包含 manifest.json 和 idle 文件夹的角色包。若收到的是 ZIP，请先在访达解压。"

        open.prompt = "导入"
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        open.begin { [weak self] response in
            guard let self, response == .OK, let folder = open.url else { return }
            self.managingCharacter = true
            self.characterManagementQueue.async { [weak self] in
                let result = Result { try CharacterPack.install(from: folder) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.managingCharacter = false
                    switch result {
                    case .success(let pack):
                        self.characterChoices.append(.imported(pack))
                        self.activateCharacter(.imported(pack))
                        self.showCharacterPackInfo(pack)
                    case .failure(let error):
                        let alert = NSAlert()
                        alert.messageText = "角色包导入失败"
                        alert.informativeText = error.localizedDescription
                        NSApp.activate(ignoringOtherApps: true)
                        alert.runModal()
                    }
                }
            }
        }
    }

    private func showCharacterPackInfo(_ pack: CharacterPack) {
        let alert = NSAlert()
        alert.messageText = pack.title
        let names = PackMotion.allCases.filter { pack.clip($0) != nil }.map(\.title).joined(separator: "、")
        alert.informativeText = "作者  \(pack.manifest.author)\n许可  \(pack.manifest.license)\n动作  \(names)"
        let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 112, height: 120))
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.image = NSImage(contentsOf: pack.previewURL)
        alert.accessoryView = preview
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func previewAnimation(tag: Int) {
        optionsPanel?.close(); optionsPanel = nil
        guard !pet.dragging, !taskMotionActive else { return }
        if let pack = pet.character.pack {
            guard PackMotion.allCases.indices.contains(tag) else { return }
            let motion = PackMotion.allCases[tag]
            guard let clip = pack.clip(motion) else { return }
            stopWander()
            packPreviewUntil = Date().addingTimeInterval(Double(clip.frames) / Double(clip.fps))
            pet.playPack(motion, force: true)
            return
        }
        if pet.character == .jiyingying {
            guard let motion = JiyingMotion(rawValue: tag) else { return }
            if let home = idleSlide?.home {
                cancelIdleSlideForDrag()
                layoutWindow(requestedAnchor: home)
            }
            stopWander()
            pet.characterGreetedOnHover = pet.hovered
            let sequence = motion == .lift ? JiyingMotion.liftPreview : nil
            preview = (tag, Date().addingTimeInterval(Double(sequence?.count ?? motion.frameCount) / 24))
            pet.playCharacter(motion, repeatLoop: false, force: true, sequence: sequence)
            return
        }
        guard tag != 3, (0..<labels.count + idleLabels.count).contains(tag) else { return }
        let duration: TimeInterval
        if tag >= labels.count {
            duration = max(6.1, Double(idleActions[tag - labels.count].frames) / 24 + 0.05)
        } else {
            duration = tag == 4 || tag == 8 ? 10.1 : 8
        }
        preview = (tag < labels.count ? tag : 0, Date().addingTimeInterval(duration))
        pet.hovered = false
        if tag >= labels.count { pet.playIdleVariant(tag - labels.count) } else { refreshAnimation() }
    }
    @objc private func refreshSource() { checkStatus() }
    @objc private func chooseSource() {
        let dialog = NSOpenPanel()
        dialog.title = "选择 Codex 本机数据文件夹"
        dialog.prompt = "选择"
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.allowsMultipleSelection = false
        dialog.showsHiddenFiles = true
        dialog.directoryURL = reader.root
        NSApp.activate(ignoringOtherApps: true)
        dialog.begin { [weak self] result in
            guard result == .OK, let url = dialog.url else { return }
            self?.setSource(url)
        }
    }
    @objc private func resetSource() { setSource(nil) }
    private func setSource(_ url: URL?) {
        UserDefaults.standard.set(url?.path, forKey: "activityFolder")
        reader = .local(override: url)
        sourceRevision += 1
        isReading = false
        lastRead = nil
        available = false
        outcome = nil
        completedQuota = nil
        completionFiles = []
        if case .task = keepAwake.session { keepAwake.stop() }
        completionInbox.reset()
        pendingInbox.reset()
        pendingItems.removeAll()
        soundedReviewPrompts.removeAll()
        observedReviewKeys.removeAll()
        reminderSources.removeAll()
        lastApprovalEvent = nil
        lastQuestionEvent = nil
        scheduleReminderWake()
        taskFileResults?.reset()
        trackedQuotas.removeAll()
        lastActiveQuotaCheck = .distantPast
        unread.removeAll()
        activity = ActivitySnapshot(chats: [])
        stateText = "正在读取本机活动"
        updateProgress()
        updatePanel()
        checkStatus()
    }

    @objc func toggleGlass() {
        clearPanel.toggle()
        UserDefaults.standard.set(clearPanel, forKey: "clearPanel")
        taskFileResults?.clear = clearPanel
        for surface in glassSurfaces { setGlassStyle(surface, clear: clearPanel) }
    }

    private var glassSurfaces: [NSView] {
        let surfaces: [NSView?] = [bar, headGlass, headBackGlass, quotaNoticeOverlay?.glass, reviewGlass ?? panel?.contentView,
                                   chatBubble?.contentView, optionsPanel?.contentView, petMenuPanel?.contentView, fileShelfEntryGlass,
                                   fileShelfSeedGlass, fileShelfNeckGlass,
                                   fileShelfPanel?.contentView?.subviews.first, fileShelfPreviewPanel?.contentView,
                                   conversionHint, conversionPanel?.contentView?.subviews.first, shelfFeedback?.panel.contentView]
        return surfaces.compactMap { $0 } + extraTaskCards.values.map { $0.1 } + (taskFileResults?.glassSurfaces ?? [])
    }

    @objc private func adjustGlassTransparency(_ slider: NSSlider) {
        let value = slider.doubleValue
        guard value != GlassTransparency.value else { return }
        GlassTransparency.value = value
        for surface in glassSurfaces { setGlassTransparency(surface, value: value) }
    }

    @objc func toggleFollow() {
        follow.toggle()
        UserDefaults.standard.set(follow, forKey: "follow")
        configureCursorTimer()
    }
    @objc private func resizeSlider(_ sender: NSSlider) {
        let range = pet.character.sizeRange
        let next = CGFloat(min(range.upperBound, max(range.lowerBound, sender.doubleValue)))
        guard next != size else { return }
        size = next
        pet.character.saveSize(next, in: .standard)
        layoutWindow()
        savePosition()
    }
    @objc func resetPosition() {
        if let screen = NSScreen.main {
            cancelIdleSlideForDrag()
            let visible = screen.visibleFrame
            layoutWindow(requestedAnchor: NSPoint(x: visible.maxX - size / 2 - 40,
                                                 y: visible.minY + 40 + (controls ? 31 : 0)), on: screen)
            savePosition()
        }
    }
    func dragPet(to anchor: NSPoint, pointer: NSPoint) {
        if pet.character == .jiyingying { preview = nil }
        if reviewPanel == nil { panel?.close() }
        layoutWindow(requestedAnchor: anchor, on: screenForPet(at: pointer))
    }
    func windowDidMove(_ notification: Notification) {
        guard let changed = notification.object as? NSWindow, changed === window else { return }
        // Options panels are separate windows; keep them attached to the pet
        // and inside the current screen while the user drags or it wanders.
        repositionOptionsPanel()
        positionReviewCard(); positionChatBubble()
        repositionFileShelfPanel()
        repositionConversionPanel()
        positionTaskFileResults()
    }
    private func repositionOptionsPanel(force: Bool = false) {
        guard let optionsPanel, optionsPanel.isVisible else { return }
        let isSlider = optionsPage == 0 || optionsPage == 6
        // Hold slider panels still during drags. Move the entire panel once
        // at the end so neither its glass nor its slider needs to resize.
        guard !isSlider || (force && !pet.dragging) else { return }
        let origin = panelFrame(for: optionsPanel.frame.size).origin
        if optionsPanel.frame.origin != origin { optionsPanel.setFrameOrigin(origin) }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard window != nil else { return }; layoutWindow()
        repositionOptionsPanel(force: true)
        if let panel, panel.isVisible, reviewPanel == nil { panel.setFrame(panelFrame(for: panel.frame.size), display: true) }
    }
    func windowDidChangeScreen(_ notification: Notification) {
        guard let changed = notification.object as? NSWindow, changed === window else { return }
        positionReviewCard(); positionChatBubble()
        repositionFileShelfPanel()
        repositionConversionPanel()
        positionTaskFileResults()
        if let panel, panel.isVisible, reviewPanel == nil { panel.setFrame(panelFrame(for: panel.frame.size), display: true) }
        repositionOptionsPanel()
    }
    func finishDrag() {
        repositionOptionsPanel(force: true)
        savePosition()
        presentPendingReview()
    }
    func savePosition() {
        let anchor = idleSlide?.home ?? restingAnchor ?? petAnchor
        UserDefaults.standard.set([anchor.x - size / 2, anchor.y - (controls ? 31 : 0)], forKey: "position")
    }
    func applicationWillTerminate(_ notification: Notification) {
        keepAwake.didChange = nil
        keepAwake.stop()
    }

    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
