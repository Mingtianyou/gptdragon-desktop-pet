import CoreGraphics
import Foundation

// Ordering is shared by the actual player and the priority regression checks.
enum AnimationDecision: Equatable {
    case dragging, review, preview(Int), working, outcome(Int), singing, idle
}

enum PetActivityLevel: String, CaseIterable {
    case quiet
    case natural
    case lively

    var label: String {
        switch self {
        case .quiet: return "安静陪伴"
        case .natural: return "自然相处"
        case .lively: return "活泼好动"
        }
    }

    var symbol: String {
        switch self {
        case .quiet: return "leaf"
        case .natural: return "sparkles"
        case .lively: return "hare"
        }
    }

    var detail: String {
        switch self {
        case .quiet: return "减少移动、随机动作与自动问候"
        case .natural: return "保持当前舒缓自然的日常节奏"
        case .lively: return "增加趣味互动、探索与主动问候"
        }
    }

    var idleMultiplier: Double {
        switch self {
        case .quiet: return 1.85
        case .natural: return 1.0
        case .lively: return 0.62
        }
    }

    var wanderMultiplier: Double {
        switch self {
        case .quiet: return 2.1
        case .natural: return 1.0
        case .lively: return 0.65
        }
    }

    var greetingMultiplier: Double {
        switch self {
        case .quiet: return 2.0
        case .natural: return 1.0
        case .lively: return 0.65
        }
    }

    private static func storageKey(for characterID: String) -> String {
        "petActivityLevel." + characterID
    }

    static func current(for characterID: String, defaults: UserDefaults = .standard) -> PetActivityLevel {
        guard let raw = defaults.string(forKey: storageKey(for: characterID)),
              let level = PetActivityLevel(rawValue: raw) else { return .natural }
        return level
    }

    static func set(_ level: PetActivityLevel, for characterID: String, defaults: UserDefaults = .standard) {
        defaults.set(level.rawValue, forKey: storageKey(for: characterID))
    }
}

enum AmbientIdleTiming {
    static let joinWait: TimeInterval = 2.5

    static func isQuietHours(_ date: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.component(.hour, from: date) < 6
    }

    static func interval(jiyingying: Bool, level: PetActivityLevel = .natural,
                         at date: Date = Date(), calendar: Calendar = .current) -> ClosedRange<TimeInterval> {
        let base: ClosedRange<TimeInterval> = jiyingying ? 23...46 : 16...34
        let quietScale: Double = isQuietHours(date, calendar: calendar) ? 1.6 : 1.0
        let scale = quietScale * level.idleMultiplier
        return (base.lowerBound * scale)...(base.upperBound * scale)
    }

    static func wanderInterval(level: PetActivityLevel = .natural,
                               at date: Date = Date(), calendar: Calendar = .current) -> ClosedRange<TimeInterval> {
        let base: ClosedRange<TimeInterval> = isQuietHours(date, calendar: calendar) ? 75...150 : 45...90
        let scale = level.wanderMultiplier
        return (base.lowerBound * scale)...(base.upperBound * scale)
    }

    // These phases are closest to the existing shorts' starting poses.
    static func canJoin(frame: Int, waited: TimeInterval, jiyingying: Bool) -> Bool {
        guard waited >= 0 else { return false }
        if waited >= joinWait { return true }
        if jiyingying { return frame <= 6 || (86...98).contains(frame) || frame >= 130 }
        return frame <= 14 || frame >= 212
    }

    // Match the ends of the dragon shorts to their closest measured idle pose.
    static let dragonReturnFrames = [
        "tail": 104, "hair": 52, "happy": 108, "starcatch": 232,
        "balance": 228, "peek": 232, "winghop": 232,
    ]
}

enum PetClickMotion: String, CaseIterable {
    case dragonWingPop = "dragon-wing-pop"
    case dragonTailTap = "dragon-tail-tap"
    case dragonStomp = "dragon-stomp"
    case dragonGreeting = "dragon-click-greet"
    case yingyingCaught = "yingying-caught"
    case yingyingSpark = "yingying-spark"
    case yingyingTap = "yingying-tap"
    case yingyingGreeting = "jiyingying-click-greet"
    case yingyingNod = "jiyingying-click-nod"

    struct Artwork: Equatable {
        let asset: String
        let frame: Int
    }

    static let bounceFrames = 12
    private var bounceAsset: String {
        rawValue.hasPrefix("dragon-") ? "dragon-click-bounce" : "jiyingying-click-bounce"
    }

    private var frameCount: Int {
        switch self {
        case .dragonGreeting: return 74
        case .yingyingGreeting: return 66
        case .yingyingNod: return 72
        default: return 60
        }
    }

