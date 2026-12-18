import AppKit
import Foundation
import ImageIO

enum PetGreetingScene: String, CaseIterable {
    case morning        // 06:00 - 09:59
    case forenoon       // 10:00 - 11:59
    case afternoon      // 12:00 - 16:59
    case evening        // 17:00 - 20:59
    case lateNight      // 21:00 - 05:59
    case welcome        // 启动 / 切换角色
    case afterTask      // AI 任务刚完成
    case afterLongWork  // 连续忙碌一段时间后
    case music          // 正在听歌陪伴
    case toolbox        // 刚用百宝箱/中转站处理完文件
    case idle           // 日常空闲陪伴

    static func forTime(at date: Date = Date(), calendar: Calendar = .current) -> Self {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 6..<10: return .morning
        case 10..<12: return .forenoon
        case 12..<17: return .afternoon
        case 17..<21: return .evening
        default: return .lateNight
        }
    }
}

struct PetGreetingLibrary {
    // MARK: - 白龙娘（温柔自然、灵动俏皮、默默守在桌面角落，69 条分场景语料）
    static let dragon: [PetGreetingScene: [String]] = [
        .morning: [
            "早安呀，桌面已经暖好了，今天也按自己的节奏慢慢来。",
            "新的一天开始啦，先喝口温水醒醒神再开工吧。",
            "清晨的风最清爽了，今天想先搞定哪一件小事？",
            "早安～刚舒展完翅膀，随时可以陪你一起忙。",
            "太阳升起来啦，希望今天打开的每一个窗口都顺顺利利。",
            "早上头脑最清醒，挑一件最想做的事当开场白吧。"
        ],
        .forenoon: [
            "上午思路最清楚的时候，我安静趴在角落替你守着。",
            "工作推进得顺手吗？需要暂存文件随时拖给我就好。",
            "专心敲字的样子很认真呀，记得偶尔眨眨眼睛。",
            "上午已经过半啦，保持这个步调，午饭很快就好。",
            "要是桌面上窗口太挤，我就乖乖缩在边角不挡你视线。",
            "忙归忙，水杯见底的话记得顺手续一口哦。"
        ],
        .afternoon: [
            "午后容易犯困，伸个懒腰、喝口水再继续吧。",
            "太阳暖洋洋的，我把尾巴卷好陪你过完这一下午。",
            "下午茶时间到没？就算很忙也别忘了歇两分钟。",
            "如果卡在某个细节里，先起身走两步说不定就有灵感啦。",
            "下午的光线真舒服，慢慢来，不用急着一口气做完。",
            "有点困的话就闭眼歇三十秒，我替你看着屏幕。"
        ],
        .evening: [
            "天色慢慢暗下来了，今天辛苦啦，记得按时吃晚饭。",
            "傍晚的风很温柔，手头的事能收尾就收尾吧。",
            "忙碌了一整天，你已经完成不少事了，给自己点个赞。",
            "夕阳落下去的时候最适合松一口气，我在屏幕边陪着你。",
            "晚饭想好吃什么了吗？别因为忙把肚子饿坏啦。",
            "窗外亮灯的时候，桌面上的小事也该慢慢收拢啦。"
        ],
        .lateNight: [
            "夜深啦，眼睛累的话记得把屏幕调柔和一点哦。",
            "这么晚还在忙呀，我陪你守着，但也别熬太久。",
            "安静的深夜很适合收尾，忙完就早点去休息吧。",
            "打个小哈欠……等这件做完，我们就一起收工好不好？",
            "夜里凉，记得披件衣服，喝点热乎的水。",
            "星星都出来值班啦，剩下的事明天再继续也完全来得及。"
        ],
        .welcome: [
            "我来啦～今天也请多指教，需要帮忙随时叫我。",
            "桌面报道完毕！今天打算一起做点什么呢？",
            "嗨呀，又见面啦，我先在屏幕角落占个舒服的位置。",
            "刚落脚就闻到好心情的味道，今天也会顺顺利利的。",
            "我已经就位啦，文件、提醒和摸鱼陪伴都交给我吧。",
            "嘿嘿，换我来值班啦，有事点我一下就行。"
        ],
        .afterTask: [
            "这一轮收工啦！结果已经整理好，快看看合不合心意。",
            "搞定一件小目标，是不是瞬间轻松了一点？",
            "任务完成～给你比个大拇指，歇一口气再看下一步吧。",
            "稳稳落地啦，需要顺手收进中转站的文件随时点开就行。",
            "又划掉一项待办，今天的进度条涨得真好看。",
            "辛苦啦，刚刚这一波配合得真顺畅。"
        ],
        .afterLongWork: [
            "刚刚连续忙了好一会儿，快站起来活动一下肩膀吧。",
            "眼睛盯着屏幕很久啦，看看窗外远处十秒钟好不好？",
            "刚才那段高强度工作真厉害，现在奖励自己喝口水歇歇。",
            "手腕敲累了吧？轻轻转两圈，我替你守着桌面。",
            "一口气推进了这么多，大脑也该放空两分钟充充电啦。",
            "别忘了松开皱着的眉头，你已经做得够好了。"
        ],
        .music: [
            "这首歌的旋律真好听，我跟着节拍轻轻晃一晃～",
            "戴着耳机边听歌边做事，感觉时间都变温柔了。",
            "好听！音乐一响起来，连桌面都变得轻快了。",
            "嗯哼～这首很适合现在的气氛呢，我也一起听着。",
            "有喜欢的歌陪着，手头的活好像也没那么枯燥啦。",
            "节奏刚刚好，要不要顺手点开封面看看歌词？"
        ],
        .toolbox: [
            "文件收拾好放进中转站啦，随时拖出去就能用～",
            "百宝箱出马，一下就替你整理得干干净净！",
            "处理完毕！要发给别的应用直接从中转站拖过去就行。",
            "小菜一碟～以后抠图、提字、拼图尽管丢给我。",
            "成果已经乖乖躺在中转站里等你检阅啦。"
        ],
        .idle: [
            "你忙你的就好，我就安安静静蹲在屏幕角落陪着你。",
            "肩膀有没有不知不觉耸起来？轻轻放松一下吧。",
            "偶尔发会儿呆也没关系，大脑本来就需要喘口气。",
            "水杯是不是又空啦？顺手去续一杯吧。",
            "有需要我搭把手的事，点一下胶囊或者拖过来就行。",
            "今天也把桌面照顾得井井有条，感觉心情都变轻快了。",
            "不管今天是冲刺还是摸鱼，我都会乖乖在桌面上等你。",
            "遇到难啃的问题就拆成小小一块，一块一块吃掉它。",
            "悄悄给你递一点好运，希望接下来的每一步都顺顺利利。",
            "风平浪静的小空闲，就这么一起待着也挺好的。"
        ]
    ]

