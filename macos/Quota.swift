import AppKit
import CoreFoundation

struct QuotaWindow: Codable {
    let remaining: Int
    let minutes: Int
    let reset: Date?
    let unlimited: Bool?

    init?(_ object: Any?) {
        guard let data = object as? [String: Any],
              let minutes = (data["windowDurationMins"] ?? data["window_minutes"]) as? Int, minutes > 0 else { return nil }
        self.minutes = minutes
        if let flag = (data["unlimited"] ?? data["isUnlimited"] ?? data["is_unlimited"]) as? NSNumber,
           CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue {
            unlimited = true
            remaining = 100
            reset = nil
            return
        }
        guard let number = (data["usedPercent"] ?? data["used_percent"]) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        unlimited = nil
        remaining = Int((100 - min(100, max(0, number.doubleValue))).rounded())
        if let epoch = (data["resetsAt"] ?? data["resets_at"]) as? NSNumber,
           CFGetTypeID(epoch) != CFBooleanGetTypeID(), epoch.doubleValue.isFinite, epoch.doubleValue > 0 {
            reset = Date(timeIntervalSince1970: epoch.doubleValue)
        } else { reset = nil }
    }

    var label: String {
        if minutes == 300 { return "5 小时" }
        if minutes == 10080 { return "每周" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) 天" }
        if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
        return "\(minutes) 分钟"
    }

    func resetCountdown(at now: Date) -> String? {
        guard let seconds = reset?.timeIntervalSince(now), seconds > 0,
              let minutes = Int(exactly: (seconds / 60).rounded(.down)) else { return nil }
        if minutes == 0 { return "不到 1 分钟后重置" }
        let days = minutes / 1_440
        let hours = minutes / 60 % 24
        let remainder = minutes % 60
        if days > 0 {
            return hours > 0 ? "\(days) 天 \(hours) 小时后重置" : "\(days) 天后重置"
        }
        if hours > 0 {
            return remainder > 0 ? "\(hours) 小时 \(remainder) 分后重置" : "\(hours) 小时后重置"
        }
        return "\(minutes) 分钟后重置"
    }

    func awaitsResetReading(at now: Date) -> Bool {
        unlimited != true && (reset.map { $0 <= now } ?? false)
    }
}

struct QuotaSnapshot: Codable {
    let windows: [QuotaWindow]
    let observedAt: Date

    var preferred: QuotaWindow? {
        windows.first { $0.minutes == 300 && $0.unlimited != true } ?? windows.first { $0.unlimited != true }
    }

    func estimatedConsumption(since earlier: QuotaSnapshot) -> QuotaConsumption? {
        guard earlier.observedAt < observedAt else { return nil }
        let ordered = windows.sorted { ($0.minutes != 300 ? 1 : 0, $0.minutes) < ($1.minutes != 300 ? 1 : 0, $1.minutes) }
        for window in ordered where window.unlimited != true {
            guard let before = earlier.windows.first(where: { $0.minutes == window.minutes }),
                  before.unlimited != true, let reset = window.reset, before.reset == reset, reset > observedAt,
                  before.remaining >= window.remaining else { continue }
            return QuotaConsumption(window: window, percent: before.remaining - window.remaining)
        }
        return nil
    }
}

struct QuotaConsumption {
    let window: QuotaWindow
    let percent: Int
}

struct TurnQuotaReadings {
    var before: QuotaSnapshot?
    var first: QuotaSnapshot?
    var latest: QuotaSnapshot?

    private static let startMarker = Data("\"task_started\"".utf8)
    private static let quotaMarker = Data("\"token_count\"".utf8)

    static func read(at url: URL, turn: Turn) -> Self {
        guard let file = try? FileHandle(forReadingFrom: url) else { return Self() }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd(), end > 0 else { return Self() }
        let limit: UInt64 = turn.status == .inProgress ? 512 * 1024 : 2 * 1024 * 1024
        let count = min(end, limit)
        guard (try? file.seek(toOffset: end - count)) != nil,
              let data = try? file.read(upToCount: Int(count)), let newline = data.lastIndex(of: 10) else { return Self() }
        let start = Date(timeIntervalSince1970: Double(turn.started))
        let finish = turn.ended > 0 ? Date(timeIntervalSince1970: Double(turn.ended) + 1) : .distantFuture
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var readings = Self()
        var activeID: String?
        for line in data[...newline].split(separator: 10).dropFirst(count < end ? 1 : 0) {
            guard line.count <= 65_536,
                  line.range(of: startMarker) != nil || line.range(of: quotaMarker) != nil,
                  let event = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  event["type"] as? String == "event_msg", let payload = event["payload"] as? [String: Any] else { continue }
            if payload["type"] as? String == "task_started" {
                activeID = payload["turn_id"] as? String
                if activeID == turn.id { readings.first = nil; readings.latest = nil }
                continue
            }
            guard payload["type"] as? String == "token_count", let limits = payload["rate_limits"] as? [String: Any],
                  limits["limit_id"] == nil || limits["limit_id"] as? String == "codex",
                  let stamp = event["timestamp"] as? String, let observedAt = formatter.date(from: stamp),
                  observedAt < finish else { continue }
            let windows = [QuotaWindow(limits["primary"]), QuotaWindow(limits["secondary"])].compactMap { $0 }
            guard !windows.isEmpty else { continue }
            let value = QuotaSnapshot(windows: windows, observedAt: observedAt)
            if activeID == turn.id || (activeID == nil && observedAt >= start) {
                if readings.first == nil { readings.first = value }
                readings.latest = value
            } else if observedAt < start && start.timeIntervalSince(observedAt) <= 300 {
                readings.before = value
            }
        }
        return readings
    }
}