    func artwork(elapsed: TimeInterval) -> Artwork? {
        let tick = Int(max(0, elapsed) * 24)
        if tick < Self.bounceFrames { return Artwork(asset: bounceAsset, frame: tick) }
        let frame = tick - Self.bounceFrames
        return frame < frameCount ? Artwork(asset: rawValue, frame: frame) : nil
    }

    static func bounceAsset(jiyingying: Bool) -> String {
        jiyingying ? Self.yingyingGreeting.bounceAsset : Self.dragonGreeting.bounceAsset
    }

    static func available(jiyingying: Bool, in bundle: Bundle = .main) -> [Self] {
        let group: [Self] = jiyingying
            ? [.yingyingCaught, .yingyingSpark, .yingyingTap, .yingyingGreeting, .yingyingNod]
            : [.dragonWingPop, .dragonTailTap, .dragonStomp, .dragonGreeting]
        func complete(_ name: String, frameCount: Int) -> Bool {
            (0..<(frameCount + 3) / 4).allSatisfy { strip in
                bundle.url(forResource: String(format: "%03d", strip), withExtension: "png",
                           subdirectory: "Actions/\(name)") != nil
            }
        }
        guard complete(bounceAsset(jiyingying: jiyingying), frameCount: bounceFrames) else { return [] }
        return group.filter { complete($0.rawValue, frameCount: $0.frameCount) }
    }
}

struct ShelfReceivePlayback {
    enum Intent { case waiting, confirm, cancel }

    let asset: String
    let holdStart: Int
    let holdEnd: Int
    let success: Int
    let last: Int
    private(set) var frame = 0
    private var direction = 1
    var intent: Intent = .waiting

    init(jiyingying: Bool) {
        if jiyingying {
            (asset, holdStart, holdEnd, success, last) = ("jiyingying-shelf-receive", 40, 58, 59, 155)
        } else {
            (asset, holdStart, holdEnd, success, last) = ("shelf-receive", 36, 53, 54, 114)
        }
    }

    mutating func advance() -> Bool {
        if frame >= success {
            guard frame < last else { return false }
            frame += 1
            return true
        }
        switch intent {
        case .waiting:
            if frame >= holdEnd { direction = -1 }
            else if frame <= holdStart { direction = 1 }
            frame += direction
        case .confirm:
            if frame < holdStart { frame = min(holdStart, frame + 2) }
            else if frame > holdStart { frame = max(holdStart, frame - 2) }
            else { frame = success }
        case .cancel:
            guard frame > 0 else { return false }
            frame = max(0, frame - 2)
        }
        return true
    }
}

let blockedIntroDuration = 97.0 / 24.0

func approvalAnimationRow(elapsed: TimeInterval) -> Int {
    elapsed >= blockedIntroDuration ? 6 : 5
}

func approvalAnimationFrame(row: Int, tick: Int) -> Int {
    row == 5 ? 35 + min(96, tick) : 107 + tick % 25
}

func chooseAnimation(dragging: Bool, pendingReview: Bool, preview: Int?, working: Bool,
                     outcome: Int?, musicPlaying: Bool) -> AnimationDecision {
    if dragging { return .dragging }
    if pendingReview { return .review }
    if working { return .working }
    if let preview { return .preview(preview) }
    if let outcome { return .outcome(outcome) }
    if musicPlaying { return .singing }
    return .idle
}

func hasCompleteAnimation(_ name: String, frames: Int) -> Bool {
    (0..<((frames + 3) / 4)).allSatisfy { index in
        Bundle.main.url(forResource: String(format: "%03d", index), withExtension: "png",
                        subdirectory: "Actions/" + name) != nil
    }
}

enum JiyingMotion: Int, CaseIterable {
    case idle, work, complete, greet, blocked, wait, lift, run, sing
    case blueFlame, chain, phase, firefly, umbrella, book
    case lookAround, tripRight, tripLeft, nod, walkRight, walkLeft
    case flameDance, littleGhost
    case singEncore, twinLockFlames
    case twinLockSway
    case runLeft, lantern, evade, shelter, listen

    private static let optionalAssets = Set([Self.runLeft, .lantern, .evade, .shelter].filter {
        hasCompleteAnimation($0.asset, frames: $0.frameCount)
    })

    var isAvailable: Bool {
        switch self {
        case .runLeft, .lantern, .evade, .shelter: return Self.optionalAssets.contains(self)
        default: return true
        }
    }