    // MARK: - 莹莹（清冷安静、温柔细心、带夜色与萤火意象，69 条分场景语料）
    static let jiyingying: [PetGreetingScene: [String]] = [
        .morning: [
            "早安。天亮了，先喝点温水，不必一睁眼就绷太紧。",
            "清晨还算清静，趁着人少事简，先把最想做的挑出来吧。",
            "早。昨晚睡得还好吗？今天也会安稳度过的。",
            "晨光刚落到桌角，我在这儿，你可以放心开始。",
            "清晨的空气很干净，慢慢醒神，不急着赶路。",
            "新的一天开始了。先照顾好自己，再去忙那些事。"
        ],
        .forenoon: [
            "上午安静，正适合处理那些需要耐心的事。",
            "专注的时候时间过得很快，记得偶尔抬起头活动一下颈肩。",
            "不必急，一步一步把事情理顺就好，我帮你看着。",
            "手头要是乱，把文件丢进中转站，我替你收齐。",
            "上午的光线正好，专心做一件事会很踏实。",
            "若是思绪太密，停下来喝一口水再接着写。"
        ],
        .afternoon: [
            "午后有些倦意很正常，闭眼歇一分钟再看屏幕吧。",
            "日头偏西了，喝口茶缓一缓，别把自己逼得太紧。",
            "下午的光线有点晃眼，坐姿舒服吗？别一直低着头。",
            "要是某件事一时想不通，先放旁边晾一会儿也无妨。",
            "午后很静，听会儿歌或者慢慢做，都挺好的。",
            "风吹进来的时候，正好把烦心的念头也散一散。"
        ],
        .evening: [
            "天快黑了，街灯亮起来的时候，记得好好吃顿晚饭。",
            "傍晚的风凉下来了，今天忙到现在已经很不容易了。",
            "白天的喧闹快散了，把手头能收的尾轻轻合上吧。",
            "暮色里最适合慢下来，不用急着把明天也提前赶完。",
            "晚霞落完就是夜色了，记得给自己留一点喘息的空当。",
            "忙了一整天，晚上吃点热乎合胃口的吧。"
        ],
        .lateNight: [
            "夜深了。萤火虫要等天黑才肯出来，不过我一直都在。",
            "很晚了，如果觉得眼涩，剩下的留给明天也来得及。",
            "夜色安静，最适合把最后一点心事收尾，忙完就去睡吧。",
            "别总一个人硬撑到太晚，我会在这儿陪你到收工。",
            "深夜容易着凉，喝口热的，别让手一直冰着。",
            "万籁俱寂的时候，萤火一点点亮着，你也别忘了早些歇息。"
        ],
        .welcome: [
            "我来了。今天也安安静静陪在桌角，有事叫我便是。",
            "刚站稳，桌面收拾得很利落。你想先忙哪一件？",
            "嗯，换我来守着了。你放心做你的事就好。",
            "又见面了。不用刻意招呼我，我在边上待着就挺好。",
            "夜色还没来，不过现在陪你坐一会儿也不错。",
            "我在这儿。需要收文件或者看进度，点一下就行。"
        ],
        .afterTask: [
            "这一段做完了。先看一眼结果，没问题就可以松口气了。",
            "事情落定了，比预想的还要利落些。",
            "忙完这一轮，稍微歇半分钟再继续吧。",
            "已经收尾了，辛苦你一直在盯着细节。",
            "又解决了一桩事，心里是不是踏实了不少？",
            "结果放好了，要是还要接着改，我随时陪你。"
        ],
        .afterLongWork: [
            "连着忙了这么久，先起身走几步，别让肩颈一直僵着。",
            "眼睛一直对着亮屏会很累，闭上眼歇一会儿吧。",
            "刚才那阵子真够专注的，喝口水缓一缓再看下一项。",
            "手腕酸了就放下来甩一甩，事情不会跑掉的。",
            "绷得太紧反而容易漏看细节，松一口气会清亮很多。",
            "今天已经很努力了，适当停一停不是偷懒。"
        ],
        .music: [
            "这首曲子挺安静的，配着现在的桌面刚刚好。",
            "听着歌做事，心也会跟着沉静下来。",
            "旋律不错……我就坐在这儿陪你把这首听完。",
            "偶尔放点喜欢的歌，比一直听键盘声舒服多了。",
            "嗯，选歌眼光挺好的，这首很耐听。",
            "有音乐衬着，连等待的工夫都变得温和了。"
        ],
        .toolbox: [
            "处理好了，已经整齐放进中转站里。",
            "替你收拾妥当了，需要用的时候直接拖走便是。",
            "省了你不少来回折腾的工夫，看看合不合用。",
            "文件都归置好了，清清爽爽的看着也舒心。",
            "这点小活交给我正合适，随时还有需要随时丢过来。"
        ],
        .idle: [
            "别总皱着眉看屏幕，稍微松口气也没关系的。",
            "你专心做事就好，我不会吵你，只在边上安安静静待着。",
            "偶尔停下来放空一会儿，思绪反而会更清亮。",
            "水杯放在手边了吗？忙起来最容易忘的就是喝水。",
            "其实什么都不做、就这么静静待着，也挺让人安心的。",
            "遇到棘手的活，先挑最轻的那头解开，剩下的会顺很多。",
            "窗外的天色一直在变，记得偶尔也抬头看一眼。",
            "今天辛苦了。不用事事都求十全十美，做到问心无愧就好。",
            "如果你需要一点安静，我就乖乖坐在这儿不出声。",
            "有我在角落守着，今天也一定会稳稳当当地收尾的。"
        ]
    ]