final class QuotaReader {
    private let executable: URL
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var requestSent = false
    private var token = UUID()
    var completion: ((Result<[QuotaWindow], Error>) -> Void)?

    init(executable: URL = URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")) {
        self.executable = executable
    }

    private enum Failure: Error { case unavailable }

    func start() {
        stop()
        let id = UUID()
        token = id
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            completion?(.failure(Failure.unavailable))
            return
        }
        let child = Process()
        let toChild = Pipe()
        let fromChild = Pipe()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gptdragon-quota-" + id.uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { completion?(.failure(error)); return }
        child.executableURL = executable
        child.arguments = ["app-server"]
        var environment = ProcessInfo.processInfo.environment
        environment["CODEX_SQLITE_HOME"] = directory.path
        child.environment = environment
        child.standardInput = toChild
        child.standardOutput = fromChild
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { [weak self] _ in
            try? FileManager.default.removeItem(at: directory)
            DispatchQueue.main.async { [weak self] in self?.failIfCurrent(id) }
        }
        do { try child.run() } catch {
            try? FileManager.default.removeItem(at: directory)
            completion?(.failure(error))
            return
        }
        process = child
        input = toChild.fileHandleForWriting
        output = fromChild.fileHandleForReading
        output?.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in self?.receive(data, token: id) }
        }
        send(["id": 1, "method": "initialize",
              "params": ["clientInfo": ["name": "gptdragon", "version": "0.7.6"]]])
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.failIfCurrent(id) }
    }

    private func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let input else { return }
        do { try input.write(contentsOf: data + Data([10])) } catch { failIfCurrent(token) }
    }

    private func receive(_ data: Data, token id: UUID) {
        guard token == id else { return }
        buffer.append(data)
        guard buffer.count < 1_048_576 else { failIfCurrent(id); return }
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let messageID = message["id"] as? Int else { continue }
            if messageID == 1 && !requestSent {
                guard message["result"] != nil else { failIfCurrent(id); return }
                requestSent = true
                send(["method": "initialized", "params": [:]])
                send(["id": 2, "method": "account/rateLimits/read", "params": [:]])
            } else if messageID == 2 {
                guard let response = message["result"] as? [String: Any] else { failIfCurrent(id); return }
                let byID = response["rateLimitsByLimitId"] as? [String: Any]
                let legacy = response["rateLimits"] as? [String: Any]
                let legacyID = legacy?["limitId"] as? String
                let snapshot = (byID?["codex"] as? [String: Any])
                    ?? ((legacyID == nil || legacyID == "codex") ? legacy : nil)
                let windows = [QuotaWindow(snapshot?["primary"]), QuotaWindow(snapshot?["secondary"])].compactMap { $0 }
                guard !windows.isEmpty else { failIfCurrent(id); return }
                let callback = completion
                stop()
                callback?(.success(windows))
                return
            }
        }
    }

    private func failIfCurrent(_ id: UUID) {
        guard token == id, process != nil else { return }
        let callback = completion
        stop()
        callback?(.failure(Failure.unavailable))
    }

    func stop() {
        token = UUID()
        output?.readabilityHandler = nil
        if let child = process, child.isRunning { child.terminate() }
        try? input?.close()
        try? output?.close()
        process = nil
        input = nil
        output = nil
        buffer.removeAll()
        requestSent = false
    }
}

final class QuotaStore {
    private let reader: QuotaReader
    private let defaults: UserDefaults?
    private let cacheKey = "lastQuotaSnapshotV1"
    private(set) var snapshot: QuotaSnapshot?
    private(set) var isRestoredSnapshot = false
    private(set) var isRefreshing = false
    private(set) var failed = false
    private var lastRefreshStarted: Date?
    private var callbacks: [(QuotaSnapshot?) -> Void] = []
    private var nextCallbacks: [(QuotaSnapshot?) -> Void] = []
    var didChange: (() -> Void)?

    init(reader: QuotaReader = QuotaReader(), defaults: UserDefaults? = .standard) {
        self.reader = reader
        self.defaults = defaults
        if let data = defaults?.data(forKey: cacheKey),
           let saved = try? JSONDecoder().decode(QuotaSnapshot.self, from: data),
           !saved.windows.isEmpty, saved.windows.count <= 2,
           saved.windows.allSatisfy({ (0...100).contains($0.remaining) && $0.minutes > 0 }),
           saved.observedAt <= Date() {
            snapshot = saved
            isRestoredSnapshot = true
        }
        reader.completion = { [weak self] result in self?.received(result) }
    }

