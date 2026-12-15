import AppKit

// Hidden Developer / Video Recording Demo Mode panel.
// Summoned by holding Option while right-clicking the pet -> "演示模式（拍片专用）…".
// Drives Perch's real UI components smoothly on demand or along a cohesive ~60s showcase choreography.
struct DemoModeActions {
    var triggerEntranceAndGreeting: () -> Void
    var triggerClickInteraction: () -> Void
    var toggleCharacterAndEnter: () -> Void
    var triggerCodexWorking: () -> Void
    var triggerTaskProgressCard: () -> Void
    var advanceDemoProgressCard: () -> Void
    var showDemoProgressTools: () -> Void
    var closeDemoProgressCard: () -> Void
    var triggerCodexOptionChoice: () -> Void
    var highlightAndSubmitDemoOption: () -> Void
    var triggerCodexApproval: () -> Void
    var approveDemoReview: () -> Void
    var triggerCodexCompletion: () -> Void
    var triggerWorking: () -> Void
    var triggerCompletionWithFiles: () -> Void
    var triggerQuotaNotice: (_ provider: String) -> Void
    var startDemoMusicCompactLyrics: () -> Void
    var expandDemoMusicWave: () -> Void
    var switchDemoMusicExpandedLyrics: () -> Void
    var stopDemoMusicSmoothly: () -> Void
    var triggerStreamingChat: () -> Void
    var openWelcomeTour: () -> Void
    var setPanelHiddenForRecording: (Bool) -> Void
    var resetAll: () -> Void
}

final class DemoModePanelView: NSView {
    static let preferredSize = NSSize(width: 288, height: 550)

    var onClose: (() -> Void)?
    private let actions: DemoModeActions
    private let titleLabel = NSTextField(labelWithString: "演示模式 · 实机拍片")
    private let statusLabel = NSTextField(labelWithString: "调用真实 UI 渲染，不会改动实际任务")
    private let closeButton = NSButton()
    private let timelineButton = NSButton()
    private let hideCheck = NSButton(checkboxWithTitle: "自动连播时隐身控制板（防拍片穿帮）", target: nil, action: nil)
    private var actionButtons: [GlassCommandButton] = []
    private var storedHandlers: [() -> Void] = []
    private var timelineTimer: Timer?
    private var timelineStep = 0
    private var runningTimeline = false

    init(frame: NSRect, actions: DemoModeActions) {
        self.actions = actions
        super.init(frame: frame)
        wantsLayer = true
        buildUI()
    }

    required init?(coder: NSCoder) { nil }
    deinit { timelineTimer?.invalidate() }

    func stopTimeline() {
        timelineTimer?.invalidate()
        timelineTimer = nil
        let wasRunning = runningTimeline
        runningTimeline = false
        updateTimelineButton()
        if wasRunning { actions.setPanelHiddenForRecording(false) }
    }