    // MARK: - 通用角色 / 公开版
    static let fallback: [PetGreetingScene: [String]] = [
        .welcome: ["你好呀，今天也按自己的节奏慢慢来。", "我已经就位啦，需要帮忙随时叫我。"],
        .afterTask: ["这一项任务完成啦，快看看结果吧。", "又搞定一件事，歇一口气再继续。"],
        .afterLongWork: ["连续忙了一会儿，起身喝口水活动一下吧。", "让眼睛离开屏幕休息十秒钟会舒服很多。"],
        .music: ["这首歌挺好听的，我陪你一起听。", "边听歌边做事，心情也轻快不少。"],
        .toolbox: ["文件处理好放进中转站啦，随时可以拖走。", "整理完毕，直接去中转站拿就行。"],
        .idle: [
            "专心忙碌的时候，别忘了偶尔眨眨眼、喝口水。",
            "需要处理图片、PDF 或暂存文件时，直接拖给我就好。",
            "稍微活动一下肩膀和手腕，状态会更轻松。",
            "你先忙，我安安静静在屏幕角落陪着你。",
            "遇到卡壳的地方，先歇两分钟说不定就有新思路了。",
            "天色不早时记得休息，不用一口气把所有事都赶完。",
            "一点一点推进，回头看就已经走得很远啦。",
            "平平静静的间隙，就这么一起待会儿也挺好。"
        ]
    ]