    func refresh(afterCurrent: Bool = false, completion: ((QuotaSnapshot?) -> Void)? = nil) {
        if isRefreshing {
            if afterCurrent, let completion { nextCallbacks.append(completion) }
            else if let completion { callbacks.append(completion) }
            return
        }
        if let completion { callbacks.append(completion) }
        lastRefreshStarted = Date()
        isRefreshing = true
        failed = false
        didChange?()
        reader.start()
    }

    func refreshIfStale(age: TimeInterval = 30) {
        let now = Date()
        guard [snapshot?.observedAt, lastRefreshStarted].compactMap({ $0 })
            .allSatisfy({ now.timeIntervalSince($0) >= age }) else { return }
        refresh()
    }

    func useRecorded(_ value: QuotaSnapshot) {
        guard snapshot.map({ $0.observedAt < value.observedAt }) ?? true else { return }
        store(value)
        didChange?()
    }

    private func store(_ value: QuotaSnapshot) {
        // A late cached reply can still carry the already expired window.
        // Preserve a newer verified period when the other source lags behind.
        let windows = value.windows.map { window in
            if window.awaitsResetReading(at: value.observedAt), let oldReset = window.reset,
               let confirmed = snapshot?.windows.first(where: { $0.minutes == window.minutes }),
               let next = confirmed.reset, next > oldReset, next > value.observedAt { return confirmed }
            return window
        }
        let merged = QuotaSnapshot(windows: windows, observedAt: value.observedAt)
        snapshot = merged
        isRestoredSnapshot = false
        failed = false
        if let data = try? JSONEncoder().encode(merged) { defaults?.set(data, forKey: cacheKey) }
    }

    private func received(_ result: Result<[QuotaWindow], Error>) {
        let latest: QuotaSnapshot?
        switch result {
        case .success(let windows):
            let value = QuotaSnapshot(windows: windows, observedAt: Date())
            store(value)
            latest = snapshot
        case .failure:
            failed = true
            latest = nil
        }
        isRefreshing = false
        let finished = callbacks
        callbacks.removeAll()
        didChange?()
        for callback in finished { callback(latest) }
        if !nextCallbacks.isEmpty {
            callbacks = nextCallbacks
            nextCallbacks.removeAll()
            refresh()
        }
    }
}



final class QuotaButton: NSButton {
    struct Indicator: Equatable {
        struct Period: Equatable {
            let label: String
            let remaining: Int?
            let reset: String?
            var pendingReset = false

            var valueLabel: String { pendingReset ? "待刷新" : (remaining.map { "\($0)%" } ?? "不限") }
        }

        struct Section: Equatable {
            let title: String?
            let periods: [Period]
        }

        let provider: QuotaProvider
        let periods: [Period]
        let note: String?
        var sections: [Section] = []

        var remaining: Int? { periods.compactMap(\.remaining).first }
        var color: NSColor {
            switch provider {
            case .codex: return .systemBlue
            case .antigravity: return .systemPurple
            case .gemini: return .systemTeal
            case .deepseek: return .systemIndigo
            }
        }
        var icon: NSImage? {
            switch provider {
            case .codex: return ProviderIcon.codex
            case .antigravity: return CompanionAgent.antigravity.icon
            case .gemini: return CompanionAgent.gemini.icon
            case .deepseek: return GlassMetrics.symbol("waveform", label: provider.shortTitle)
            }
        }
    }

