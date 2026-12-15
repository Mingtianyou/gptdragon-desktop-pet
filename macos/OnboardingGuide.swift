import AppKit
import ImageIO

// Apple-style centered 6-page Welcome, Permissions & Tips Tour ("What's New / First Meet").
// Combines first-launch companion greeting, interactive setup/permissions selection, and feature demos.
struct OnboardingContext {
    var selectedCharacterID: () -> String
    var selectCharacter: (String) -> Void
    var currentSize: () -> CGFloat
    var selectSize: (CGFloat) -> Void
    var currentAppearance: () -> AppAppearanceMode
    var selectAppearance: (AppAppearanceMode) -> Void
    var aiCompanionEnabled: () -> Bool
    var setAICompanion: (Bool) -> Void
    var accessibilityGranted: () -> Bool
    var requestAccessibility: () -> Void
    var musicEnabled: () -> Bool
    var setMusicEnabled: (Bool) -> Void
    var onlineLyricsEnabled: () -> Bool
    var setOnlineLyrics: (Bool) -> Void
    var notificationsEnabled: () -> Bool
    var toggleNotifications: () -> Void
    var loginItemEnabled: () -> Bool
    var setLoginItem: (Bool) -> Void
}

final class OnboardingGuidePanel: NSView {
    struct FeatureItem {
        let symbol: String
        let tint: NSColor
        let title: String
        let detail: String
    }

    struct Page {
        let badge: String
        let title: String
        let subtitle: String
        let accent: NSColor
        let kind: StageKind
        let items: [FeatureItem]
    }

    enum StageKind {
        case firstMeetSetup
        case permissionsSetup
        case aiWorkspace
        case musicLyrics
        case fileToolbox
        case localAI
        case tipsAndCredits
    }

    static let currentVersion = "2.1"
    static let seenVersionKey = "PerchWelcomeGuideVersion"
    static let preferredSize = NSSize(width: 540, height: 496)

    var onClose: (() -> Void)?

    private let context: OnboardingContext
    private let pages: [Page]
    private var currentPage = 0

    private let closeButton = NSButton()
    private let badgePill = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let pageContainer = NSView()
    private let stageView = OnboardingStageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var itemViews: [OnboardingFeatureRow] = []

    // Interactive setup controls for Page 1 & Page 2
    private let setupControlsHost = NSView()
    private let characterControl = NSSegmentedControl(labels: ["白龙娘", AppEdition.isPublic ? "莹莹" : "莹莹"], trackingMode: .selectOne, target: nil, action: nil)
    private let sizeControl = NSSegmentedControl(labels: ["精致", "适中", "醒目"], trackingMode: .selectOne, target: nil, action: nil)
    private let themeControl = NSSegmentedControl(labels: ["跟随系统", "浅色白天", "深色夜晚"], trackingMode: .selectOne, target: nil, action: nil)
    private let setupRowLabels: [NSTextField] = [
        NSTextField(labelWithString: "陪伴角色"),
        NSTextField(labelWithString: "桌宠大小"),
        NSTextField(labelWithString: "外观主题")
    ]

    private let permissionsHost = NSView()
    private var permissionRows: [OnboardingPermissionRow] = []
    private let permissionFootnote = NSTextField(labelWithString: "仅对你勾选的项目发起系统授权，随时可在「桌宠设置 → 功能与权限」修改")

    private let divider = NSView()
    private let prevButton = NSButton()
    private let skipButton = NSButton()
    private let nextButton = NSButton()
    private var dotButtons: [NSButton] = []

    init(frame: NSRect, context: OnboardingContext) {
        self.context = context
        self.pages = Self.makePages()
        super.init(frame: frame)
        wantsLayer = true
        buildUI()
        applyPage(0, animated: false)
    }

    required init?(coder: NSCoder) { nil }