    static func lines(characterID: String, scene: PetGreetingScene) -> [String] {
        switch characterID {
        case "dragon":
            return dragon[scene] ?? dragon[.idle] ?? []
        case "jiyingying":
            return jiyingying[scene] ?? jiyingying[.idle] ?? []
        default:
            return fallback[scene] ?? fallback[.idle] ?? []
        }
    }

    static func totalCount(characterID: String) -> Int {
        switch characterID {
        case "dragon": return dragon.values.reduce(0) { $0 + $1.count }
        case "jiyingying": return jiyingying.values.reduce(0) { $0 + $1.count }
        default: return fallback.values.reduce(0) { $0 + $1.count }
        }
    }
}

struct PetGreetingPicker {
    private var lastLine: [String: String] = [:]

    /// Pick a random line directly from the matching scene (avoiding only immediate back-to-back repeat).
    mutating func pick(characterID: String, scene: PetGreetingScene) -> String {
        let pool = PetGreetingLibrary.lines(characterID: characterID, scene: scene)
        let previous = lastLine[characterID]
        let candidates = pool.count > 1 ? pool.filter { $0 != previous } : pool
        let chosen = candidates.randomElement() ?? pool.first ?? "今天也按自己的节奏慢慢来。"
        lastLine[characterID] = chosen
        return chosen
    }

    mutating func pickAmbient(characterID: String, musicPlaying: Bool = false,
                              at date: Date = Date(), calendar: Calendar = .current) -> (line: String, scene: PetGreetingScene) {
        let scene: PetGreetingScene
        if musicPlaying && Int.random(in: 0..<3) == 0 {
            scene = .music
        } else if Bool.random() {
            scene = PetGreetingScene.forTime(at: date, calendar: calendar)
        } else {
            scene = .idle
        }
        return (pick(characterID: characterID, scene: scene), scene)
    }
}