    private var indicators: [Indicator] = []
    private var tracking: NSTrackingArea?
    private var primary: Int?
    private var secondary: Int?
    private var deepSeekMode = false
    private var balanceGlyph = "DS"
    private var balanceWarning = false
    private var hoverDelay: Timer?
    private var hoverHint: FloatingGlassPanel?
    private var hoverBody: NSView?
    private var hoverFills: [(layer: CALayer, width: CGFloat)] = []
    private var hoverMotion: Timer?
    private var hoverOpen = false
    private var hoverProgress: CGFloat = 0
    private var hoverFrame = NSRect.zero
    private var hoverHostOrigin = NSPoint.zero
    private var hoverTravel: CGFloat = 0
    private weak var comparisonAnchor: NSView?
    private var codexHover: (five: QuotaWindow?, week: QuotaWindow?, note: String?)?
    private var assistantHover: (quota: AssistantQuota, note: String?)?
    private var assistantProvider: QuotaProvider?
    private var emptyQuotaNote: String?
    private var balanceHover: (snapshot: DeepSeekBalance?, note: String) = (nil, "")
    private(set) var hoverText = "额度暂不可用，点击重试"
    var clearPanel = true {
        didSet {
            if let view = hoverHint?.contentView { setGlassStyle(view, clear: clearPanel) }
        }
    }
    var hoverGlassSurface: NSView? { hoverHint?.contentView }
    var noticeAccent: (period: String, color: NSColor)? {
        didSet { needsDisplay = true }
    }
    var onHover: (() -> Void)?
    var hoverEnabled = false {
        didSet { if !hoverEnabled && comparisonAnchor == nil { dismissHoverHint() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        title = ""
        wantsLayer = true
        setAccessibilityLabel("Codex 剩余额度")
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        guard hoverEnabled, comparisonAnchor == nil, hoverDelay == nil, !hoverOpen else { return }
        onHover?()
        if hoverHint != nil {
            showHoverHint()
            return
        }
        let delay = Timer(timeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.hoverDelay = nil
            self.showHoverHint()
        }
        hoverDelay = delay
        RunLoop.main.add(delay, forMode: .common)
    }

    override func mouseExited(with event: NSEvent) {
        if comparisonAnchor == nil { dismissHoverHint() }
    }

    func showComparison(anchoredTo anchor: NSView) {
        hoverDelay?.invalidate()
        hoverDelay = nil
        comparisonAnchor = anchor
        showHoverHint()
    }

    func dismissComparison() {
        comparisonAnchor = nil
        dismissHoverHint()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window && comparisonAnchor == nil { dismissHoverHint(animated: false) }
        super.viewWillMove(toWindow: newWindow)
    }

    private func showHoverHint() {
        let anchorView = comparisonAnchor ?? self
        guard comparisonAnchor != nil || hoverEnabled,
              let host = anchorView.window, host.isVisible,
              !anchorView.isHiddenOrHasHiddenAncestor, let screen = host.screen else { return }
        let visible = screen.visibleFrame
        let maxWidth = visible.width - 26
        hoverFills.removeAll(keepingCapacity: true)
        let content = deepSeekMode ? balanceHint(maxWidth: maxWidth) : quotaHint(hoverIndicators(at: Date()), maxWidth: maxWidth)
        let size = NSSize(width: ceil(content.frame.width) + 18, height: ceil(content.frame.height) + 12)
        content.frame.origin = NSPoint(x: 9, y: 6)

        let anchor = host.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
        let gap: CGFloat = 6
        let above = anchor.maxY + gap
        let opensAbove = above + size.height <= visible.maxY
        let y = opensAbove ? above : anchor.minY - gap - size.height
        hoverFrame = NSRect(x: min(max(anchor.midX - size.width / 2, visible.minX), visible.maxX - size.width),
                             y: max(visible.minY, y), width: size.width, height: size.height)
        hoverHostOrigin = host.frame.origin
        hoverTravel = opensAbove ? -14 : 14
        if hoverHint == nil {
            let hint = FloatingGlassPanel(contentRect: hoverFrame, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: false)
            hint.keyAllowed = false
            hint.isReleasedWhenClosed = false
            hint.hidesOnDeactivate = false
            hint.ignoresMouseEvents = true
            hint.isOpaque = false
            hint.backgroundColor = .clear
            hint.hasShadow = true
            hint.level = host.level
            hint.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            let body = NSView(frame: NSRect(origin: .zero, size: size))
            hint.contentView = makeGlass(content: body, radius: 12, clear: clearPanel, textSurface: true,
                                         tintStrength: 0, interactiveEffect: false, contrastFloor: 0.07)
            hint.alphaValue = 0
            hoverHint = hint
            hoverBody = body
            host.addChildWindow(hint, ordered: .above)
            hint.orderFrontRegardless()
        }
        hoverBody?.subviews.forEach { $0.removeFromSuperview() }
        hoverBody?.addSubview(content)
        if hoverOpen {
            renderHoverHint(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        } else {
            animateHoverHint(open: true)
        }
    }

    private func animateHoverHint(open: Bool) {
        hoverMotion?.invalidate()
        hoverMotion = nil
        hoverOpen = open
        let from = hoverProgress
        let to: CGFloat = open ? 1 : 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = max(0.07, (reduceMotion ? 0.1 : open ? 0.30 : 0.23) * abs(to - from))
        let start = ProcessInfo.processInfo.systemUptime
        renderHoverHint(reduceMotion: reduceMotion)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = GlassMotion.unit((ProcessInfo.processInfo.systemUptime - start) / duration)
            self.hoverProgress = GlassMotion.mix(from, to, t)
            self.renderHoverHint(reduceMotion: reduceMotion)
            if t == 1 {
                timer.invalidate()
                self.hoverMotion = nil
                if !open { self.removeHoverHint() }
            }
        }
        hoverMotion = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func renderHoverHint(reduceMotion: Bool) {
        guard let hint = hoverHint else { return }
        let shown = GlassMotion.ease(hoverProgress)
        let hostOrigin = hint.parent?.frame.origin ?? hoverHostOrigin
        let travel = reduceMotion ? 0 : hoverTravel * (1 - shown)
        var frame = hoverFrame.offsetBy(dx: hostOrigin.x - hoverHostOrigin.x,
                                        dy: hostOrigin.y - hoverHostOrigin.y + travel)
        if let visible = hint.parent?.screen?.visibleFrame {
            frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
            frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        }
        if hint.frame.size != frame.size {
            hint.setFrame(frame, display: true)
        } else if hint.frame.origin != frame.origin {
            hint.setFrameOrigin(frame.origin)
        }
        hint.alphaValue = shown
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for fill in hoverFills {
            fill.layer.frame.size.width = fill.width * (reduceMotion ? 1 : shown)
        }
        CATransaction.commit()
    }

    private func hoverIndicators(at now: Date) -> [Indicator] {
        if !indicators.isEmpty { return indicators }
        if let codexHover {
            let periods = [codexHover.five, codexHover.week].compactMap { $0 }.map { window in
                Self.codexPeriod(window, at: now)
            }
            return [.init(provider: .codex, periods: periods, note: codexHover.note)]
        }
        if let assistantHover, let assistantProvider {
            let windows = Array(assistantHover.quota.windows.prefix(8))
            let groups = windows.reduce(into: [String?]()) { keys, window in
                if !keys.contains(window.group) { keys.append(window.group) }
            }
            let sections = groups.map { group in
                let periods = windows.filter { $0.group == group }
                return Indicator.Section(title: group, periods: Self.assistantPeriodOrder(periods, for: assistantProvider).map { window in
                    Indicator.Period(label: window.title, remaining: window.unlimited ? nil : window.remaining,
                                     reset: Self.assistantReset(window, at: now))
                })
            }
            return [.init(provider: assistantProvider, periods: [], note: assistantHover.note, sections: sections)]
        }
        return [.init(provider: assistantProvider ?? .codex, periods: [], note: emptyQuotaNote ?? hoverText)]
    }

    private func quotaHint(_ items: [Indicator], maxWidth: CGFloat) -> NSView {
        let comparison = items.count > 1
        let gap: CGFloat = comparison ? 14 : 12
        let count = CGFloat(items.count)
        let columnWidth: CGFloat = items.count == 1 ? 124 : (comparison ? 118 : 115)
        let width = min(columnWidth, (maxWidth - gap * (count - 1)) / count)
        let headerHeight: CGFloat = comparison ? 28 : 24
        let rowHeight: CGFloat = comparison ? 33 : 31
        let trackHeight: CGFloat = 3
        let notes = items.map { Self.wrappedNote($0.note, width: width) }
        let heights = zip(items, notes).map { item, note in
            let rows = item.periods.count + item.sections.reduce(0) { $0 + $1.periods.count }
            let groups = item.sections.filter { $0.title?.isEmpty == false }.count
            return CGFloat(rows) * rowHeight + CGFloat(groups * 16) + (note.map { ceil($0.fittingSize.height) + 3 } ?? 0)
        }
        let height = headerHeight + (heights.max() ?? 0)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width * count + gap * (count - 1), height: height))

        for (index, indicator) in items.enumerated() {
            let x = CGFloat(index) * (width + gap)
            if comparison && index > 0 {
                let separator = NSBox(frame: NSRect(x: floor(x - gap / 2), y: 4, width: 1, height: height - 8))
                separator.boxType = .custom
                separator.borderWidth = 0
                separator.fillColor = .separatorColor.withAlphaComponent(0.32)
                content.addSubview(separator)
            }
            Self.addHintHeader(indicator.provider.shortTitle, icon: indicator.icon, color: indicator.color,
                               x: x, width: width, to: content)
            var y = height - headerHeight - 10
            func addPeriod(_ period: Indicator.Period) {
                let valueWidth: CGFloat = comparison || period.pendingReset ? 44 : 34
                Self.place(Self.hintLabel(period.label, secondary: comparison), x: x, y: y, width: width - valueWidth, in: content)
                let value = Self.hintLabel(period.valueLabel, secondary: period.pendingReset)
                if comparison { value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold) }
                Self.place(value, x: x + width - valueWidth, y: y, width: valueWidth, alignment: .right, in: content)
                if let remaining = period.remaining {
                    let track = NSView(frame: NSRect(x: x, y: y - 5, width: width, height: trackHeight))
                    track.wantsLayer = true
                    track.layer?.cornerRadius = trackHeight / 2
                    track.layer?.backgroundColor = (comparison ? NSColor.labelColor.withAlphaComponent(0.12)
                                                    : indicator.color.withAlphaComponent(0.22)).cgColor
                    if remaining > 0 {
                        let fill = CALayer()
                        fill.frame = CGRect(x: 0, y: 0, width: width * CGFloat(remaining) / 100, height: trackHeight)
                        fill.cornerRadius = trackHeight / 2
                        fill.backgroundColor = indicator.color.cgColor
                        track.layer?.addSublayer(fill)
                        hoverFills.append((fill, fill.frame.width))
                    }
                    content.addSubview(track)
                }
                if let countdown = period.reset {
                    let prefix = "重置时间："
                    let caption = comparison && countdown.hasPrefix(prefix)
                        ? String(countdown.dropFirst(prefix.count)) + " 重置" : countdown
                    let label = Self.hintLabel(caption, secondary: true)
                    label.font = .systemFont(ofSize: 9)
                    Self.place(label, x: x, y: y - 19, width: width, in: content)
                }
                y -= rowHeight
            }

            for period in indicator.periods { addPeriod(period) }
            for section in indicator.sections {
                if let title = section.title, !title.isEmpty {
                    Self.place(Self.hintLabel(title, secondary: true), x: x, y: y, width: width, in: content)
                    y -= 16
                }
                for period in section.periods { addPeriod(period) }
            }
            if let note = notes[index] {
                let noteHeight = ceil(note.fittingSize.height)
                note.frame = NSRect(x: x, y: y + 12 - noteHeight, width: width, height: noteHeight)
                content.addSubview(note)
            }
        }
        return content
    }