    static func shouldShowOnLaunch(defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: seenVersionKey) != currentVersion
    }

    static func markSeen(defaults: UserDefaults = .standard) {
        defaults.set(currentVersion, forKey: seenVersionKey)
    }

    func refreshDynamicStates() {
        syncSetupControls()
        syncPermissionRows()
        stageView.selectedCharacterID = context.selectedCharacterID()
        stageView.needsDisplay = true
    }

    func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 123:
            if currentPage > 0 { goPrevious(); return true }
        case 124:
            if currentPage + 1 < pages.count { goNext(); return true }
        case 36, 76:
            goNext(); return true
        default: break
        }
        return false
    }

    func stopAnimations() { stageView.stop() }
    func startAnimations() { stageView.start() }

    private func buildUI() {
        badgePill.wantsLayer = true
        badgePill.layer?.cornerRadius = 10
        badgePill.layer?.cornerCurve = .continuous
        badgeLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        badgeLabel.alignment = .center
        badgePill.addSubview(badgeLabel)
        addSubview(badgePill)

        closeButton.isBordered = false
        closeButton.title = ""
        closeButton.image = GlassMetrics.symbol("xmark", label: "关闭功能介绍", size: 11)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 12
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.setAccessibilityLabel("关闭功能介绍")
        addSubview(closeButton)

        pageContainer.wantsLayer = true
        addSubview(pageContainer)

        stageView.wantsLayer = true
        stageView.onCharacterTap = { [weak self] id in
            self?.context.selectCharacter(id)
            self?.refreshDynamicStates()
        }
        pageContainer.addSubview(stageView)

        titleLabel.font = .systemFont(ofSize: 19, weight: .bold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .left
        titleLabel.lineBreakMode = .byTruncatingTail
        pageContainer.addSubview(titleLabel)

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .left
        subtitleLabel.lineBreakMode = .byTruncatingTail
        pageContainer.addSubview(subtitleLabel)

        for _ in 0..<3 {
            let row = OnboardingFeatureRow()
            itemViews.append(row)
            pageContainer.addSubview(row)
        }

        // Page 1 interactive setup host
        characterControl.segmentStyle = .rounded
        characterControl.target = self
        characterControl.action = #selector(characterChanged)
        sizeControl.segmentStyle = .rounded
        sizeControl.target = self
        sizeControl.action = #selector(sizeChanged)
        themeControl.segmentStyle = .rounded
        themeControl.target = self
        themeControl.action = #selector(themeChanged)
        for label in setupRowLabels {
            label.font = .systemFont(ofSize: 12.5, weight: .semibold)
            label.textColor = .labelColor
            setupControlsHost.addSubview(label)
        }
        for control in [characterControl, sizeControl, themeControl] {
            control.controlSize = .regular
            setupControlsHost.addSubview(control)
        }
        setupControlsHost.isHidden = true
        pageContainer.addSubview(setupControlsHost)

        // Page 2 interactive permissions host
        for _ in 0..<5 {
            let row = OnboardingPermissionRow()
            permissionRows.append(row)
            permissionsHost.addSubview(row)
        }
        permissionFootnote.font = .systemFont(ofSize: 10.5)
        permissionFootnote.textColor = .tertiaryLabelColor
        permissionFootnote.alignment = .center
        permissionsHost.addSubview(permissionFootnote)
        permissionsHost.isHidden = true
        pageContainer.addSubview(permissionsHost)

        divider.wantsLayer = true
        addSubview(divider)

        prevButton.isBordered = false
        prevButton.font = .systemFont(ofSize: 12.5, weight: .medium)
        prevButton.wantsLayer = true
        prevButton.layer?.cornerRadius = 14
        prevButton.layer?.cornerCurve = .continuous
        prevButton.target = self
        prevButton.action = #selector(goPrevious)
        addSubview(prevButton)

        skipButton.isBordered = false
        skipButton.font = .systemFont(ofSize: 12, weight: .medium)
        skipButton.target = self
        skipButton.action = #selector(closeTapped)
        addSubview(skipButton)

        nextButton.isBordered = false
        nextButton.font = .systemFont(ofSize: 12.5, weight: .semibold)
        nextButton.wantsLayer = true
        nextButton.layer?.cornerRadius = 14
        nextButton.layer?.cornerCurve = .continuous
        nextButton.target = self
        nextButton.action = #selector(goNext)
        addSubview(nextButton)

        for i in 0..<pages.count {
            let dot = NSButton()
            dot.isBordered = false
            dot.title = ""
            dot.tag = i
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.cornerCurve = .continuous
            dot.target = self
            dot.action = #selector(selectDot(_:))
            dot.setAccessibilityLabel("第 \(i + 1) 页")
            dotButtons.append(dot)
            addSubview(dot)
        }

        updateChromeColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChromeColors()
        stageView.needsDisplay = true
        itemViews.forEach { $0.refreshAppearance() }
        permissionRows.forEach { $0.refreshAppearance() }
    }

    private func updateChromeColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let page = pages[currentPage]
        effectiveAppearance.performAsCurrentDrawingAppearance {
            badgePill.layer?.backgroundColor = page.accent.withAlphaComponent(dark ? 0.20 : 0.12).cgColor
            badgeLabel.textColor = page.accent
            closeButton.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.07).cgColor
            divider.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.08).cgColor
            prevButton.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.07).cgColor
            prevButton.attributedTitle = NSAttributedString(
                string: "上一页",
                attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .medium), .foregroundColor: NSColor.labelColor]
            )
            skipButton.attributedTitle = NSAttributedString(
                string: "跳过",
                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
            )
            nextButton.layer?.backgroundColor = page.accent.withAlphaComponent(dark ? 0.92 : 0.96).cgColor
            let nextTitle = currentPage + 1 == pages.count ? "开始陪伴" : "继续"
            nextButton.attributedTitle = NSAttributedString(
                string: nextTitle,
                attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor.white]
            )
            for (idx, dot) in dotButtons.enumerated() {
                dot.layer?.backgroundColor = (idx == currentPage
                    ? page.accent
                    : NSColor.labelColor.withAlphaComponent(dark ? 0.24 : 0.18)).cgColor
            }
        }
    }

    private func syncSetupControls() {
        characterControl.selectedSegment = context.selectedCharacterID() == "jiyingying" ? 1 : 0
        let size = context.currentSize()
        sizeControl.selectedSegment = size < 148 ? 0 : (size > 176 ? 2 : 1)
        switch context.currentAppearance() {
        case .system: themeControl.selectedSegment = 0
        case .light: themeControl.selectedSegment = 1
        case .dark: themeControl.selectedSegment = 2
        }
    }

    private func syncPermissionRows() {
        let ax = context.accessibilityGranted()
        let music = context.musicEnabled()
        let lyrics = context.onlineLyricsEnabled()
        let notif = context.notificationsEnabled()
        let login = context.loginItemEnabled()
        let ai = context.aiCompanionEnabled()

        let specs: [(String, NSColor, String, String, Bool, Bool, (Bool) -> Void)] = [
            ("link", .systemPurple, "外部 AI 任务联动",
             ai ? "🟢 已开启 · 监控 Antigravity / Gemini" : "⚪ 已关闭 · 仅显示本地 Codex", ai, false, { [weak self] on in
                 self?.context.setAICompanion(on)
                 self?.syncPermissionRows()
             }),
            ("accessibility", .systemBlue, "桌面审批与待播选歌（辅助功能）",
             ax ? "🟢 已获得系统辅助功能授权" : "🟡 未授权 · 打开后将前往系统授权", ax, true, { [weak self] _ in
                 self?.context.requestAccessibility()
                 DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.syncPermissionRows() }
             }),
            ("music.note", .systemPink, "随 Apple Music 唱歌与歌词",
             music ? (lyrics ? "🟢 已开启音乐与联网歌词" : "🟢 已开启音乐（可顺手开启下方歌词）") : "⚪ 未开启 · 勾选后联动播控", music, false, { [weak self] on in
                 self?.context.setMusicEnabled(on)
                 if on && self?.context.onlineLyricsEnabled() == false {
                     self?.context.setOnlineLyrics(true)
                 }
                 self?.syncPermissionRows()
             }),
            ("music.note.list", .systemOrange, "联网匹配实时歌词",
             lyrics ? "🟢 网易云 + LRCLIB 自动匹配" : "⚪ 关闭 · 仅读本地导入 LRC", lyrics, false, { [weak self] on in
                 self?.context.setOnlineLyrics(on)
                 self?.syncPermissionRows()
             }),
            ("power.circle", .systemGreen, "系统通知与开机自启",
             (login ? "🟢 已开机自启" : "⚪ 未自启") + " · " + (notif ? "通知已开" : "点击授权通知"), login, false, { [weak self] on in
                 self?.context.setLoginItem(on)
                 if on && self?.context.notificationsEnabled() == false {
                     self?.context.toggleNotifications()
                 }
                 DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.syncPermissionRows() }
             })
        ]

        for (i, row) in permissionRows.enumerated() where i < specs.count {
            let s = specs[i]
            row.configure(symbol: s.0, tint: s.1, title: s.2, detail: s.3, isOn: s.4, isActionButton: s.5, action: s.6)
        }
    }

    private func applyPage(_ index: Int, animated: Bool) {
        guard pages.indices.contains(index) else { return }
        currentPage = index
        let page = pages[index]

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.20
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            pageContainer.layer?.add(transition, forKey: "pageSwitch")
        }

        badgeLabel.stringValue = "\(page.badge)  ·  \(index + 1) / \(pages.count)"
        titleLabel.stringValue = page.title
        subtitleLabel.stringValue = page.subtitle
        stageView.selectedCharacterID = context.selectedCharacterID()
        stageView.configure(kind: page.kind, accent: page.accent)

        let isSetup = page.kind == .firstMeetSetup
        let isPerms = page.kind == .permissionsSetup
        stageView.isHidden = isPerms
        setupControlsHost.isHidden = !isSetup
        permissionsHost.isHidden = !isPerms

        for (i, row) in itemViews.enumerated() {
            if !isSetup && !isPerms && i < page.items.count {
                row.isHidden = false
                row.configure(page.items[i])
            } else {
                row.isHidden = true
            }
        }
        if isSetup { syncSetupControls() }
        if isPerms { syncPermissionRows() }

        prevButton.isHidden = index == 0
        skipButton.isHidden = index + 1 == pages.count
        updateChromeColors()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        let badgeW = max(116, ceil(badgeLabel.intrinsicContentSize.width) + 22)
        badgePill.frame = NSRect(x: 22, y: h - 38, width: badgeW, height: 21)
        badgeLabel.frame = NSRect(x: 0, y: 3, width: badgeW, height: 15)
        closeButton.frame = NSRect(x: w - 44, y: h - 40, width: 24, height: 24)

        let footerH: CGFloat = 58
        pageContainer.frame = NSRect(x: 0, y: footerH, width: w, height: h - footerH - 46)

        let pad: CGFloat = 22
        let cw = pageContainer.bounds.width - pad * 2
        let ch = pageContainer.bounds.height

        let kind = pages[currentPage].kind
        if kind == .permissionsSetup {
            titleLabel.frame = NSRect(x: pad, y: ch - 28, width: cw, height: 24)
            subtitleLabel.frame = NSRect(x: pad, y: ch - 47, width: cw, height: 16)
            permissionsHost.frame = NSRect(x: pad, y: 8, width: cw, height: ch - 64)
            let rowH: CGFloat = 54
            let topY = permissionsHost.bounds.height
            for (i, row) in permissionRows.enumerated() {
                row.frame = NSRect(x: 0, y: topY - CGFloat(i + 1) * rowH, width: cw, height: rowH - 6)
            }
            permissionFootnote.frame = NSRect(x: 0, y: 4, width: cw, height: 16)
        } else {
            let stageH: CGFloat = 172
            stageView.frame = NSRect(x: pad, y: ch - stageH, width: cw, height: stageH)
            let titleY = stageView.frame.minY - 34
            titleLabel.frame = NSRect(x: pad, y: titleY, width: cw, height: 24)
            subtitleLabel.frame = NSRect(x: pad, y: titleY - 19, width: cw, height: 16)

            if kind == .firstMeetSetup {
                let hostTop = subtitleLabel.frame.minY - 14
                setupControlsHost.frame = NSRect(x: pad, y: 8, width: cw, height: hostTop - 8)
                let controls: [NSSegmentedControl] = [characterControl, sizeControl, themeControl]
                let rowH: CGFloat = 42
                for i in 0..<3 {
                    let y = setupControlsHost.bounds.height - CGFloat(i + 1) * rowH + 6
                    setupRowLabels[i].frame = NSRect(x: 2, y: y + 4, width: 88, height: 18)
                    controls[i].frame = NSRect(x: 100, y: y, width: cw - 102, height: 26)
                }
            } else {
                let rowsTop = subtitleLabel.frame.minY - 12
                let rowH: CGFloat = 46
                for (i, row) in itemViews.enumerated() {
                    row.frame = NSRect(x: pad, y: rowsTop - CGFloat(i + 1) * rowH, width: cw, height: rowH - 4)
                }
            }
        }

        divider.frame = NSRect(x: 22, y: footerH, width: w - 44, height: 0.5)
        prevButton.frame = NSRect(x: 22, y: 15, width: 72, height: 28)
        skipButton.frame = NSRect(x: prevButton.isHidden ? 22 : 102, y: 15, width: 44, height: 28)
        let isLast = currentPage + 1 == pages.count
        let nextW: CGFloat = isLast ? 106 : 84
        nextButton.frame = NSRect(x: w - 22 - nextW, y: 15, width: nextW, height: 28)

        let dotGap: CGFloat = 6
        let totalDotsW = dotButtons.enumerated().reduce(CGFloat(0)) { acc, pair in
            acc + (pair.offset == currentPage ? 18 : 6) + (pair.offset > 0 ? dotGap : 0)
        }
        var dotX = round((w - totalDotsW) / 2)
        for (idx, dot) in dotButtons.enumerated() {
            let dw: CGFloat = idx == currentPage ? 18 : 6
            dot.frame = NSRect(x: dotX, y: 26, width: dw, height: 6)
            dotX += dw + dotGap
        }
    }

    @objc private func characterChanged() {
        context.selectCharacter(characterControl.selectedSegment == 1 ? "jiyingying" : "dragon")
        refreshDynamicStates()
    }

    @objc private func sizeChanged() {
        let sizes: [CGFloat] = [136, 160, 192]
        let idx = max(0, min(sizes.count - 1, sizeControl.selectedSegment))
        context.selectSize(sizes[idx])
    }

    @objc private func themeChanged() {
        let modes: [AppAppearanceMode] = [.system, .light, .dark]
        let idx = max(0, min(modes.count - 1, themeControl.selectedSegment))
        context.selectAppearance(modes[idx])
    }

    @objc private func closeTapped() {
        Self.markSeen()
        onClose?()
    }

    @objc private func goPrevious() {
        guard currentPage > 0 else { return }
        applyPage(currentPage - 1, animated: true)
    }

    @objc private func goNext() {
        if currentPage + 1 < pages.count {
            applyPage(currentPage + 1, animated: true)
        } else {
            Self.markSeen()
            onClose?()
        }
    }

    @objc private func selectDot(_ sender: NSButton) {
        let target = sender.tag
        guard target != currentPage, pages.indices.contains(target) else { return }
        applyPage(target, animated: true)
    }

    private static func makePages() -> [Page] {
        [
            Page(
                badge: "初次见面",
                title: "你好，挑一位桌面小搭档吧",
                subtitle: "点击立绘或下方选项实时预览，半分钟即可完成初始化（可随时跳过）",
                accent: .systemBlue,
                kind: .firstMeetSetup,
                items: []
            ),
            Page(
                badge: "功能与权限",
                title: "按你的需要开启功能与权限",
                subtitle: "下载首次打开即可一次选好，未勾选的功能不会弹窗打扰",
                accent: .systemIndigo,
                kind: .permissionsSetup,
                items: []
            ),
            Page(
                badge: "AI 工作搭档",
                title: "多 AI 进度浮窗与精简桌面审批",
                subtitle: "把 Codex、Antigravity 与 Gemini 的状态收进一只安静的桌宠",
                accent: .systemPurple,
                kind: .aiWorkspace,
                items: [
                    FeatureItem(symbol: "waveform.path", tint: .systemBlue, title: "统一任务活动与 3D 进度浮窗",
                                detail: "点任务卡右上角展开步骤清单与工具历史，单击卡片直达对应对话"),
                    FeatureItem(symbol: "checkmark.shield", tint: .systemPurple, title: "精简桌面审批与一键确认",
                                detail: "超长命令自动缩写精简（可展开原文），不用切窗口即可批准或选答"),
                    FeatureItem(symbol: "folder.badge.gearshape", tint: .systemTeal, title: "交付文件、额度提醒与离开回顾",
                                detail: "完工自动展示产出文件，低额度/重置及时提醒，离开 3 分钟回来汇总")
                ]
            ),
            Page(
                badge: "音乐与闲聊",
                title: "液态玻璃听歌、歌词与随手闲聊",
                subtitle: "联动 Apple Music 与多路闲聊引擎，日夜双主题清晰通透",
                accent: .systemPink,
                kind: .musicLyrics,
                items: [
                    FeatureItem(symbol: "music.note.list", tint: .systemPink, title: "单击封面切三行歌词 · 网易云+LRCLIB",
                                detail: "收起为纤巧单行歌词，白天石墨微光、夜晚纯白显示，日夜自动跟随"),
                    FeatureItem(symbol: "bubble.left.and.bubble.right", tint: .systemBlue, title: "底栏与音乐卡片随时开聊",
                                detail: "内置按角色保存的闲聊记录（满 40 条或 7 天自动清理，支持单条删除）"),
                    FeatureItem(symbol: "sparkles", tint: .systemOrange, title: "多种闲聊引擎自由切换",
                                detail: "可选本机 Ollama 离线免额度、复用 Codex、Gemini 免费额度或 DeepSeek")
                ]
            ),
            Page(
                badge: "文件百宝箱",
                title: "随手拖给桌宠，原生离线处理",
                subtitle: "常规转换与中转调用 macOS 原生框架完成，无需安装任何外部模型",
                accent: .systemOrange,
                kind: .fileToolbox,
                items: [
                    FeatureItem(symbol: "tray.and.arrow.down", tint: .systemOrange, title: "跨窗口文件中转站",
                                detail: "拖入即暂存，悬停预览、点击固定，支持多选、隔空投送与撤销取出"),
                    FeatureItem(symbol: "wand.and.stars", tint: .systemPurple, title: "按住 Shift 拖入直达百宝箱",
                                detail: "一键智能抠图、中英 OCR 提字、长图拼接、PDF 拆合与视频抽首尾帧"),
                    FeatureItem(symbol: "doc.richtext", tint: .systemGreen, title: "Pages / Keynote 静默转 PDF",
                                detail: "优先直抽预览或后台隐藏转换，不弹窗抢焦点，隐私文件绝不上传")
                ]
            ),
            Page(
                badge: "本地离线 AI",
                title: "可选加装 Ollama，解锁桌面离线微脑",
                subtitle: "纯可选扩展——不装也能正常使用以上全部功能；装上后零费用且数据不出本机",
                accent: .systemTeal,
                kind: .localAI,
                items: [
                    FeatureItem(symbol: "arrow.down.circle", tint: .systemBlue, title: "下载要求：自装 Ollama + 轻量模型（约 2.1 GB）",
                                detail: "推荐 qwen2.5:3b，Apple Silicon 加速；装后在「闲聊设置」自动识别免填 Key"),
                    FeatureItem(symbol: "memorychip", tint: .systemGreen, title: "电脑影响：闲时 22 MB，用完 2 分钟自动卸回 0 GB",
                                detail: "推理临时占 ~2 GB 内存、不常驻耗电；隐私文件与剪贴板 100% 留在本机"),
                    FeatureItem(symbol: "sparkles", tint: .systemPurple, title: "解锁能力：文档/剪贴板 AI、审批白话与记忆本",
                                detail: "中转站点 ✨ 总结/翻译/智能改名/解报错，另附完工与听歌短评、离线闲聊")
                ]
            ),
            Page(
                badge: "上手小技巧",
                title: "几个高频顺手的操作姿势",
                subtitle: "随时可在右键菜单或「桌宠设置 → 数据」再次打开本指南",
                accent: .systemIndigo,
                kind: .tipsAndCredits,
                items: [
                    FeatureItem(symbol: "sparkles", tint: .systemBlue, title: "三档活跃度与自然生活感",
                                detail: "行为设置可切安静/自然/活泼，久置会看书犯困、连点有彩蛋反应"),
                    FeatureItem(symbol: "arrow.up.left.and.arrow.down.right", tint: .systemTeal, title: "全屏自动避让、多屏记忆与低功耗待机",
                                detail: "看全屏视频自动隐身，外接屏自动归位，待机 12fps 轻省不打扰工作"),
                    FeatureItem(symbol: "heart.text.square", tint: .systemPink, title: "致谢与许可说明",
                                detail: "白龙娘角色设定致谢 @ZipZipPipe（bilibili），感谢开源社区生态")
                ]
            )
        ]
    }
}