struct PetGreetingTheme {
    let speakerName: String
    let tintFill: NSColor
    let borderStroke: NSColor
    let accentColor: NSColor
    let springEntrance: Bool
    let avatarAsset: String?
    let avatarCrop: CGRect

    static func forCharacter(_ id: String, displayName: String) -> Self {
        switch id {
        case "dragon":
            return Self(
                speakerName: "白龙娘",
                tintFill: NSColor(name: nil) { app in
                    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor(srgbRed: 0.98, green: 0.78, blue: 0.54, alpha: 0.06)
                        : NSColor(srgbRed: 1.00, green: 0.93, blue: 0.84, alpha: 0.14)
                },
                borderStroke: NSColor(name: nil) { app in
                    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor(srgbRed: 1.00, green: 0.82, blue: 0.56, alpha: 0.24)
                        : NSColor(srgbRed: 0.84, green: 0.58, blue: 0.30, alpha: 0.24)
                },
                accentColor: NSColor(name: nil) { app in
                    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor(srgbRed: 1.00, green: 0.83, blue: 0.54, alpha: 1.0)
                        : NSColor(srgbRed: 0.72, green: 0.42, blue: 0.12, alpha: 1.0)
                },
                springEntrance: true,
                avatarAsset: "idle",
                avatarCrop: CGRect(x: 92, y: 26, width: 206, height: 206)
            )
        case "jiyingying":
            return Self(
                speakerName: AppEdition.isPublic ? "莹莹" : "莹莹",
                tintFill: NSColor(name: nil) { app in
                    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor(srgbRed: 0.70, green: 0.78, blue: 1.00, alpha: 0.06)
                        : NSColor(srgbRed: 0.90, green: 0.94, blue: 1.00, alpha: 0.15)
                },
                borderStroke: NSColor(name: nil) { app in
                    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor(srgbRed: 0.74, green: 0.84, blue: 1.00, alpha: 0.24)
                        : NSColor(srgbRed: 0.48, green: 0.60, blue: 0.86, alpha: 0.24)
                },
                accentColor: NSColor(name: nil) { app in
                    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor(srgbRed: 0.74, green: 0.86, blue: 1.00, alpha: 1.0)
                        : NSColor(srgbRed: 0.28, green: 0.42, blue: 0.72, alpha: 1.0)
                },
                springEntrance: false,
                avatarAsset: "jiyingying-idle",
                avatarCrop: CGRect(x: 102, y: 30, width: 178, height: 178)
            )
        default:
            return Self(
                speakerName: displayName,
                tintFill: NSColor.clear,
                borderStroke: NSColor.labelColor.withAlphaComponent(0.12),
                accentColor: .controlAccentColor,
                springEntrance: true,
                avatarAsset: nil,
                avatarCrop: CGRect(x: 96, y: 32, width: 192, height: 192)
            )
        }
    }

    static func symbol(for scene: PetGreetingScene, characterID: String) -> String {
        switch scene {
        case .morning: return "sun.horizon.fill"
        case .forenoon, .afternoon: return "sun.max.fill"
        case .evening: return "sunset.fill"
        case .lateNight: return "moon.stars.fill"
        case .music: return "music.note"
        case .afterTask: return "checkmark.seal.fill"
        case .afterLongWork: return "cup.and.saucer.fill"
        case .toolbox: return "wand.and.stars"
        case .welcome, .idle: return characterID == "jiyingying" ? "sparkle" : "sparkles"
        }
    }

    static func avatarImage(characterID: String, packIdleImage: CGImage? = nil) -> NSImage? {
        let theme = forCharacter(characterID, displayName: "")
        let cg: CGImage?
        if let asset = theme.avatarAsset,
           let url = Bundle.main.actionStripURL(asset, index: 0),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            cg = decoded
        } else {
            cg = packIdleImage
        }
        guard let cg else { return nil }
        let frameW = min(cg.width, 384)
        let crop = theme.avatarCrop.intersection(CGRect(x: 0, y: 0, width: frameW, height: cg.height))
        guard crop.width > 16, crop.height > 16, let cropped = cg.cropping(to: crop) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: 28, height: 28))
    }
}