    private func balanceHint(maxWidth: CGFloat) -> NSView {
        let width = min(168, maxWidth)
        let amounts = balanceHover.snapshot?.amounts ?? []
        let note = Self.wrappedNote(balanceHover.note, width: width)
        let noteHeight = ceil(note?.fittingSize.height ?? 0)
        let height = 22 + CGFloat(amounts.count) * 34 + noteHeight + 4
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        Self.addHintHeader("DeepSeek API 余额", icon: GlassMetrics.symbol("creditcard", label: "余额"), color: .systemIndigo,
                           x: 0, width: width, to: content)
        for (index, item) in amounts.enumerated() {
            let y = height - 52 - CGFloat(index) * 34
            let prefix = item.currency == "CNY" ? "¥" : item.currency == "USD" ? "$" : ""
            let value = Self.hintLabel(prefix + item.total)
            let amountWidth = width - 45
            let font = NSFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
            let measured = (value.stringValue as NSString).size(withAttributes: [.font: font]).width
            let fontSize = measured > amountWidth ? max(9, 22 * amountWidth / measured) : 22
            value.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
            value.frame = NSRect(x: 1, y: y, width: amountWidth, height: 28)
            content.addSubview(value)
            let badge = NSView(frame: NSRect(x: width - 35, y: y + 7, width: 35, height: 15))
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 7.5
            badge.layer?.backgroundColor = NSColor.systemIndigo.withAlphaComponent(0.14).cgColor
            let currency = Self.hintLabel(item.currency, secondary: true)
            currency.font = .monospacedSystemFont(ofSize: 9, weight: .semibold)
            Self.place(currency, x: 0, y: 0, width: 35, alignment: .center, in: badge)
            content.addSubview(badge)
        }
        if let note {
            note.frame = NSRect(x: 0, y: 1, width: width, height: noteHeight)
            content.addSubview(note)
        }
        return content
    }