private final class OnboardingPermissionRow: NSView {
    private let card = NSView()
    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let toggleSwitch = NSSwitch()
    private let actionButton = NSButton()
    private var tintColor: NSColor = .systemBlue
    private var handler: ((Bool) -> Void)?
    private var buttonMode = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.cornerCurve = .continuous
        card.layer?.borderWidth = 0.5
        addSubview(card)

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = 8
        iconBadge.layer?.cornerCurve = .continuous
        card.addSubview(iconBadge)

        iconView.imageScaling = .scaleProportionallyDown
        iconBadge.addSubview(iconView)

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(titleLabel)

        detailLabel.font = .systemFont(ofSize: 10.5)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(detailLabel)

        toggleSwitch.controlSize = .small
        toggleSwitch.target = self
        toggleSwitch.action = #selector(switched)
        card.addSubview(toggleSwitch)

        actionButton.isBordered = false
        actionButton.wantsLayer = true
        actionButton.layer?.cornerRadius = 11
        actionButton.layer?.cornerCurve = .continuous
        actionButton.target = self
        actionButton.action = #selector(buttonTapped)
        actionButton.isHidden = true
        card.addSubview(actionButton)
    }
    required init?(coder: NSCoder) { nil }

    func configure(symbol: String, tint: NSColor, title: String, detail: String,
                   isOn: Bool, isActionButton: Bool, action: @escaping (Bool) -> Void) {
        tintColor = tint
        handler = action
        buttonMode = isActionButton
        iconView.image = GlassMetrics.symbol(symbol, label: title, size: 13)
        titleLabel.stringValue = title
        detailLabel.stringValue = detail
        toggleSwitch.state = isOn ? .on : .off
        toggleSwitch.isHidden = isActionButton
        actionButton.isHidden = !isActionButton
        let btnTitle = isOn ? "已授权" : "前往授权"
        actionButton.attributedTitle = NSAttributedString(
            string: btnTitle,
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                         .foregroundColor: isOn ? NSColor.systemGreen : NSColor.white]
        )
        refreshAppearance(authorized: isOn)
        needsLayout = true
    }

    func refreshAppearance(authorized: Bool = false) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.08 : 0.045).cgColor
            card.layer?.borderColor = NSColor.labelColor.withAlphaComponent(dark ? 0.14 : 0.08).cgColor
            iconBadge.layer?.backgroundColor = tintColor.withAlphaComponent(dark ? 0.22 : 0.13).cgColor
            iconView.contentTintColor = tintColor
            if buttonMode {
                let granted = toggleSwitch.state == .on || authorized
                actionButton.layer?.backgroundColor = granted
                    ? NSColor.systemGreen.withAlphaComponent(dark ? 0.20 : 0.14).cgColor
                    : tintColor.withAlphaComponent(0.92).cgColor
            }
        }
    }

    override func layout() {
        super.layout()
        card.frame = bounds
        let h = card.bounds.height
        let w = card.bounds.width
        iconBadge.frame = NSRect(x: 10, y: round((h - 28) / 2), width: 28, height: 28)
        iconView.frame = NSRect(x: 6, y: 6, width: 16, height: 16)
        let rightW: CGFloat = buttonMode ? 76 : 44
        toggleSwitch.frame = NSRect(x: w - 46, y: round((h - 20) / 2), width: 34, height: 20)
        actionButton.frame = NSRect(x: w - 76, y: round((h - 22) / 2), width: 66, height: 22)
        let textX: CGFloat = 48
        let textW = max(0, w - textX - rightW - 8)
        titleLabel.frame = NSRect(x: textX, y: h - 22, width: textW, height: 16)
        detailLabel.frame = NSRect(x: textX, y: 6, width: textW, height: 14)
    }

    @objc private func switched() { handler?(toggleSwitch.state == .on) }
    @objc private func buttonTapped() { handler?(true) }
}