final class PetGreetingBubbleContainer: NSView {
    let glassCard: NSView

    init(text: String, scene: PetGreetingScene, characterID: String, displayName: String,
         packIdleImage: CGImage?, clear: Bool, onClick: @escaping () -> Void) {
        let theme = PetGreetingTheme.forCharacter(characterID, displayName: displayName)
        let avatar = PetGreetingTheme.avatarImage(characterID: characterID, packIdleImage: packIdleImage)
        let hasAvatar = avatar != nil
        let maxTextWidth: CGFloat = hasAvatar ? 198 : 216
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2.2
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        let measured = attributed.boundingRect(with: NSSize(width: maxTextWidth, height: 140),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        let textW = max(92, ceil(measured.width) + 2)
        let textH = max(17, ceil(measured.height) + 1)

        let avatarSize: CGFloat = 28
        let padL: CGFloat = hasAvatar ? 10 : 13
        let padR: CGFloat = 13
        let padV: CGFloat = 9
        let gap: CGFloat = hasAvatar ? 9 : 0
        let headerH: CGFloat = 13
        let contentH = headerH + 3 + textH
        let cardW = padL + (hasAvatar ? avatarSize + gap : 0) + textW + padR
        let cardH = max(hasAvatar ? avatarSize + padV * 2 : 36, contentH + padV * 2)

        let body = PetGreetingCardBody(frame: NSRect(origin: .zero, size: NSSize(width: cardW, height: cardH)),
                                       theme: theme)
        body.onClick = onClick

        if let avatar {
            let ring = PetGreetingAvatarView(frame: NSRect(x: padL, y: floor((cardH - avatarSize) / 2),
                                                           width: avatarSize, height: avatarSize),
                                             image: avatar, theme: theme)
            body.addSubview(ring)
        }

        let textX = padL + (hasAvatar ? avatarSize + gap : 0)
        let headerY = cardH - padV - headerH
        let nameLabel = NSTextField(labelWithString: theme.speakerName)
        nameLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        nameLabel.textColor = theme.accentColor
        let nameW = ceil(nameLabel.intrinsicContentSize.width) + 2
        nameLabel.frame = NSRect(x: textX, y: headerY, width: nameW, height: headerH)
        body.addSubview(nameLabel)

        let symbolName = PetGreetingTheme.symbol(for: scene, characterID: characterID)
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.0, weight: .semibold)) {
            let iconView = NSImageView(image: sym)
            iconView.contentTintColor = theme.accentColor.withAlphaComponent(0.88)
            iconView.frame = NSRect(x: textX + nameW + 3, y: headerY + 1, width: 11, height: 11)
            body.addSubview(iconView)
        }

        let bodyLabel = NSTextField(wrappingLabelWithString: "")
        bodyLabel.attributedStringValue = attributed
        bodyLabel.preferredMaxLayoutWidth = maxTextWidth
        bodyLabel.frame = NSRect(x: textX, y: padV, width: textW, height: textH)
        body.addSubview(bodyLabel)

        self.glassCard = makeGlass(content: body, radius: 19, clear: clear, textSurface: true, tintStrength: 0, contrastFloor: 0)
        self.glassCard.frame = NSRect(origin: .zero, size: NSSize(width: cardW, height: cardH))
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: cardW, height: cardH)))
        addSubview(glassCard)
    }

    required init?(coder: NSCoder) { nil }
}