    private static func addHintHeader(_ name: String, icon: NSImage?, color: NSColor,
                                      x: CGFloat, width: CGFloat, to content: NSView) {
        let top = content.bounds.height
        if let icon {
            let view = NSImageView(frame: NSRect(x: x, y: top - 15, width: 13, height: 13))
            view.image = icon
            view.imageScaling = .scaleProportionallyUpOrDown
            view.contentTintColor = color
            content.addSubview(view)
        }
        let title = hintLabel(name)
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        place(title, x: x + 18, y: top - 16, width: width - 18, in: content)
    }

    private static func place(_ label: NSTextField, x: CGFloat, y: CGFloat, width: CGFloat,
                              alignment: NSTextAlignment = .left, in view: NSView) {
        label.frame = NSRect(x: x, y: y, width: width, height: 14)
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        view.addSubview(label)
    }

    private static func wrappedNote(_ text: String?, width: CGFloat) -> NSTextField? {
        guard let text, !text.isEmpty else { return nil }
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 2
        label.preferredMaxLayoutWidth = width
        return label
    }

    func updateMultiple(_ next: [Indicator]) {
        guard indicators != next else { return }
        if indicators.map(\.provider) != next.map(\.provider) { animateCombinedIcon() }
        indicators = next
        deepSeekMode = false
        hoverText = next.map { indicator in
            let values = indicator.periods.map { period in
                period.label + " " + period.valueLabel
                    + (period.reset.map { " · " + $0 } ?? "")
            }
            return ([indicator.provider.shortTitle] + values + [indicator.note].compactMap { $0 }).joined(separator: " · ")
        }.joined(separator: "\n")
        setAccessibilityLabel(hoverText)
        if hoverOpen { showHoverHint() }
        needsDisplay = true
    }

    private static func hintLabel(_ text: String, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        if secondary { label.textColor = .secondaryLabelColor }
        return label
    }

    private func dismissHoverHint(animated: Bool = true) {
        hoverDelay?.invalidate()
        hoverDelay = nil
        if !animated {
            removeHoverHint()
        } else if hoverOpen {
            animateHoverHint(open: false)
        }
    }

    private func removeHoverHint() {
        hoverMotion?.invalidate()
        hoverMotion = nil
        hoverProgress = 0
        hoverOpen = false
        guard let hint = hoverHint else { return }
        hint.parent?.removeChildWindow(hint)
        hint.orderOut(nil)
        hoverFills.removeAll(keepingCapacity: true)
        hoverBody = nil
        hoverHint = nil
    }