private final class OnboardingFeatureRow: NSView {
    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var tintColor: NSColor = .systemBlue

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = 9
        iconBadge.layer?.cornerCurve = .continuous
        addSubview(iconBadge)

        iconView.imageScaling = .scaleProportionallyDown
        iconBadge.addSubview(iconView)

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        detailLabel.font = .systemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        addSubview(detailLabel)
    }
    required init?(coder: NSCoder) { nil }

    func configure(_ item: OnboardingGuidePanel.FeatureItem) {
        tintColor = item.tint
        iconView.image = GlassMetrics.symbol(item.symbol, label: item.title, size: 14)
        titleLabel.stringValue = item.title
        detailLabel.stringValue = item.detail
        refreshAppearance()
    }

    func refreshAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconBadge.layer?.backgroundColor = tintColor.withAlphaComponent(dark ? 0.22 : 0.13).cgColor
            iconView.contentTintColor = tintColor
        }
    }

    override func layout() {
        super.layout()
        let badgeSize: CGFloat = 30
        iconBadge.frame = NSRect(x: 0, y: round((bounds.height - badgeSize) / 2), width: badgeSize, height: badgeSize)
        iconView.frame = NSRect(x: 6, y: 6, width: 18, height: 18)
        let textX: CGFloat = badgeSize + 11
        let textW = max(0, bounds.width - textX)
        titleLabel.frame = NSRect(x: textX, y: bounds.height - 20, width: textW, height: 17)
        detailLabel.frame = NSRect(x: textX, y: 4, width: textW, height: 15)
    }
}