final class PetChatBubbleContainer: NSView {
    let glassCard: NSView
    private let theme: PetGreetingTheme
    private let body: PetGreetingCardBody
    private let avatarView: PetGreetingAvatarView?
    private let nameLabel = NSTextField(labelWithString: "")
    private let backendBadge = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    private let typingDots = PetTypingDotsView()
    private var thinking = false
    private let hasAvatar: Bool
    private let fixedWidth: CGFloat = 266
    private let maxCardHeight: CGFloat = 188
    var onClose: (() -> Void)?
    var onSizeChanged: ((NSSize) -> Void)?

    init(characterID: String, displayName: String, packIdleImage: CGImage?,
         backendLabel: String, clear: Bool, onClose: @escaping () -> Void) {
        let theme = PetGreetingTheme.forCharacter(characterID, displayName: displayName)
        self.theme = theme
        self.onClose = onClose
        let avatar = PetGreetingTheme.avatarImage(characterID: characterID, packIdleImage: packIdleImage)
        self.hasAvatar = avatar != nil
        let bodyView = PetGreetingCardBody(frame: NSRect(x: 0, y: 0, width: fixedWidth, height: 56), theme: theme)
        self.body = bodyView
        self.avatarView = avatar.map {
            PetGreetingAvatarView(frame: NSRect(x: 10, y: 14, width: 28, height: 28), image: $0, theme: theme)
        }
        self.glassCard = makeGlass(content: bodyView, radius: 19, clear: clear, textSurface: true, tintStrength: 0, contrastFloor: 0)
        super.init(frame: NSRect(x: 0, y: 0, width: fixedWidth, height: 56))

        if let avatarView { body.addSubview(avatarView) }
        nameLabel.stringValue = theme.speakerName
        nameLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        nameLabel.textColor = theme.accentColor
        body.addSubview(nameLabel)

        backendBadge.stringValue = backendLabel
        backendBadge.font = .systemFont(ofSize: 9.5, weight: .medium)
        backendBadge.textColor = .tertiaryLabelColor
        body.addSubview(backendBadge)

        closeButton.isBordered = false
        closeButton.title = ""
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭闲聊回复")?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.setAccessibilityLabel("关闭闲聊回复")
        body.addSubview(closeButton)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 12)
        textView.textColor = .labelColor
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        body.addSubview(scroll)

        typingDots.color = theme.accentColor
        body.addSubview(typingDots)

        glassCard.autoresizingMask = [.width, .height]
        addSubview(glassCard)
        setThinking(true)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func closeTapped() { onClose?() }

    func setThinking(_ active: Bool) {
        thinking = active
        typingDots.isHidden = !active
        scroll.isHidden = active
        if active {
            typingDots.start()
            resizeToFit(height: 54)
        } else {
            typingDots.stop()
        }
    }