    static func codexPeriod(_ window: QuotaWindow, at now: Date) -> Indicator.Period {
        let pending = window.awaitsResetReading(at: now)
        return .init(label: window.label, remaining: pending || window.unlimited == true ? nil : window.remaining,
                     reset: window.resetCountdown(at: now), pendingReset: pending)
    }

    func update(snapshot: QuotaSnapshot?, refreshing: Bool, failed: Bool, restored: Bool) {
        if !indicators.isEmpty { animateCombinedIcon() }
        indicators = []
        assistantHover = nil
        assistantProvider = nil
        deepSeekMode = false
        let fiveHour = snapshot?.windows.first { $0.minutes == 300 }
        let weekly = snapshot?.windows.first { $0.minutes == 10080 }
        let now = Date()
        primary = fiveHour.flatMap { Self.codexPeriod($0, at: now).remaining }
        secondary = weekly.flatMap { Self.codexPeriod($0, at: now).remaining }
        let displayed = [fiveHour, weekly].compactMap { $0 }
        if let snapshot, !displayed.isEmpty {
            let time = DateFormatter.localizedString(from: snapshot.observedAt, dateStyle: .short, timeStyle: .short)
            let note = refreshing ? "更新中，" : failed ? "更新失败，" : restored ? "上次数据，" : ""
            let footnote = note.isEmpty ? nil : note + "更新于 \(time)"
            codexHover = (fiveHour, weekly, footnote)
            emptyQuotaNote = nil
            hoverText = displayed.map { window in
                let period = Self.codexPeriod(window, at: now)
                return window.label + " " + period.valueLabel + (period.reset.map { "，" + $0 } ?? "")
            }.joined(separator: "\n")
            if let footnote { hoverText += "\n" + footnote }
        } else {
            codexHover = nil
            hoverText = refreshing ? "正在读取 Codex 额度…" : "额度暂不可用，点击重试"
            emptyQuotaNote = hoverText
        }
        setAccessibilityLabel(hoverText)
        if hoverOpen { showHoverHint() }
        needsDisplay = true
    }

    func updateDeepSeek(snapshot: DeepSeekBalance?, refreshing: Bool, error: String?, restored: Bool,
                        needsAuthorization: Bool = false) {
        if !indicators.isEmpty { animateCombinedIcon() }
        indicators = []
        assistantHover = nil
        assistantProvider = nil
        deepSeekMode = true
        codexHover = nil
        balanceGlyph = snapshot?.symbol ?? "DS"
        balanceWarning = error != nil || snapshot?.available == false
        if let snapshot {
            let time = DateFormatter.localizedString(from: snapshot.observedAt, dateStyle: .short, timeStyle: .short)
            let note = refreshing ? "更新中" : needsAuthorization ? "右键刷新 · 上次"
                : error != nil ? "更新失败" : restored ? "上次数据" : "更新于"
            let status = (snapshot.available ? "" : "余额不可用于调用 · ") + note + " " + time
            balanceHover = (snapshot, status)
            hoverText = "DeepSeek 余额：\(snapshot.summary)\n\(status)"
        } else {
            let status = refreshing ? "正在读取余额…"
                : error ?? (needsAuthorization ? "右键圆环刷新，按提示授权" : "暂时读不到余额")
            balanceHover = (nil, status)
            hoverText = "DeepSeek 余额 · " + status
        }
        setAccessibilityLabel(hoverText)
        if hoverOpen { showHoverHint() }
        needsDisplay = true
    }

    static func assistantReset(_ entry: AssistantQuota.Window, at now: Date) -> String? {
        if let reset = entry.reset, let minutes = entry.minutes {
            return QuotaWindow(["usedPercent": 100 - entry.remaining, "windowDurationMins": minutes,
                                "resetsAt": reset.timeIntervalSince1970])?.resetCountdown(at: now)
        }
        if let reset = entry.reset, reset > now {
            return reset.formatted(date: .abbreviated, time: .shortened) + " 重置"
        }
        return entry.resetLabel
    }

    static func assistantPeriodOrder(_ periods: [AssistantQuota.Window], for provider: QuotaProvider) -> [AssistantQuota.Window] {
        guard provider == .antigravity else { return periods }
        return periods.sorted { $0.minutes == 300 && $1.minutes != 300 }
    }