    private func buildUI() {
        titleLabel.font = GlassMetrics.heading
        titleLabel.textColor = .labelColor
        addSubview(titleLabel)

        statusLabel.font = .systemFont(ofSize: 10.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        addSubview(statusLabel)

        closeButton.isBordered = false
        closeButton.title = ""
        closeButton.image = GlassMetrics.symbol("xmark", label: "关闭演示模式", size: 11)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        addSubview(closeButton)

        timelineButton.isBordered = false
        timelineButton.wantsLayer = true
        timelineButton.layer?.cornerRadius = 11
        timelineButton.layer?.cornerCurve = .continuous
        timelineButton.target = self
        timelineButton.action = #selector(toggleTimeline)
        addSubview(timelineButton)

        hideCheck.state = .on
        hideCheck.font = .systemFont(ofSize: 11)
        addSubview(hideCheck)
        updateTimelineButton()

        let entries: [(String, String, () -> Void)] = [
            ("入场登场 + 温馨问候", "sparkles", { [weak self] in self?.runStep("播放蓝焰现身 / 接星星与问候"); self?.actions.triggerEntranceAndGreeting() }),
            ("切换角色 + 专属入场", "person.2", { [weak self] in self?.runStep("切换角色并播放专属入场"); self?.actions.toggleCharacterAndEnter() }),
            ("模拟 Codex 正在工作", "terminal", { [weak self] in self?.runStep("模拟 Codex 执行任务与状态胶囊"); self?.actions.triggerCodexWorking() }),
            ("演示任务进度详情浮窗", "chart.bar.doc.horizontal", { [weak self] in self?.runStep("展开 3D 粒子球、步骤清单与工具历史"); self?.actions.triggerTaskProgressCard() }),
            ("模拟审批多选项卡片", "list.bullet.circle", { [weak self] in self?.runStep("弹出多选审批卡（点击任意项生效）"); self?.actions.triggerCodexOptionChoice() }),
            ("模拟 Codex 命令审批卡", "checkmark.shield", { [weak self] in self?.runStep("弹出 Codex 命令审批（允许/拒绝/更多）"); self?.actions.triggerCodexApproval() }),
            ("模拟 Codex 完成 + 额度与文件", "folder.badge.plus", { [weak self] in self?.runStep("展示 Codex 完工、额度消耗与交付文件"); self?.actions.triggerCodexCompletion() }),
            ("模拟 Antigravity 完成 + 文件", "sparkles.rectangle.stack", { [weak self] in self?.runStep("展示 Antigravity 完成与交付文件"); self?.actions.triggerCompletionWithFiles() }),
            ("模拟 Codex 额度重置", "arrow.triangle.2.circlepath", { [weak self] in self?.runStep("播放 Codex 5 小时额度重置动画"); self?.actions.triggerQuotaNotice("Codex") }),
            ("模拟 Antigravity 额度重置", "arrow.triangle.2.circlepath", { [weak self] in self?.runStep("播放 Antigravity 额度重置动画"); self?.actions.triggerQuotaNotice("Antigravity") }),
            ("模拟 Gemini 额度重置", "arrow.triangle.2.circlepath", { [weak self] in self?.runStep("播放 Gemini 额度重置动画"); self?.actions.triggerQuotaNotice("Gemini") }),
            ("演示听歌 + 三行歌词", "music.note.list", { [weak self] in self?.runStep("展示听歌、波形与滚动歌词"); self?.actions.switchDemoMusicExpandedLyrics() }),
            ("模拟流式闲聊回复", "bubble.left.and.text.bubble.right", { [weak self] in self?.runStep("展示 0ms 呼吸三点流式回复"); self?.actions.triggerStreamingChat() }),
            ("打开首次见面引导卡", "rectangle.stack", { [weak self] in self?.runStep("打开 6 页居中引导卡片"); self?.actions.openWelcomeTour() }),
            ("重置全部演示状态", "arrow.counterclockwise", { [weak self] in self?.stopTimeline(); self?.statusLabel.stringValue = "已恢复正常待机状态"; self?.actions.resetAll() })
        ]

        for (index, item) in entries.enumerated() {
            let btn = GlassCommandButton(label: item.0, image: GlassMetrics.symbol(item.1, size: 12.5))
            btn.tag = index
            btn.target = self
            btn.action = #selector(buttonClicked(_:))
            actionButtons.append(btn)
            addSubview(btn)
        }
        storedHandlers = entries.map(\.2)
    }

    private func runStep(_ note: String) { statusLabel.stringValue = note }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTimelineButton()
    }

