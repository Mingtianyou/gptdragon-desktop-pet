import AppKit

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
] + [
    (label: "翅膀接纸星", asset: "dragon-paperstar", frames: 192),
    (label: "尾巴抓球", asset: "dragon-ball", frames: 192),
    (label: "布丁阿巴阿巴", asset: "dragon-pudding", frames: 192),
].filter { hasCompleteAnimation($0.asset, frames: $0.frames) }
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
        case .jiyingying: return AppEdition.isPublic ? "莹莹" : "莹莹"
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
    case idle, work, movement, interaction, music

    var title: String {
        switch self {
        case .idle: return "待机"
        case .work: return "工作"
        case .movement: return "移动"
        case .interaction: return "互动"
        case .music: return "音乐"
        }
    }

    func items(for character: PetCharacter) -> [(title: String, tag: Int)] {
        if let pack = character.pack {
            let motions: [PackMotion]
            switch self {
            case .idle: motions = [.idle]
            case .work: motions = [.work, .blocked, .wait, .complete]
            case .movement: motions = [.left, .right]
            case .interaction: motions = [.greet, .lift]
            case .music: motions = [.sing]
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
            case .movement: motions = JiyingMotion.allCases.filter { $0.travel != nil && $0.isAvailable }
            case .interaction: motions = JiyingMotion.allCases.filter { $0.isGreeting || $0 == .lift }
            case .music: motions = [.sing, .singEncore, .listen]
            }
            return motions.map { ($0.title, $0.rawValue) }
        }
        switch self {
        case .idle: return [(labels[0], 0)] + idleLabels.enumerated().map { ($0.element, labels.count + $0.offset) }
        case .work: return [7, 5, 6, 8].map { (labels[$0], $0) }
        case .movement: return [("跑动（向右）",1),("跑动（向左）",2),("轻快走路（向左）",101),("轻快走路（向右）",102)]
        case .music: return [("唱歌",103),("戴耳机 · 抱尾巴",104)]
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
    private var clickAction: (motion: PetClickMotion, started: TimeInterval, artwork: PetClickMotion.Artwork)?
    private var previousClickMotion: [Bool: PetClickMotion] = [:]
    private lazy var dragonClickMotions = PetClickMotion.available(jiyingying: false)
    private lazy var yingyingClickMotions = PetClickMotion.available(jiyingying: true)
    private var dragonIdleStarted = ProcessInfo.processInfo.systemUptime
    var isPlayingClickAction: Bool { clickAction != nil }
    private(set) var character = PetCharacter.dragon
    private(set) var packMotion: PackMotion = .idle
    private var packStarted: TimeInterval = 0
    private var characterActionStarted: TimeInterval = 0
    private(set) var characterMotion: JiyingMotion = .idle
    private var characterStartFrame = 0
    private var characterFrameSequence: [Int]?
    private var characterRepeating = true
    private var characterRate = 24.0
    private(set) var characterInOutro = false
    private var previousCharacterIdle: JiyingMotion?
    private var previousDragonIdle: Int?
    var row = 0, frameIndex = 0
    private var gaze = PetGazePlayback()
    private var gazeFrame: Int?
    private var pendingGazeCrossfade = false
    private lazy var gazeAssets: Set<String> = Set(["dragon-gaze", "jiyingying-gaze"].filter { name in
        (0..<PetGazePlayback.atlasStripCount).allSatisfy { strip in
            Bundle.main.url(forResource: String(format: "%03d", strip), withExtension: "png",
                            subdirectory: "Actions/" + name) != nil
        }
    })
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
    private var actionFrameCount = 145
    private var singingEndStarted: TimeInterval?
    private var singingEndFrame = 0
    private var dragonSong = "sing"
    private var musicLoop: Range<Int> { dragonSong == "sing" ? 81..<148 : 80..<161 }
    var isDragonWalking: Bool { (idleVariant ?? 0) >= idleLabels.count + 2 }
    func walkDragon(left: Bool) { beginAction(idleLabels.count + (left ? 2 : 3)) }
    func cancelDragonWalk() { if isDragonWalking { finishAction() } }
    var isEndingSong: Bool { idleVariant == idleLabels.count && singingEndStarted != nil }
    var isReturningCarry: Bool { false }
    var idleVariant: Int?
    private var idleJoinOffered = false
    private var nextIdle = Date().addingTimeInterval(Double.random(in: AmbientIdleTiming.interval(jiyingying: false))) {
        didSet { idleJoinOffered = false }
    }
    private var gazeAsset: String? {
        let name: String
        switch character {
        case .dragon: name = "dragon-gaze"
        case .jiyingying: name = "jiyingying-gaze"
        default: return nil
        }
        return gazeAssets.contains(name) ? name : nil
    }
    var supportsGaze: Bool { gazeAsset != nil }
    var canFollowCursor: Bool { isPlainIdle && supportsGaze }
    var gazeTarget: Int? { gaze.target }
    var isFollowingGaze: Bool { gaze.isFollowing }

    func aimGaze(_ turn: Int?) {
        guard canFollowCursor else { clearGaze(); return }
        let now = ProcessInfo.processInfo.systemUptime
        let wasMoving = gaze.isMoving
        gaze.steer(to: turn, now: now)
        prefetchGaze(after: now)
        if !wasMoving && gaze.isMoving { schedule() }
    }

    private func prefetchGaze(after now: TimeInterval) {
        guard gaze.isMoving, let asset = gazeAsset else { return }
        var upcoming = gaze
        if let frame = upcoming.frame(now: now + 1.0 / 30) {
            sprites.prefetchAction(asset, frame: frame)
        }
    }

    func clearGaze() {
        gaze = PetGazePlayback()
        if gazeFrame != nil {
            gazeFrame = nil
            needsDisplay = true
        }
    }

    private var isPlainIdle: Bool {
        guard !pausedForPower, !reduceMotion, !dragging,
              clickAction == nil, shelfAction == nil else { return false }
        return character == .jiyingying ? characterMotion == .idle
            : character == .dragon && row == 0 && idleVariant == nil
    }

    private var canJoinAmbientAction: Bool {
        isPlainIdle && !hovered && !gaze.isFollowing && AmbientIdleTiming.canJoin(frame: frameIndex, waited: Date().timeIntervalSince(nextIdle),
                                                  jiyingying: character == .jiyingying)
    }

    // A reaction affects the next pause, never the weights of the random action groups.
    private var cadence: (until:Date, factor:Double)?
    func rememberInteraction(factor:Double, seconds:Double) {
        guard !reduceMotion else {return}
        cadence=(Date().addingTimeInterval(seconds),factor)
        if isPlainIdle && nextIdle > Date() {
            nextIdle=Date().addingTimeInterval(max(6,nextIdle.timeIntervalSinceNow*factor))
        }
    }

    private func scheduleNextIdle(after duration: TimeInterval = 0) {
        let level = PetActivityLevel.current(for: character.rawValue)
        let range = AmbientIdleTiming.interval(jiyingying: character == .jiyingying, level: level)
        let factor = cadence.flatMap { $0.until > Date() ? $0.factor:nil } ?? 1
        nextIdle = Date().addingTimeInterval(duration + Double.random(in: range)*factor)
    }

    func refreshIdleCadence() {
        scheduleNextIdle()
    }

    func postponeAmbientIdle(until time: Date) {
        if nextIdle < time { nextIdle = time }
    }
    var reduceMotion = false {
        didSet {
            if reduceMotion {
                clearGaze()
                clickAction = nil
                idleVariant = nil
                sprites.releaseIdle()
            }
            frameIndex = character == .jiyingying ? (characterMotion == .work ? JiyingMotion.work.frameCount - 1 : 0)
                : (row == 7 ? 102 : ((row == 5 || row == 6) ? approvalAnimationFrame(row: row, tick: 0) : 0))
            if character.pack != nil { frameIndex = 0 }
            updateHeadInset()
            needsDisplay = true
            schedule()
        }
    }
    var pausedForPower = false {
        didSet {
            guard pausedForPower != oldValue else { return }
            if pausedForPower {
                clearGaze()
                timer?.invalidate()
                timer = nil
                frameDeadline = 0
                stopShelfAction()
                SpriteRows.clearActionCache()
            } else {
                frameDeadline = 0
                prefetchClickMotions()
                needsDisplay = true
                schedule()
            }
        }
    }
    var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled {
        didSet {
            guard lowPowerMode != oldValue else { return }
            if !pausedForPower { schedule() }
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
        prefetchClickMotions()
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
            if !pausedForPower { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
            let timer = Timer(timeInterval: 0.8, repeats: false) { [weak self] _ in self?.shelfReactionBadge.isHidden = true }
            shelfReactionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        guard !reduceMotion, !dragging, !pausedForPower, animate else { return }
        if shelfAction == nil, approaching || delivered {
            guard character.pack == nil else { return }
            let action = ShelfReceivePlayback(jiyingying: character == .jiyingying)
            guard Bundle.main.url(forResource: "000", withExtension: "png", subdirectory: "Actions/" + action.asset) != nil
            else { return }
            stopClickAction()
            shelfAction = action
            sprites.prefetchAction(action.asset, frame: 0)
            sprites.prefetchAction(action.asset, frame: action.success)
            let tick = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] tick in
                guard let self, var action = self.shelfAction else { tick.invalidate(); return }
                guard action.advance() else {
                    self.stopShelfAction()
                    self.row = 0
                    self.clearGaze()
                    self.idleVariant = nil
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

    private func prefetchClickMotions() {
        guard character == .dragon || character == .jiyingying else { return }
        let jiyingying = character == .jiyingying
        let motions = jiyingying ? yingyingClickMotions : dragonClickMotions
        if !motions.isEmpty {
            let bounce = PetClickMotion.bounceAsset(jiyingying: jiyingying)
            for frame in stride(from: 0, to: PetClickMotion.bounceFrames, by: 4) { sprites.prefetchAction(bounce, frame: frame) }
        }
        for motion in motions {
            sprites.prefetchAction(motion.rawValue, frame: 0)
        }
    }

    func playClickAction() -> Bool {
        guard !dragging, !reduceMotion, !pausedForPower, shelfAction == nil else { return false }
        if let pack = character.pack {
            guard pack.clip(.greet) != nil, packMotion == .idle || packMotion == .greet else { return false }
            if packMotion == .idle { playPack(.greet) }
            return true
        }
        if clickAction != nil { return true }
        let jiyingying = character == .jiyingying
        let dragonInterruptible = row == 4 || (row == 0 && (idleVariant == nil || (idleVariant ?? 0) < idleLabels.count))
        let jiyingInterruptible = characterMotion == .idle || characterMotion.isGreeting || characterMotion.isIdleAction
        guard jiyingying ? jiyingInterruptible : dragonInterruptible else { return false }
        let motions = jiyingying ? yingyingClickMotions : dragonClickMotions
        let choices = motions.filter { $0 != previousClickMotion[jiyingying] }
        guard let motion = choices.randomElement() ?? motions.first,
              let artwork = motion.artwork(elapsed: 0) else { return false }
        previousClickMotion[jiyingying] = motion
        clickAction = (motion, ProcessInfo.processInfo.systemUptime, artwork)
        if jiyingying { restartCharacterIdle() }
        else {
            setRow(0)
            idleVariant = nil
        }
        clearGaze()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        frameIndex = 0
        sprites.prefetchAction(motion.rawValue, frame: 0)
        needsDisplay = true
        schedule()
        return true
    }

    func stopClickAction() {
        guard clickAction != nil else { return }
        clickAction = nil
        scheduleNextIdle()
        if character == .jiyingying {
            restartCharacterIdle()
        } else {
            dragonIdleStarted = ProcessInfo.processInfo.systemUptime
            frameIndex = 0
            sprites.prefetchAction("idle", frame: 0)
            needsDisplay = true
            schedule()
        }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let onShowContextMenu else { return false }
        DispatchQueue.main.async { onShowContextMenu() }
        return true
    }
    func setCharacter(_ next: PetCharacter) {
        cadence=nil
        guard next != character else { return }
        stopShelfAction()
        stopClickAction()
        SpriteRows.clearActionCache()
        character = next
        scheduleNextIdle()
        dragonIdleStarted = ProcessInfo.processInfo.systemUptime
        row = 0
        idleVariant = nil
        singingEndStarted = nil
        clearGaze()
        hovered = false
        setAccessibilityLabel(next.title)
        prefetchClickMotions()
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

    func playCharacter(_ motion: JiyingMotion, from start: Int = 0,
                       repeatLoop: Bool = true, force: Bool = false, notifyHead: Bool = true,
                       sequence: [Int]? = nil) {
        guard force || motion != characterMotion || repeatLoop != characterRepeating else { return }
        if motion != .idle { clearGaze() }
        let previous = characterMotion
        let canvasChanged = motion.extraCanvasHeight != previous.extraCanvasHeight ||
            motion.visibleInk != previous.visibleInk
        characterMotion = motion
        characterStartFrame = start
        characterFrameSequence = sequence
        characterRepeating = repeatLoop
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
        guard character == .jiyingying, canJoinAmbientAction else { return nil }
        return JiyingMotion.randomIdleAction(excluding: previousCharacterIdle)
    }

    func startCharacterIdle(_ motion: JiyingMotion) {
        previousCharacterIdle = motion
        scheduleNextIdle(after: Double(motion.frameCount) / 24)
        playCharacter(motion, repeatLoop: false)
    }

    func endCharacterMotion(from frame: Int, fps: Double = 24) {
        guard !characterInOutro else { return }
        if reduceMotion { restartCharacterIdle(); return }
        playCharacter(characterMotion, from: frame, repeatLoop: false, force: true)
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
        if row != value || (value != 0 && idleVariant != nil) {
            let previousRow = row
            idleVariant = nil; sprites.releaseIdle(); row = value; frameIndex = 0
            clearGaze()
            if value == 0 { dragonIdleStarted = ProcessInfo.processInfo.systemUptime }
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
        row = 0; idleVariant = variant; frameIndex = 0
        clearGaze()
        actionStarted = ProcessInfo.processInfo.systemUptime
        sprites.prefetchAction(actionName(variant), frame: 0)
        needsDisplay = true; schedule()
    }
    private func actionName(_ variant: Int) -> String {
        if variant == idleLabels.count + 1 { return "lift" }
        if variant == idleLabels.count { return dragonSong }
        if variant == idleLabels.count + 2 { return "dragon-walk-left" }
        if variant == idleLabels.count + 3 { return "dragon-walk-right" }
        return idleActions[variant].asset
    }
    func maybeIdle() {
        guard character == .dragon, canJoinAmbientAction else { return }
        let choices = idleActions.indices.filter { $0 != previousDragonIdle }
        guard let variant = choices.randomElement() else { return }
        previousDragonIdle = variant
        scheduleNextIdle(after: Double(idleActions[variant].frames) / 24)
        playIdleVariant(variant)
    }

    func playEntranceOrGreet() {
        guard !dragging, !reduceMotion, !pausedForPower else { return }
        clearGaze()
        if clickAction != nil { stopClickAction() }
        if character == .jiyingying {
            previousCharacterIdle = .phase
            scheduleNextIdle(after: Double(JiyingMotion.phase.frameCount) / 24)
            playCharacter(.phase, repeatLoop: false, force: true)
        } else if character == .dragon {
            if let star = idleActions.firstIndex(where: { $0.asset == "starcatch" }) {
                previousDragonIdle = star
                scheduleNextIdle(after: Double(idleActions[star].frames) / 24)
                playIdleVariant(star)
            } else {
                _ = playClickAction()
            }
        }
    }

    func playPostWorkRelax(longSession:Bool = false) {
        guard !dragging, !reduceMotion, !pausedForPower, clickAction == nil, shelfAction == nil else { return }
        if character == .jiyingying, characterMotion == .idle {
            let pool: [JiyingMotion] = (longSession ? [JiyingMotion.book,.nod] : [.nod,.blueFlame]).filter { $0.isAvailable && $0 != previousCharacterIdle }
            if let motion = pool.randomElement() {
                startCharacterIdle(motion)
            }
        } else if character == .dragon, row == 0, idleVariant == nil {
            let pool = idleActions.indices.filter { (longSession ? ["hair","tail"]:["happy","tail"]).contains(idleActions[$0].asset) && $0 != previousDragonIdle }
            if let variant = pool.randomElement() {
                previousDragonIdle = variant
                scheduleNextIdle(after: Double(idleActions[variant].frames) / 24)
                playIdleVariant(variant)
            }
        }
    }
    @discardableResult
    func playRandomIdleForGreeting() -> Bool {
        guard character == .dragon, !dragging, !reduceMotion, !pausedForPower,
              clickAction == nil, shelfAction == nil, row == 0, idleVariant == nil else { return false }
        let choices = idleActions.indices.filter { $0 != previousDragonIdle }
        guard let variant = choices.randomElement() else { return false }
        previousDragonIdle = variant
        scheduleNextIdle(after: Double(idleActions[variant].frames) / 24)
        playIdleVariant(variant)
        return true
    }
    func pickCharacterIdleForGreeting() -> JiyingMotion? {
        guard character == .jiyingying, !dragging, !reduceMotion, !pausedForPower,
              clickAction == nil, shelfAction == nil, characterMotion == .idle else { return nil }
        return JiyingMotion.randomIdleAction(excluding: previousCharacterIdle)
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
    func playSinging(listening: Bool, preview: Bool = false) {
        let requested = listening ? "dragon-listen" : "sing"
        if preview {
            dragonSong = requested
            beginAction(idleLabels.count)
            stopSinging()
            return
        }
        if idleVariant == idleLabels.count && dragonSong != requested {
            stopSinging()
            return
        }
        dragonSong = requested
        if idleVariant == idleLabels.count {
            if singingEndStarted != nil {
                // Resume the singing loop if music starts again during the outro.
                let resumeFrame = min(frameIndex, musicLoop.upperBound - 1)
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
        let idleFrame = idleVariant.flatMap { index in
            idleActions.indices.contains(index) ? AmbientIdleTiming.dragonReturnFrames[idleActions[index].asset] : nil
        } ?? 0
        singingEndStarted = nil
        idleVariant = nil
        sprites.releaseIdle()
        frameIndex = idleFrame
        dragonIdleStarted = ProcessInfo.processInfo.systemUptime - Double(idleFrame) / 24
        sprites.prefetchAction("idle", frame: idleFrame)
        scheduleNextIdle()
        needsDisplay = true; schedule()
    }
    func schedule(reset: Bool = true) {
        timer?.invalidate()
        guard !reduceMotion, !pausedForPower else { return }
        let clip = character.pack?.clip(packMotion)
        if let clip, clip.frames == 1 && packMotion.loops { return }
        let interval = stepInterval()
        let now = ProcessInfo.processInfo.systemUptime
        if reset || frameDeadline <= 0 { frameDeadline = now + interval }
        let tick = Timer(timeInterval: max(0.008, frameDeadline - now), repeats: false) { [weak self] _ in
            guard let s = self else { return }
            let previousFrame = s.frameIndex
            if let action = s.clickAction {
                let elapsed = ProcessInfo.processInfo.systemUptime - action.started
                guard let artwork = action.motion.artwork(elapsed: elapsed) else {
                    s.stopClickAction()
                    s.onRelease?()
                    return
                }
                if artwork != action.artwork {
                    s.clickAction?.artwork = artwork
                    s.needsDisplay = true
                }
                if let ahead = action.motion.artwork(elapsed: elapsed + 4.0 / 24) {
                    s.sprites.prefetchAction(ahead.asset, frame: ahead.frame)
                }
            } else if let pack = s.character.pack, let clip {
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
                let rawFrame = sequence?[ordinal] ?? motion.frame(at: ordinal, repeating: repeats)
                let halfIdle = motion == .idle && sequence == nil && !s.gaze.isMoving && s.gazeFrame == nil
                s.frameIndex = halfIdle ? (rawFrame / 2) * 2 : rawFrame
                s.updateHeadInset()
                let ahead = sequence?[min(ordinal + 4, count - 1)] ?? motion.frame(at: ordinal + 4, repeating: repeats)
                s.sprites.prefetchAction(motion.asset, frame: ahead, halfStride: halfIdle)
            } else if let variant = s.idleVariant {
                let elapsed = max(0, ProcessInfo.processInfo.systemUptime - s.actionStarted)
                let ordinal = Int(elapsed * 24)
                let frameCount = variant < idleActions.count ? idleActions[variant].frames
                    : (variant == idleActions.count ? 241 : s.actionFrameCount)
                if s.isDragonWalking {
                    if ordinal >= 121 { s.finishAction(); s.onRelease?(); return }
                    s.frameIndex = ordinal
                    s.sprites.prefetchAction(s.actionName(variant),frame:min(120, ordinal+4))
                } else if variant == idleLabels.count, let ending = s.singingEndStarted {
                    let endingFrame = s.singingEndFrame + Int(max(0, ProcessInfo.processInfo.systemUptime - ending) * 24)
                    if endingFrame >= frameCount { s.finishAction(); s.onRelease?(); return }
                    s.frameIndex = endingFrame
                    s.sprites.prefetchAction(s.dragonSong, frame: min(frameCount - 1, endingFrame + 4))
                } else {
                if variant < idleLabels.count && ordinal >= frameCount {
                    s.finishAction(); s.onRelease?(); return
                }
                // The intro is played once; only the stable portion repeats.
                let loopStart = variant == idleLabels.count ? s.musicLoop.lowerBound : 81
                let loopEnd = variant == idleLabels.count + 1 ? 140 : s.musicLoop.upperBound - 1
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
                let rawFrame = Int((ProcessInfo.processInfo.systemUptime - s.dragonIdleStarted) * 24) % 241
                let halfIdle = !s.gaze.isMoving && s.gazeFrame == nil
                s.frameIndex = halfIdle ? (rawFrame / 2) * 2 : rawFrame
                if s.gazeFrame == nil { s.sprites.prefetchAction("idle", frame: (s.frameIndex + 4) % 241, halfStride: halfIdle) }
            } else { s.frameIndex = (s.frameIndex+1) % counts[s.row] }
            let previousGazeFrame = s.gazeFrame
            if s.canFollowCursor {
                let now = ProcessInfo.processInfo.systemUptime
                s.gazeFrame = s.gaze.frame(now: now)
                if s.gazeFrame != previousGazeFrame {
                    if (previousGazeFrame == nil) != (s.gazeFrame == nil) {
                        s.pendingGazeCrossfade = true
                    }
                    if s.gazeFrame == nil {
                        // Both gaze atlases join the first frame of idle.
                        // Resume from that pose and leave a calm 4.5s grace before idle shorts.
                        s.frameIndex = 0
                        if s.character == .jiyingying { s.characterActionStarted = now }
                        else { s.dragonIdleStarted = now }
                        s.postponeAmbientIdle(until: Date().addingTimeInterval(4.5))
                    } else {
                        s.prefetchGaze(after: now)
                    }
                }
            } else if previousGazeFrame != nil {
                s.pendingGazeCrossfade = true
                s.clearGaze()
            }
            let typingOffsetMoves = s.character == .dragon && s.row == 7 && s.frameIndex >= 48
            if s.gazeFrame != previousGazeFrame ||
                (s.gazeFrame == nil && (s.frameIndex != previousFrame || typingOffsetMoves)) { s.needsDisplay = true }
            if (s.row == 4 || s.row == 8) && s.frameIndex == 240 { s.frameDeadline = 0; return }
            let next = s.stepInterval()
            s.frameDeadline += next
            if s.frameDeadline < ProcessInfo.processInfo.systemUptime - 0.5 { s.frameDeadline = ProcessInfo.processInfo.systemUptime + next }
            s.schedule(reset: false)
            if !s.idleJoinOffered && s.canJoinAmbientAction {
                s.idleJoinOffered = true
                s.onRelease?()
            }
        }
        tick.tolerance = min(0.015, interval * 0.15)
        RunLoop.main.add(tick, forMode: .common); timer = tick
    }
    private var isCalmPlainIdle: Bool {
        clickAction == nil && shelfAction == nil && !dragging && !gaze.isMoving && gazeFrame == nil &&
            (character == .jiyingying ? characterMotion == .idle : (row == 0 && idleVariant == nil))
    }
    private func stepInterval() -> TimeInterval {
        if let clip = character.pack?.clip(packMotion) { return 1.0 / Double(clip.fps) }
        if gaze.isMoving { return lowPowerMode ? 1.0 / 30 : 1.0 / 60 }
        if isCalmPlainIdle { return 1.0 / 12.0 }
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
        let image: CGImage?
        if let shelfAction { image = sprites.actionFrame(shelfAction.asset, frame: shelfAction.frame) }
        else if let artwork = clickAction?.artwork { image = sprites.actionFrame(artwork.asset, frame: artwork.frame) }
        else if canFollowCursor, let gazeFrame, let asset = gazeAsset {
            let idle = character == .dragon ? "idle" : JiyingMotion.idle.asset
            image = sprites.actionFrame(asset, frame: gazeFrame) ?? sprites.actionFrame(idle, frame: frameIndex)
        }
        else if let pack = character.pack { image = pack.frame(packMotion, frameIndex) ?? pack.frame(.idle, 0) }
        else if character == .jiyingying { image = sprites.actionFrame(characterMotion.asset, frame: frameIndex, halfStride: isCalmPlainIdle) }
        else if let variant = idleVariant { image = sprites.actionFrame(actionName(variant), frame: frameIndex) }
        else if row == 4 { image = sprites.actionFrame("greet", frame: frameIndex) }
        else if row == 7 { image = sprites.actionFrame("work", frame: frameIndex) }
        else if row == 5 || row == 6 { image = sprites.actionFrame("blocked", frame: frameIndex) }
        else if row == 8 { image = sprites.actionFrame("celebrate", frame: frameIndex) }
        else if row == 0 { image = sprites.actionFrame("idle", frame: frameIndex, halfStride: isCalmPlainIdle) }
        else if row == 1 || row == 2 { image = sprites.actionFrame("run", frame: frameIndex) }
        else { image = sprites.frame(row: row, column: frameIndex) }
        guard let crop = image else { return }
        var offset = CGPoint.zero
        if shelfAction == nil && character == .dragon && row == 7 && frameIndex >= 48 && idleVariant == nil && !reduceMotion {
            offset = pixelAlignedTypingOffset(elapsed: ProcessInfo.processInfo.systemUptime - workStateStarted,
                                             size: bounds.size, backingScale: window?.backingScaleFactor ?? 1)
        }
        let placement = shelfAction == nil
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
        if pendingGazeCrossfade {
            pendingGazeCrossfade = false
            if !reduceMotion {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.13
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                spriteLayer.add(fade, forKey: "gazeIdleBlend")
            }
        }
        let layerFrame = CGRect(x: aligned.minX + offset.x,
                                y: bounds.height - aligned.maxY - offset.y,
                                width: aligned.width, height: aligned.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.setAffineTransform(.identity)
        layer?.masksToBounds = !widenedFlight
        spriteLayer.frame = layerFrame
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
            stopClickAction()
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