private final class OnboardingStageView: NSView {
    var selectedCharacterID = "dragon"
    var onCharacterTap: ((String) -> Void)?
    private var kind: OnboardingGuidePanel.StageKind = .firstMeetSetup
    private var accent: NSColor = .systemBlue
    private var phase: CGFloat = 0
    private var timer: Timer?
    private lazy var dragonPortrait: CGImage? = Self.loadCharacterFrame("idle")
    private lazy var yingyingPortrait: CGImage? = Self.loadCharacterFrame("jiyingying-idle")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    deinit { timer?.invalidate() }

    func configure(kind: OnboardingGuidePanel.StageKind, accent: NSColor) {
        self.kind = kind
        self.accent = accent
        needsDisplay = true
    }

    func start() {
        guard timer == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.phase += 1.0 / 30
            if self.phase > 1000 { self.phase = 0 }
            self.needsDisplay = true
        }
        t.tolerance = 0.012
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard kind == .firstMeetSetup else { super.mouseDown(with: event); return }
        let p = convert(event.locationInWindow, from: nil)
        onCharacterTap?(p.x >= bounds.midX ? "jiyingying" : "dragon")
    }

    private static func loadCharacterFrame(_ action: String) -> CGImage? {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Actions/\(action)", isDirectory: true),
              let source = CGImageSourceCreateWithURL(dir.appendingPathComponent("000.png") as CFURL, nil),
              let strip = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let frameW = min(384, strip.width)
        let frameH = min(416, strip.height)
        return strip.cropping(to: CGRect(x: 0, y: 0, width: frameW, height: frameH))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bgTop = accent.withAlphaComponent(dark ? 0.16 : 0.10)
        let bgBot = dark ? NSColor(white: 1.0, alpha: 0.04) : NSColor(white: 0.0, alpha: 0.025)
        if let grad = NSGradient(starting: bgTop, ending: bgBot) {
            grad.draw(in: bounds, angle: -90)
        }
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        (dark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.08)).setStroke()
        border.lineWidth = 1
        border.stroke()

        switch kind {
        case .firstMeetSetup: drawCompanions(ctx, dark: dark)
        case .permissionsSetup: break
        case .aiWorkspace: drawAIWorkspace(dark: dark)
        case .musicLyrics: drawMusicLyrics(dark: dark)
        case .fileToolbox: drawFileToolbox(dark: dark)
        case .localAI: drawLocalAI(dark: dark)
        case .tipsAndCredits: drawTipsGrid(dark: dark)
        }
    }

    private func drawPillCard(_ rect: NSRect, radius: CGFloat, dark: Bool, tint: NSColor? = nil) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let base = dark ? NSColor(white: 0.15, alpha: 0.78) : NSColor(white: 1.0, alpha: 0.86)
        base.setFill()
        path.fill()
        if let tint {
            tint.withAlphaComponent(dark ? 0.16 : 0.09).setFill()
            path.fill()
        }
        (dark ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.10)).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }

    private func drawText(_ text: String, in rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular,
                          color: NSColor, align: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }

    private func drawCompanions(_ ctx: CGContext, dark: Bool) {
        let bobA = sin(phase * 2.2) * 2.5
        let bobB = sin(phase * 2.2 + 1.4) * 2.5
        let isYingying = selectedCharacterID == "jiyingying"

        let leftRect = NSRect(x: 24, y: 10, width: bounds.width / 2 - 34, height: bounds.height - 54)
        let rightRect = NSRect(x: bounds.midX + 10, y: 10, width: bounds.width / 2 - 34, height: bounds.height - 54)
        for (rect, active, color) in [(leftRect, !isYingying, NSColor.systemOrange), (rightRect, isYingying, NSColor.systemBlue)] {
            let path = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
            color.withAlphaComponent(active ? (dark ? 0.20 : 0.14) : (dark ? 0.05 : 0.03)).setFill()
            path.fill()
            if active {
                color.withAlphaComponent(dark ? 0.72 : 0.58).setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
        }

        if let dragon = dragonPortrait {
            let r = NSRect(x: leftRect.midX - 54, y: 12 + bobA, width: 108, height: 118)
            ctx.saveGState()
            ctx.interpolationQuality = .high
            ctx.draw(dragon, in: r)
            ctx.restoreGState()
        }
        if let yingying = yingyingPortrait {
            let r = NSRect(x: rightRect.midX - 54, y: 12 + bobB, width: 108, height: 118)
            ctx.saveGState()
            ctx.interpolationQuality = .high
            ctx.draw(yingying, in: r)
            ctx.restoreGState()
        }

        let bubble = NSRect(x: bounds.midX - 134, y: bounds.height - 38, width: 268, height: 28)
        drawPillCard(bubble, radius: 14, dark: dark, tint: isYingying ? .systemBlue : .systemOrange)
        let yingName = AppEdition.isPublic ? "莹莹" : "莹莹"
        let line = isYingying ? "“初次见面，我是\(yingName)，以后一起慢慢聊吧。”" : "“初次见面，我是白龙娘！今天也要元气满满哦~”"
        drawText(line,
                 in: NSRect(x: bubble.minX + 10, y: bubble.minY + 6, width: bubble.width - 20, height: 16),
                 size: 11, weight: .medium, color: dark ? .white : .labelColor, align: .center)

        drawText("白龙娘" + (!isYingying ? " ✓" : ""), in: NSRect(x: leftRect.minX, y: 14, width: leftRect.width, height: 14),
                 size: 10.5, weight: .semibold, color: !isYingying ? .systemOrange : .secondaryLabelColor, align: .center)
        drawText(yingName + (isYingying ? " ✓" : ""), in: NSRect(x: rightRect.minX, y: 14, width: rightRect.width, height: 14),
                 size: 10.5, weight: .semibold, color: isYingying ? .systemBlue : .secondaryLabelColor, align: .center)
    }

    private func drawAIWorkspace(dark: Bool) {
        let leftCard = NSRect(x: 20, y: 88, width: 230, height: 64)
        drawPillCard(leftCard, radius: 16, dark: dark)
        let stripe = NSRect(x: leftCard.minX + 9, y: leftCard.minY + 14, width: 3, height: 36)
        NSColor.systemPurple.setFill()
        NSBezierPath(roundedRect: stripe, xRadius: 1.5, yRadius: 1.5).fill()
        drawText("Antigravity · 正在执行任务", in: NSRect(x: leftCard.minX + 20, y: leftCard.maxY - 26, width: 196, height: 16),
                 size: 11.5, weight: .semibold, color: dark ? .white : .labelColor)
        drawText("已完成代码修改与三路编译检查", in: NSRect(x: leftCard.minX + 20, y: leftCard.minY + 15, width: 196, height: 14),
                 size: 10.5, weight: .regular, color: .secondaryLabelColor)

        let approvalCard = NSRect(x: 20, y: 18, width: 230, height: 58)
        drawPillCard(approvalCard, radius: 15, dark: dark, tint: .systemPurple)
        drawText("桌面审批请求 · 一键确认", in: NSRect(x: approvalCard.minX + 14, y: approvalCard.maxY - 23, width: 202, height: 15),
                 size: 11, weight: .semibold, color: dark ? .white : .labelColor)
        let allowRect = NSRect(x: approvalCard.minX + 14, y: approvalCard.minY + 10, width: 72, height: 20)
        NSColor.systemBlue.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: allowRect, xRadius: 10, yRadius: 10).fill()
        drawText("允许运行", in: NSRect(x: allowRect.minX, y: allowRect.minY + 3, width: allowRect.width, height: 14),
                 size: 10, weight: .semibold, color: .white, align: .center)
        let jumpRect = NSRect(x: allowRect.maxX + 8, y: allowRect.minY, width: 76, height: 20)
        NSColor.labelColor.withAlphaComponent(dark ? 0.14 : 0.08).setFill()
        NSBezierPath(roundedRect: jumpRect, xRadius: 10, yRadius: 10).fill()
        drawText("直达对话", in: NSRect(x: jumpRect.minX, y: jumpRect.minY + 3, width: jumpRect.width, height: 14),
                 size: 10, weight: .medium, color: dark ? .white : .labelColor, align: .center)

        let rightCard = NSRect(x: 264, y: 18, width: bounds.width - 284, height: 134)
        drawPillCard(rightCard, radius: 16, dark: dark)
        drawText("多源额度监控", in: NSRect(x: rightCard.minX + 14, y: rightCard.maxY - 26, width: rightCard.width - 28, height: 16),
                 size: 11.5, weight: .semibold, color: dark ? .white : .labelColor)
        let providers: [(String, CGFloat, NSColor)] = [
            ("Codex", 0.82, .systemBlue),
            ("Antigravity", 0.68, .systemPurple),
            ("Gemini", 0.91, .systemTeal)
        ]
        let pulse = 0.03 * sin(phase * 2.0)
        for (idx, item) in providers.enumerated() {
            let y = rightCard.maxY - 56 - CGFloat(idx) * 28
            drawText(item.0, in: NSRect(x: rightCard.minX + 14, y: y, width: 74, height: 15),
                     size: 10.5, weight: .medium, color: .secondaryLabelColor)
            let barBg = NSRect(x: rightCard.minX + 88, y: y + 4, width: rightCard.width - 134, height: 6)
            NSColor.labelColor.withAlphaComponent(dark ? 0.14 : 0.09).setFill()
            NSBezierPath(roundedRect: barBg, xRadius: 3, yRadius: 3).fill()
            let frac = min(1, max(0.1, item.1 + pulse))
            item.2.withAlphaComponent(0.88).setFill()
            NSBezierPath(roundedRect: NSRect(x: barBg.minX, y: barBg.minY, width: barBg.width * frac, height: 6),
                         xRadius: 3, yRadius: 3).fill()
            drawText("\(Int((item.1 * 100).rounded()))%", in: NSRect(x: rightCard.maxX - 40, y: y, width: 28, height: 15),
                     size: 10, weight: .semibold, color: dark ? .white : .labelColor, align: .right)
        }
    }

    private func drawMusicLyrics(dark: Bool) {
        let card = NSRect(x: 24, y: 54, width: bounds.width - 48, height: 98)
        drawPillCard(card, radius: 22, dark: dark)

        let coverRect = NSRect(x: card.minX + 14, y: card.minY + 14, width: 70, height: 70)
        if let grad = NSGradient(starting: NSColor.systemPink.withAlphaComponent(0.85),
                                 ending: NSColor.systemIndigo.withAlphaComponent(0.85)) {
            let clip = NSBezierPath(roundedRect: coverRect, xRadius: 14, yRadius: 14)
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            grad.draw(in: coverRect, angle: -45)
            NSGraphicsContext.restoreGraphicsState()
        }
        drawText("点封面切词", in: NSRect(x: coverRect.minX + 4, y: coverRect.minY + 6, width: coverRect.width - 8, height: 14),
                 size: 9, weight: .semibold, color: .white, align: .center)

        let tx = coverRect.maxX + 14
        let tw = card.maxX - tx - 16
        let lyricColor: NSColor = dark ? .white : .labelColor
        drawText("故事的小黄花", in: NSRect(x: tx, y: card.maxY - 30, width: tw, height: 16),
                 size: 10.5, weight: .regular, color: lyricColor.withAlphaComponent(0.45), align: .center)
        drawText("从出生那年就飘着", in: NSRect(x: tx, y: card.midY - 8, width: tw, height: 18),
                 size: 13, weight: .semibold, color: lyricColor.withAlphaComponent(0.98), align: .center)
        drawText("童年的荡秋千  随记忆一直晃到现在", in: NSRect(x: tx, y: card.minY + 20, width: tw, height: 16),
                 size: 10.5, weight: .regular, color: lyricColor.withAlphaComponent(0.45), align: .center)

        let lineRect = NSRect(x: tx + 16, y: card.minY + 10, width: tw - 32, height: 2.5)
        lyricColor.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: lineRect, xRadius: 1.25, yRadius: 1.25).fill()
        let prog = CGFloat((sin(phase * 0.9) + 1) * 0.35 + 0.25)
        NSColor.systemPink.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: lineRect.minX, y: lineRect.minY, width: lineRect.width * prog, height: 2.5),
                     xRadius: 1.25, yRadius: 1.25).fill()

        let compact = NSRect(x: bounds.midX - 96, y: 16, width: 192, height: 24)
        drawPillCard(compact, radius: 12, dark: dark)
        drawText("从出生那年就飘着", in: NSRect(x: compact.minX + 10, y: compact.minY + 4, width: compact.width - 20, height: 16),
                 size: 11, weight: .medium, color: dark ? NSColor.white.withAlphaComponent(0.96) : NSColor.labelColor.withAlphaComponent(0.92),
                 align: .center)
    }

    private func drawFileToolbox(dark: Bool) {
        let leftFiles = ["照片.png", "方案.pages", "汇报.pdf"]
        for (idx, name) in leftFiles.enumerated() {
            let y = 114 - CGFloat(idx) * 40
            let offset = sin(phase * 2.0 + CGFloat(idx) * 0.8) * 3
            let rect = NSRect(x: 24 + offset, y: y, width: 108, height: 28)
            drawPillCard(rect, radius: 10, dark: dark)
            drawText(name, in: NSRect(x: rect.minX + 10, y: rect.minY + 6, width: rect.width - 20, height: 15),
                     size: 11, weight: .medium, color: dark ? .white : .labelColor, align: .center)
        }

        let hub = NSRect(x: bounds.midX - 56, y: bounds.midY - 30, width: 112, height: 60)
        drawPillCard(hub, radius: 18, dark: dark, tint: .systemOrange)
        drawText("文件百宝箱", in: NSRect(x: hub.minX, y: hub.midY + 2, width: hub.width, height: 16),
                 size: 12, weight: .bold, color: dark ? .white : .labelColor, align: .center)
        drawText("原生离线直出", in: NSRect(x: hub.minX, y: hub.minY + 11, width: hub.width, height: 14),
                 size: 10, weight: .medium, color: .systemOrange, align: .center)

        let actions: [(String, NSColor)] = [
            ("智能抠图 PNG", .systemPurple),
            ("中英 OCR 提字", .systemBlue),
            ("静默转 PDF", .systemGreen),
            ("视频抽首尾帧", .systemPink)
        ]
        for (idx, item) in actions.enumerated() {
            let y = 126 - CGFloat(idx) * 33
            let rect = NSRect(x: bounds.maxX - 138, y: y, width: 114, height: 24)
            drawPillCard(rect, radius: 12, dark: dark, tint: item.1)
            drawText(item.0, in: NSRect(x: rect.minX + 6, y: rect.minY + 5, width: rect.width - 12, height: 14),
                     size: 10.5, weight: .semibold, color: dark ? .white : .labelColor, align: .center)
        }
    }

    private func drawLocalAI(dark: Bool) {
        let leftCard = NSRect(x: 18, y: 16, width: 214, height: bounds.height - 32)
        drawPillCard(leftCard, radius: 16, dark: dark, tint: .systemTeal)

        let pulse = 0.5 + 0.5 * sin(phase * 2.4)
        let dot = NSRect(x: leftCard.minX + 14, y: leftCard.maxY - 25, width: 8, height: 8)
        NSColor.systemGreen.withAlphaComponent(0.65 + 0.35 * pulse).setFill()
        NSBezierPath(ovalIn: dot).fill()
        drawText("本机 Ollama · 可选扩展", in: NSRect(x: leftCard.minX + 28, y: leftCard.maxY - 29, width: leftCard.width - 40, height: 16),
                 size: 11.5, weight: .bold, color: dark ? .white : .labelColor)

        let stats: [(String, String, NSColor)] = [
            ("硬盘占用", "约 2.1 GB（3B 模型）", .systemBlue),
            ("推理运存", "临时 ~2 GB（GPU）", .systemPurple),
            ("闲置占用", "2 分钟后自动回 0 GB", .systemGreen),
            ("隐私边界", "100% 离线不出本机", .systemTeal)
        ]
        for (idx, item) in stats.enumerated() {
            let y = leftCard.maxY - 56 - CGFloat(idx) * 24
            drawText(item.0, in: NSRect(x: leftCard.minX + 14, y: y, width: 54, height: 15),
                     size: 10, weight: .medium, color: .secondaryLabelColor)
            drawText(item.1, in: NSRect(x: leftCard.minX + 68, y: y, width: leftCard.width - 80, height: 15),
                     size: 10.5, weight: .semibold, color: item.2)
        }

        let rightX = leftCard.maxX + 12
        let rightW = bounds.maxX - rightX - 18
        let cards: [(String, String, NSColor)] = [
            ("文档离线总结 & 问文件", "PDF / Word / 截图 OCR 直接提炼", .systemBlue),
            ("剪贴板 0.5 秒轻助手", "解释报错 · 中英互译 · 润色提待办", .systemOrange),
            ("审批白话 & 智能改名", "标出删除/联网风险 · 副本预览重命名", .systemPurple),
            ("短评、记忆与离线闲聊", "完工/听歌短评 + 透明可控记忆本", .systemPink)
        ]
        let rowH: CGFloat = 31
        let gap: CGFloat = 6
        for (idx, item) in cards.enumerated() {
            let y = bounds.height - 16 - CGFloat(idx + 1) * rowH - CGFloat(idx) * gap
            let rect = NSRect(x: rightX, y: y, width: rightW, height: rowH)
            drawPillCard(rect, radius: 11, dark: dark, tint: item.2)
            let bar = NSRect(x: rect.minX + 7, y: rect.minY + 7, width: 2.5, height: rect.height - 14)
            item.2.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
            drawText(item.0, in: NSRect(x: rect.minX + 15, y: rect.maxY - 16, width: rect.width - 22, height: 13),
                     size: 10.5, weight: .semibold, color: dark ? .white : .labelColor)
            drawText(item.1, in: NSRect(x: rect.minX + 15, y: rect.minY + 3, width: rect.width - 22, height: 12),
                     size: 9.2, weight: .regular, color: .secondaryLabelColor)
        }
    }

    private func drawTipsGrid(dark: Bool) {
        let tiles: [(String, String, NSColor)] = [
            ("右键桌宠", "设置 · 切换角色", .systemBlue),
            ("单击封面", "切换三行滚动歌词", .systemPink),
            ("中转站 ✨", "剪贴板 / 文件本地 AI", .systemTeal),
            ("底栏气泡", "纯闲聊 · 查看历史", .systemPurple),
            ("Shift + 拖入", "直达原生百宝箱", .systemOrange),
            ("Option + 右键", "隐藏演示拍片模式", .systemGreen)
        ]
        let cols = 3, rows = 2
        let padX: CGFloat = 18, padY: CGFloat = 16, gapX: CGFloat = 10, gapY: CGFloat = 10
        let tileW = (bounds.width - padX * 2 - gapX * CGFloat(cols - 1)) / CGFloat(cols)
        let tileH = (bounds.height - padY * 2 - gapY * CGFloat(rows - 1)) / CGFloat(rows)
        for (idx, tile) in tiles.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let x = padX + CGFloat(col) * (tileW + gapX)
            let y = bounds.height - padY - CGFloat(row + 1) * tileH - CGFloat(row) * gapY
            let rect = NSRect(x: x, y: y, width: tileW, height: tileH)
            drawPillCard(rect, radius: 13, dark: dark, tint: tile.2)
            drawText(tile.0, in: NSRect(x: rect.minX + 10, y: rect.midY + 2, width: rect.width - 20, height: 16),
                     size: 11.5, weight: .bold, color: dark ? .white : .labelColor, align: .center)
            drawText(tile.1, in: NSRect(x: rect.minX + 6, y: rect.minY + 11, width: rect.width - 12, height: 14),
                     size: 10, weight: .regular, color: .secondaryLabelColor, align: .center)
        }
    }
}