    var smoothResize: () -> Bool = { false }
    private var heightTimer: Timer?
    private var targetHeight: CGFloat = 54
    private func fitReply(_ height: CGFloat) {
        guard targetHeight != height || heightTimer == nil && frame.height != height else { return }
        targetHeight = height
        heightTimer?.invalidate()
        let start = frame.height
        guard smoothResize(), abs(start-height) > 1 else { resizeToFit(height: height); return }
        let time = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1/60, repeats: true) { [weak self] timer in
            guard let self, self.window != nil else { timer.invalidate(); return }
            let t = self.smoothResize() ? min(1,(ProcessInfo.processInfo.systemUptime-time)/0.14) : 1
            self.resizeToFit(height: (start+(height-start)*(1-pow(1-t,3))).rounded())
            self.textView.scrollToEndOfDocument(nil)
            if t >= 1 { timer.invalidate(); self.heightTimer = nil }
        }
        heightTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func setText(_ text: String) {
        if thinking {
            setThinking(false)
            if smoothResize() {
                scroll.alphaValue = 0
                NSAnimationContext.runAnimationGroup { $0.duration = 0.14; scroll.animator().alphaValue = 1 }
            }
        }
        guard textView.string != text else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2.2
        textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]))
        let textX: CGFloat = hasAvatar ? 47 : 13
        let textW = fixedWidth - textX - 13
        textView.frame.size.width = textW
        textView.textContainer?.containerSize = NSSize(width: textW, height: .greatestFiniteMagnitude)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 18
        let desiredHeight = min(maxCardHeight, max(54, ceil(used) + 36))
        fitReply(desiredHeight)
        textView.scrollToEndOfDocument(nil)
    }

    private func resizeToFit(height: CGFloat) {
        let nextSize = NSSize(width: fixedWidth, height: height)
        if frame.size != nextSize {
            frame.size = nextSize
            glassCard.frame = bounds
            body.frame = bounds
            layoutSubviews()
            onSizeChanged?(nextSize)
        } else {
            layoutSubviews()
        }
    }

    private func layoutSubviews() {
        let h = bounds.height
        let textX: CGFloat = hasAvatar ? 47 : 13
        let headerY = h - 22
        if let avatarView {
            avatarView.frame = NSRect(x: 10, y: h - 38, width: 28, height: 28)
        }
        let nameW = ceil(nameLabel.intrinsicContentSize.width) + 2
        nameLabel.frame = NSRect(x: textX, y: headerY, width: nameW, height: 13)
        let badgeW = ceil(backendBadge.intrinsicContentSize.width) + 4
        backendBadge.frame = NSRect(x: textX + nameW + 5, y: headerY, width: badgeW, height: 13)
        closeButton.frame = NSRect(x: fixedWidth - 26, y: h - 26, width: 18, height: 18)
        typingDots.frame = NSRect(x: textX, y: 12, width: 140, height: 16)
        scroll.frame = NSRect(x: textX, y: 10, width: fixedWidth - textX - 13, height: max(18, h - 35))
        textView.frame.size.width = scroll.contentSize.width
    }

    deinit { typingDots.stop() }
}

private final class PetTypingDotsView: NSView {
    var color: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    private var timer: Timer?
    private var phase: Int = 0
    private let hint = NSTextField(labelWithString: "正在想回复")

    override init(frame: NSRect) {
        super.init(frame: frame)
        hint.font = .systemFont(ofSize: 11.5)
        hint.textColor = .secondaryLabelColor
        addSubview(hint)
    }
    required init?(coder: NSCoder) { nil }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.28, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.phase = (self.phase + 1) % 3
            self.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    override func layout() {
        super.layout()
        let w = ceil(hint.intrinsicContentSize.width) + 2
        hint.frame = NSRect(x: 0, y: 0, width: w, height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let baseX = ceil(hint.intrinsicContentSize.width) + 7
        for i in 0..<3 {
            let active = i == phase
            let r: CGFloat = active ? 2.6 : 2.0
            let y: CGFloat = active ? 7.5 : 6.0
            color.withAlphaComponent(active ? 0.95 : 0.35).setFill()
            NSBezierPath(ovalIn: NSRect(x: baseX + CGFloat(i) * 8 - r, y: y - r, width: r * 2, height: r * 2)).fill()
        }
    }
}

private final class PetGreetingCardBody: NSView {
    private let theme: PetGreetingTheme
    var onClick: (() -> Void)?

    init(frame: NSRect, theme: PetGreetingTheme) {
        self.theme = theme
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }

    override func mouseUp(with event: NSEvent) {
        onClick?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 18.5, yRadius: 18.5)
        theme.tintFill.setFill()
        path.fill()
        theme.borderStroke.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

private final class PetGreetingAvatarView: NSView {
    private let avatar: NSImage
    private let theme: PetGreetingTheme

    init(frame: NSRect, image: NSImage, theme: PetGreetingTheme) {
        self.avatar = image
        self.theme = theme
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let circle = bounds.insetBy(dx: 0.8, dy: 0.8)
        let clip = NSBezierPath(ovalIn: circle)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        theme.tintFill.setFill()
        clip.fill()
        avatar.draw(in: circle, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        theme.borderStroke.setStroke()
        clip.lineWidth = 1.0
        clip.stroke()
    }
}