    private var metadata: (asset: String, title: String, frames: Int) {
        switch self {
        case .idle: return ("idle", "待机", 139)
        case .work: return ("work", "工作", 241)
        case .complete: return ("complete", "完成", 162)
        case .greet: return ("greet", "招手", 97)
        case .blocked: return ("blocked", "受阻", 145)
        case .wait: return ("wait", "等待", 145)
        case .lift: return ("lift", "拎起", 79)
        case .listen: return ("listen", "戴耳机 · 抱膝听歌", 241)
        case .run: return ("run", "跑动（向右）", 121)
        case .runLeft: return ("run-left", "跑动（向左）", 121)
        case .lantern: return ("lantern", "蓝焰点灯", 192)
        case .evade: return ("evade", "虚化躲纸飞机", 192)
        case .shelter: return ("shelter", "撑伞护火", 192)
        case .sing: return ("sing", "唱歌", 217)
        case .blueFlame: return ("blueflame", "追掌心蓝焰", 169)
        case .chain: return ("chain", "无常锁绕月", 241)
        case .phase: return ("phase", "蓝焰现身", 241)
        case .firefly: return ("firefly", "扑萤火", 241)
        case .umbrella: return ("umbrella", "接纸伞", 241)
        case .book: return ("book", "看书犯困", 241)
        case .lookAround: return ("lookaround", "左右张望", 192)
        case .tripRight: return ("trip-right", "绊一下（向右）", 138)
        case .tripLeft: return ("trip-left", "绊一下（向左）", 141)
        case .nod: return ("nod", "点头打招呼", 138)
        case .walkRight: return ("walk-right", "轻快走路（向右）", 121)
        case .walkLeft: return ("walk-left", "轻快走路（向左）", 99)
        case .flameDance: return ("flame-dance", "绕蓝焰转圈", 242)
        case .littleGhost: return ("little-ghost", "逗蓝焰小幽灵", 231)
        case .singEncore: return ("sing-encore", "唱歌（副歌）", 236)
        case .twinLockFlames: return ("twin-lock-flames", "双锁燃起冰蓝火", 232)
        case .twinLockSway: return ("twin-lock-sway", "轻晃双锁亮蓝焰", 192)
        }
    }

    var asset: String { "jiyingying-" + metadata.asset }
    var title: String { metadata.title }
    var frameCount: Int { metadata.frames }
    var isGreeting: Bool { self == .greet || self == .nod }
    var isSinging: Bool { self == .sing || self == .singEncore || self == .listen }

    // Each group gets one draw. Alternate takes share their group's draw and
    // its cooldown, so the two stumbling directions cannot play back-to-back.
    private var idleGroup: Self? {
        switch self {
        case .blueFlame, .chain, .phase, .firefly, .umbrella, .book, .lookAround,
             .tripRight, .flameDance, .littleGhost, .twinLockFlames, .twinLockSway: return self
        case .lantern, .evade, .shelter: return isAvailable ? self : nil
        case .tripLeft: return .tripRight
        default: return nil
        }
    }

    var isIdleAction: Bool { idleGroup != nil }
    var extraCanvasHeight: Int { self == .lift ? 32 : (isIdleAction || self == .singEncore ? 128 : 0) }

    private static let idleGroups = allCases.filter { $0.idleGroup == $0 }

    static func randomIdleAction(excluding previous: Self?) -> Self? {
        guard let group = idleGroups.filter({ $0 != previous?.idleGroup }).randomElement() else { return nil }
        return group == .tripRight && Bool.random() ? .tripLeft : group
    }

    static func randomTravel(left: Bool) -> Self {
        let run: Self = left ? .runLeft : .run
        if run.isAvailable && Bool.random() { return run }
        return left ? .walkLeft : .walkRight
    }

    // Bounds enclose both walk directions and both independent running clips.
    static let wanderInk = CGRect(x: -131, y: 22, width: 262, height: 358)

    struct Travel {
        let movingFrames: ClosedRange<Double>
        let landingFrame: Int
        let distanceScale: Double

        func progress(elapsed: TimeInterval) -> Double {
            let frame = elapsed * 24
            let span = movingFrames.upperBound - movingFrames.lowerBound
            let progress = min(1, max(0, (frame - movingFrames.lowerBound) / span))
            return progress * progress * (3 - 2 * progress)
        }
    }

    var travel: Travel? {
        switch self {
        case .runLeft: return Travel(movingFrames: 13...109, landingFrame: 107, distanceScale: 1)
        case .run: return Travel(movingFrames: 11...106, landingFrame: 104, distanceScale: 1)
        case .walkRight: return Travel(movingFrames: 12...76, landingFrame: 105, distanceScale: 0.55)
        case .walkLeft: return Travel(movingFrames: 22...61, landingFrame: 89, distanceScale: 0.39)
        default: return nil
        }
    }