    func updateAssistant(provider: QuotaProvider, quota: AssistantQuota?, loading: Bool, status: String?) {
        if !indicators.isEmpty { animateCombinedIcon() }
        indicators = []
        deepSeekMode = false
        assistantProvider = provider
        codexHover = nil
        let focused = Self.assistantPeriodOrder(quota?.featured ?? [], for: provider)
        let limited = focused.filter { !$0.unlimited }
        primary = limited.first { $0.minutes == 300 }?.remaining
            ?? limited.first { $0.minutes == nil }?.remaining
        secondary = limited.first { $0.minutes == 10_080 }?.remaining
        if let quota {
            let time = quota.observed.formatted(date: .omitted, time: .shortened)
            let note = loading ? "正在刷新 · 上次读取 \(time)" : status.map { "上次读取 \(time) · " + $0 }
            assistantHover = (quota, note)
            emptyQuotaNote = nil
            hoverText = provider.title + "\n" + focused.map { entry in
                (entry.unlimited ? "\(entry.title)不限" : "\(entry.title)剩余 \(entry.remaining)%")
                    + (Self.assistantReset(entry, at: Date()).map { " · " + $0 } ?? "")
            }.joined(separator: "\n") + (note.map { "\n" + $0 } ?? "")
        } else {
            assistantHover = nil
            let note = loading ? "正在读取…" : status ?? "点击刷新"
            emptyQuotaNote = note
            hoverText = provider.title + "\n" + note
        }
        setAccessibilityLabel(hoverText)
        if hoverOpen { showHoverHint() }
        needsDisplay = true
    }

    private func animateCombinedIcon() {
        guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(fade, forKey: "combinedQuota")
    }

    private func drawCombinedIcon(at center: NSPoint) {
        let radius: CGFloat = 9
        let sector = 360 / CGFloat(indicators.count)
        let gap: CGFloat = 23
        let sweep = sector - gap
        func stroke(from start: CGFloat, sweep: CGFloat, color: NSColor) {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start - sweep, clockwise: true)
            path.lineWidth = 2
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        for (index, item) in indicators.enumerated() {
            let start = 90 - CGFloat(index) * sector - gap / 2
            let track = NSColor.labelColor.withAlphaComponent(0.15).blended(withFraction: 0.26,
                of: item.color.withAlphaComponent(0.48)) ?? item.color.withAlphaComponent(0.26)
            stroke(from: start, sweep: sweep, color: track)
            if let remaining = item.remaining, remaining > 0 {
                stroke(from: start, sweep: sweep * CGFloat(min(remaining, 100)) / 100, color: item.color)
            } else if item.periods.contains(where: { $0.remaining == nil }) {
                let angle = (start - sweep / 2) * .pi / 180
                let point = NSPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                item.color.setFill()
                NSBezierPath(ovalIn: NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)).fill()
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        if !indicators.isEmpty {
            drawCombinedIcon(at: center)
            return
        }
        if deepSeekMode {
            let glyph = balanceGlyph as NSString
            let font = NSFont.systemFont(ofSize: balanceGlyph.count > 1 ? 9 : 15, weight: .semibold)
            let color = balanceWarning ? NSColor.systemOrange : NSColor.labelColor.withAlphaComponent(0.78)
            let attrs: [NSAttributedString.Key:Any] = [.font:font, .foregroundColor:color]
            let size = glyph.size(withAttributes:attrs)
            glyph.draw(at:NSPoint(x:center.x-size.width/2,y:center.y-size.height/2),withAttributes:attrs)
            return
        }
        func ring(radius: CGFloat, remaining: Int?, period: String) {
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2
            let accent = noticeAccent.flatMap { $0.period == period ? $0.color : nil }
            (accent ?? NSColor.labelColor).withAlphaComponent(accent == nil ? 0.17 : 0.30).setStroke()
            track.stroke()
            guard let remaining, remaining > 0 else { return }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                          endAngle: 90 - 360 * CGFloat(remaining) / 100, clockwise: true)
            arc.lineWidth = 2
            arc.lineCapStyle = .round
            let color: NSColor = accent ?? (remaining <= 20 ? .systemOrange : .labelColor)
            color.withAlphaComponent(0.8).setStroke()
            arc.stroke()
        }
        if let assistantProvider {
            if let primary { ring(radius: 10, remaining: primary, period: "5 小时") }
            if let secondary { ring(radius: primary == nil ? 10 : 6.5, remaining: secondary, period: "每周") }
            let agent: CompanionAgent = assistantProvider == .antigravity ? .antigravity : .gemini
            if let image = agent.icon {
                image.draw(in: NSRect(x: center.x - 3.6, y: center.y - 3.6, width: 7.2, height: 7.2),
                           from: .zero, operation: .sourceOver, fraction: 0.95)
            }
            return
        }
        if let primary { ring(radius: 10, remaining: primary, period: "5 小时") }
        if let secondary { ring(radius: primary == nil ? 10 : 6.5, remaining: secondary, period: "每周") }
        if primary == nil && secondary == nil { ring(radius: 10, remaining: nil, period: "额度") }
        let diamond = NSBezierPath()
        diamond.move(to: NSPoint(x: center.x, y: center.y + 2.3))
        diamond.line(to: NSPoint(x: center.x + 2.3, y: center.y))
        diamond.line(to: NSPoint(x: center.x, y: center.y - 2.3))
        diamond.line(to: NSPoint(x: center.x - 2.3, y: center.y))
        diamond.close()
        NSColor.labelColor.withAlphaComponent(0.6).setFill()
        diamond.fill()
    }
}