    private func updateTimelineButton() {
        let color: NSColor = runningTimeline ? .systemRed : .systemBlue
        let label = runningTimeline ? "停止自动连播演示" : "▶ 一键完整连播（约 85s 拍片）"
        effectiveAppearance.performAsCurrentDrawingAppearance {
            timelineButton.layer?.backgroundColor = color.withAlphaComponent(0.92).cgColor
            timelineButton.attributedTitle = NSAttributedString(
                string: label,
                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
            )
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        titleLabel.frame = NSRect(x: 14, y: h - 28, width: w - 48, height: 18)
        closeButton.frame = NSRect(x: w - 32, y: h - 30, width: 22, height: 22)
        statusLabel.frame = NSRect(x: 14, y: h - 46, width: w - 28, height: 14)
        timelineButton.frame = NSRect(x: 12, y: h - 82, width: w - 24, height: 28)
        hideCheck.frame = NSRect(x: 14, y: h - 104, width: w - 28, height: 18)

        let rowH: CGFloat = 28.5
        let topY = h - 112
        for (i, btn) in actionButtons.enumerated() {
            btn.frame = NSRect(x: 8, y: topY - CGFloat(i + 1) * rowH, width: w - 16, height: rowH)
        }
    }

    @objc private func closeTapped() {
        stopTimeline()
        actions.resetAll()
        onClose?()
    }

    @objc private func buttonClicked(_ sender: NSButton) {
        guard storedHandlers.indices.contains(sender.tag) else { return }
        storedHandlers[sender.tag]()
    }

    @objc private func toggleTimeline() {
        if runningTimeline {
            stopTimeline()
            statusLabel.stringValue = "已停止连播"
            return
        }
        runningTimeline = true
        timelineStep = 0
        updateTimelineButton()
        actions.resetAll()
        if hideCheck.state == .on {
            actions.setPanelHiddenForRecording(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            self?.advanceTimeline()
        }
    }

    private func advanceTimeline() {
        guard runningTimeline else { return }
        // Cohesive 15-beat choreography (~85s): full Codex + Progress Card + Antigravity + Gemini + Music + Chat showcase.
        let schedule: [(TimeInterval, String, () -> Void)] = [
            (5.4, "1/15 · 角色入场与温馨问候", { [weak self] in self?.actions.triggerEntranceAndGreeting() }),
            (3.8, "2/15 · 软弹点击交互", { [weak self] in self?.actions.triggerClickInteraction() }),
            (5.4, "3/15 · 切换另一位角色登场", { [weak self] in self?.actions.toggleCharacterAndEnter() }),
            (3.4, "4/15 · Codex 开始执行任务", { [weak self] in self?.actions.triggerCodexWorking() }),
            (3.4, "5/15 · 展开任务进度详情浮窗（3/5 · 60%）", { [weak self] in self?.actions.triggerTaskProgressCard() }),
            (2.6, "5/15 · 实时推进任务进度（4/5 · 80%）", { [weak self] in self?.actions.advanceDemoProgressCard() }),
            (3.2, "5/15 · 切换查看工具调用历史", { [weak self] in self?.actions.showDemoProgressTools() }),
            (0.6, "5/15 · 收起任务进度详情浮窗", { [weak self] in self?.actions.closeDemoProgressCard() }),
            (3.0, "6/15 · Codex 弹出审批多选项卡片", { [weak self] in self?.actions.triggerCodexOptionChoice() }),
            (2.4, "7/15 · 自动勾选推荐选项并提交", { [weak self] in self?.actions.highlightAndSubmitDemoOption() }),
            (3.6, "8/15 · Codex 弹出命令审批卡", { [weak self] in self?.actions.triggerCodexApproval() }),
            (1.6, "9/15 · 桌面一键批准运行", { [weak self] in self?.actions.approveDemoReview() }),
            (5.2, "10/15 · Codex 完工 + 额度统计与交付文件", { [weak self] in self?.actions.triggerCodexCompletion() }),
            (4.6, "11/15 · Antigravity 任务完成与交付文件", { [weak self] in self?.actions.triggerCompletionWithFiles() }),
            (4.8, "12/15 · Codex 5 小时额度重置动画", { [weak self] in self?.actions.triggerQuotaNotice("Codex") }),
            (4.8, "13/15 · Antigravity 额度重置动画", { [weak self] in self?.actions.triggerQuotaNotice("Antigravity") }),
            (4.8, "13/15 · Gemini 额度重置动画", { [weak self] in self?.actions.triggerQuotaNotice("Gemini") }),
            (3.6, "14/15 · 听歌 · 收起态单行歌词", { [weak self] in self?.actions.startDemoMusicCompactLyrics() }),
            (3.6, "14/15 · 听歌 · 展开专辑波形", { [weak self] in self?.actions.expandDemoMusicWave() }),
            (5.4, "14/15 · 听歌 · 三行实时滚动歌词", { [weak self] in self?.actions.switchDemoMusicExpandedLyrics() }),
            (1.5, "14/15 · 停歌缓半拍回待机", { [weak self] in self?.actions.stopDemoMusicSmoothly() }),
            (5.8, "15/15 · 极速流式闲聊收尾", { [weak self] in self?.actions.triggerStreamingChat() }),
            (0.0, "连播完成，已恢复正常待机", { [weak self] in
                self?.actions.resetAll()
                self?.stopTimeline()
            })
        ]
        guard schedule.indices.contains(timelineStep) else { stopTimeline(); return }
        let step = schedule[timelineStep]
        statusLabel.stringValue = step.1
        step.2()
        timelineStep += 1
        guard step.0 > 0, runningTimeline else { return }
        let timer = Timer(timeInterval: step.0, repeats: false) { [weak self] _ in
            self?.advanceTimeline()
        }
        timelineTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