    // Visible source pixels, with two pixels of filtering margin. Measure the
    // whole clip so the anchor does not move with each strand, flame or prop.
    var visibleInk: CGRect? {
        let edges: (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat)
        switch self {
        case .lantern, .evade, .shelter: edges = (0, 0, 416, 544)
        case .lift: edges = (57, 30, 304, 425)
        case .blueFlame: edges = (46, 111, 372, 536)
        case .phase: edges = (52, 103, 355, 534)
        case .firefly: edges = (76, 73, 371, 532)
        case .umbrella: edges = (75, 43, 371, 521)
        case .book: edges = (110, 168, 315, 519)
        case .chain: edges = (46, 166, 370, 520)
        case .lookAround: edges = (112, 164, 302, 516)
        case .tripRight: edges = (118, 164, 360, 526)
        case .tripLeft: edges = (58, 164, 300, 525)
        case .flameDance: edges = (66, 126, 372, 536)
        case .littleGhost: edges = (58, 163, 360, 536)
        case .singEncore: edges = (70, 95, 302, 530)
        case .twinLockFlames: edges = (66, 158, 354, 530)
        case .twinLockSway: edges = (106, 168, 322, 517)
        default: return nil
        }
        let height = CGFloat(416 + extraCanvasHeight)
        return CGRect(x: edges.minX - 208, y: height - edges.maxY,
                      width: edges.maxX - edges.minX, height: edges.maxY - edges.minY).insetBy(dx: -2, dy: -2)
    }

    var loop: Range<Int>? {
        switch self {
        case .idle: return 0..<139
        case .work: return 193..<241
        case .wait: return 5..<144
        case .lift: return Self.liftHold
        case .listen: return 102..<174
        case .sing: return 74..<165
        case .singEncore: return 54..<135
        default: return nil
        }
    }

    func frame(at ordinal: Int, repeating: Bool) -> Int {
        if repeating, let loop, ordinal >= loop.upperBound {
            return loop.lowerBound + (ordinal - loop.upperBound) % loop.count
        }
        return min(ordinal, frameCount - 1)
    }

    // One complete forward swing of the hair from the source clip.
    private static let liftHold = 26..<55
    private static let liftRaisedFrame = 10
    private static let liftLandingStart = 63
    // Measured against the same base canvas, including hair that extends above it.
    private static let liftHeadInsets = [
        36, 36, 34, 33, 29, 23, 15, 9, 4, 1, -2, -3, -5, -5, -5, -5,
        -5, -5, -5, -5, -5, -5, -5, -5, -5, -5, -6, -6, -6, -6, -6, -6,
        -6, -7, -7, -7, -7, -7, -7, -7, -8, -8, -8, -8, -8, -8, -7, -7,
        -7, -7, -7, -7, -7, -7, -7, -7, -7, -7, -7, -7, -7, -7, -6, -6,
        -4, -3, -2, 1, 7, 26, 42, 43, 46, 42, 39, 36, 35, 36, 36
    ]
    // Original frames with the closest hair silhouette before the source's landing.
    private static let liftReleaseRoutes = [
        [], [], [11], [12, 11], [11], [14, 11], [], [], [19, 22], [21, 23],
        [22, 23], [22, 23], [23], [], [], [], [27], [], [], [30, 31], [31],
        [], [], [], [], [], [35], [], [37], [36, 35], [39, 36], [39, 36],
        [39, 36], [40, 38], [39, 36], [40, 38], [47, 51], [49, 51], [49, 51],
        [50, 51], [51], [], [53, 55], [54, 55], [55]
    ]

    static func liftHeadInset(at frame: Int) -> Int {
        liftHeadInsets[frame]
    }

    static func liftRelease(from frame: Int) -> [Int] {
        if frame >= liftRaisedFrame {
            let route = liftReleaseRoutes[frame - liftRaisedFrame]
            return [frame] + route + Array(liftLandingStart..<Self.lift.frameCount)
        }
        // A quick release before both feet are off the ground retraces the lift.
        return [frame] + [8, 7, 6, 5, 4, 3, 2, 0].filter { $0 < frame }
    }

    static var liftPreview: [Int] {
        Array(0..<liftHold.upperBound) + liftRelease(from: liftHold.upperBound - 1).dropFirst()
    }
}


struct MusicMotionSelection {
    private var last: [String:Int] = [:]
    private var current: (character: String, track: String, tag: Int)?
    mutating func pick(character: String, track: String?, choices: [Int]) -> Int? {
        guard let track, !choices.isEmpty else { current = nil; return nil }
        if let current, current.character == character, current.track == track,
           choices.contains(current.tag) { return current.tag }
        let pool = choices.count == 1 ? choices : choices.filter { $0 != last[character] }
        guard let next = pool.randomElement() else { return nil }
        last[character] = next
        current = (character,track,next)
        return next
    }
}
