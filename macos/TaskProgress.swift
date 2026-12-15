import AppKit

struct ProgressRecord: Equatable {
    struct Row: Equatable {
        enum State { case done, active, pending, recorded }
        let text: String
        let state: State
        var duration = ""
    }
    var started: Date?
    var steps: [Row] = []
    var tools: [Row] = []
    var focus = ""
    var partial = false
    var stage = ""
    var done: Int { steps.filter { $0.state == .done }.count }
    var fraction: Double? { steps.isEmpty ? nil : Double(done) / Double(steps.count) }

    static func decode(_ raw: Any?) -> Any? {
        guard let s = raw as? String, s.utf8.count <= 131072 else { return raw }
        return (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed)) ?? s
    }
    static func clean(_ s: String) -> String {
        String(s.prefix(300)).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    mutating func plan(_ raw: Any?) {
        guard let array = Self.decode(raw) as? [[String:Any]] else { return }
        var next: [Row] = []
        for item in array {
            guard let name = (item["step"] ?? item["title"]) as? String, !Self.clean(name).isEmpty,
                  let status = item["status"] as? String else { steps = []; return }
            let state: Row.State
            switch status.lowercased() {
            case "completed","done": state = .done
            case "in_progress","inprogress","running": state = .active
            case "pending","todo","not_started": state = .pending
            case "skipped": continue
            default: steps = []; return
            }
            next.append(Row(text: Self.clean(name), state: state))
        }
        steps = next
    }
    mutating func history(_ items: [(String,Int64,Int64,String)]) {
        var calls: [Row] = []
        let hasLogPlan = !steps.isEmpty
        var milestones: [String] = []
        var finished = 0
        for (type,start,end,content) in items {
            if type == "agentMessage" {
                guard !hasLogPlan, let line = content.components(separatedBy:.newlines).first else { continue }
                if line.hasPrefix("任务阶段｜") {
                    let names = line.dropFirst("任务阶段｜".count).components(separatedBy:"→").map(Self.clean)
                    if (3...7).contains(names.count), names.allSatisfy({ !$0.isEmpty && $0.count <= 90 }) {
                        milestones = names; finished = 0
                    }
                } else if line.hasPrefix("已完成阶段｜"),
                          let n = Int(line.dropFirst("已完成阶段｜".count).trimmingCharacters(in:.whitespaces)),
                          n >= finished, n <= milestones.count { finished = n }
            } else if type == "plan" {
                guard !hasLogPlan else { continue }
                steps = content.components(separatedBy: .newlines).compactMap {
                    let s = $0.trimmingCharacters(in: .whitespaces)
                    guard ["- [x] ","- [X] ","- [ ] "].contains(String(s.prefix(6))) else { return nil }
                    return Row(text: Self.clean(String(s.dropFirst(6))),state: s.hasPrefix("- [ ]") ? .pending : .done)
                }
            } else {
                let time = end >= start && start > 0 ? String(format:"%.1f s",Double(end-start)/1000) : ""
                let suffix = content.isEmpty ? "" : " · " + Self.clean((content as NSString).lastPathComponent)
                calls.append(Row(text: Self.label(type)+suffix, state: .recorded, duration: time))
            }
        }
        if !milestones.isEmpty && !hasLogPlan {
            steps = milestones.enumerated().map { i, name in
                Row(text:name,state:i < finished ? .done : (i == finished ? .active : .pending))
            }
        }
        if !calls.isEmpty { tools = calls; partial = false }
    }
    static func label(_ name: String) -> String {
        let labels = ["exec":"执行工具","commandExecution":"执行命令","exec_command":"执行命令","run_command":"执行命令",
            "fileChange":"修改文件","apply_patch":"更新文件","mcpToolCall":"调用扩展","webSearch":"搜索网页",
            "read_file":"读取文件","edit_file":"编辑文件","write_file":"写入文件","search_web":"搜索网页",
            "imageView":"查看图片","collabAgentToolCall":"协作任务","imageGeneration":"生成图片",
            "computerUse":"操作电脑","ask_user":"提问","write_stdin":"查看命令进度","shell_command":"执行命令"]
        return labels[name] ?? String(name.prefix(64))
    }
}

// One session per open panel, always used on the serial read queue.
final class ProgressLog {
    private var offset: UInt64 = 0
    private var identity: UInt64?
    private var stamp: Date?
    private var current = ProgressRecord()
    private var matches = false
    private var target: String?
    private let iso = ISO8601DateFormatter()
    private let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]; return f
    }()
    func read(_ url: URL, turn: String?) -> ProgressRecord {
        guard let info = try? FileManager.default.attributesOfItem(atPath:url.path),
              let size = (info[.size] as? NSNumber)?.uint64Value,
              let file = try? FileHandle(forReadingFrom:url) else { return ProgressRecord() }
        defer { try? file.close() }
        let inode = (info[.systemFileNumber] as? NSNumber)?.uint64Value
        let date = info[.modificationDate] as? Date
        if target != turn || identity != inode || size < offset || (size == offset && stamp != date) || size-offset > 4194304 {
            current = ProgressRecord(); matches = false; offset = 0
            if size > 4194304 { offset = size - 4194304; current.partial = true }
        }
        identity = inode; stamp = date; target = turn
        guard size > offset, (try? file.seek(toOffset:offset)) != nil,
              let data = try? file.read(upToCount:Int(size-offset)), let end = data.lastIndex(of:10) else { return current }
        offset += UInt64(end+1)
        for line in data[...end].split(separator:10) {
            guard line.count < 524288 else {
                if turn == nil && line.prefix(512).range(of: Data("USER_INPUT".utf8)) != nil {
                    matches = false; current = ProgressRecord(); current.partial = true
                }
                continue
            }
            guard let d = try? JSONSerialization.jsonObject(with: Data(line)) as? [String:Any] else { continue }
            if let turn {
                guard let p = d["payload"] as? [String:Any], let type = p["type"] as? String else { continue }
                if type == "task_started" || d["type"] as? String == "turn_context" {
                    guard let id = p["turn_id"] as? String else { continue }
                    if matches != (id == turn) {
                        current = ProgressRecord(); matches = id == turn
                        current.partial = type != "task_started"
                    }
                    continue
                }
                guard matches, ["function_call","custom_tool_call"].contains(type), let name = p["name"] as? String else { continue }
                if name == "update_plan" {
                    current.plan((ProgressRecord.decode(p["arguments"] ?? p["input"]) as? [String:Any])?["plan"])
                } else { current.tools.append(.init(text: ProgressRecord.label(name),state:.recorded)) }
            } else {
                let kind = d["type"] as? String
                if kind == "USER_INPUT" {
                    if (d["content"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("<SYSTEM_MESSAGE>") == true { continue }
                    current = ProgressRecord(); matches = true
                    if let s = d["created_at"] as? String { current.started = iso.date(from:s) ?? fractional.date(from:s) }
                    continue
                }
                if matches, kind == "GENERIC" {
                    current.stage = d["status"] as? String == "RUNNING" ? "执行工具" : "等待模型响应"
                }
                guard matches, kind == "PLANNER_RESPONSE", let calls = d["tool_calls"] as? [[String:Any]] else { continue }
                for call in calls {
                    guard let name = call["name"] as? String else { continue }
                    let args = call["args"] as? [String:Any]
                    switch name {
                    case "update_steps": current.plan(args?["steps"])
                    case "update_focus": current.focus = ProgressRecord.clean(ProgressRecord.decode(args?["focus"]) as? String ?? "")
                    default:
                        current.stage = "执行工具"
                        let path = ProgressRecord.decode(args?["AbsolutePath"] ?? args?["TargetFile"] ?? args?["Path"]) as? String
                        let suffix = path.map { " · " + ProgressRecord.clean(($0 as NSString).lastPathComponent) } ?? ""
                        current.tools.append(.init(text: ProgressRecord.label(name)+suffix,state:.recorded))
                    }
                }
            }
        }
        return current
    }
}

final class TaskChecklistButton: NSButton {
    var pressed: (() -> Void)?
    var rotatesWhenExpanded = false
    var isExpanded = false {
        didSet {
            guard oldValue != isExpanded else { return }
            updateVisual(animated: true)
        }
    }
    private let hasSymbol: Bool
    private let badge = NSView()
    private let iconLayerView = NSImageView()
    private var tracking: NSTrackingArea?
    private var hovered = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isEnabled else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    init(_ title: String, symbol: String? = nil, pointSize: CGFloat = 10.5, weight: NSFont.Weight = .semibold) {
        self.hasSymbol = symbol != nil
        super.init(frame: .zero)
        wantsLayer = true
        isBordered = false
        self.title = symbol == nil ? title : ""
        badge.wantsLayer = true
        badge.layer?.cornerCurve = .continuous
        badge.setAccessibilityElement(false)
        addSubview(badge, positioned: .below, relativeTo: nil)
        if let symbol {
            image = nil
            iconLayerView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
            iconLayerView.imageScaling = .scaleNone
            iconLayerView.wantsLayer = true
            iconLayerView.setAccessibilityElement(false)
            addSubview(iconLayerView)
            toolTip = title
        }
        setAccessibilityLabel(title)
        target = self
        action = #selector(invoke)
        updateVisual(animated: false)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if hasSymbol {
            let side = min(22, min(bounds.width, bounds.height) - 4)
            let rect = NSRect(x: round((bounds.width - side) / 2), y: round((bounds.height - side) / 2),
                              width: side, height: side)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            badge.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            badge.frame = rect
            badge.layer?.position = CGPoint(x: rect.midX, y: rect.midY)
            badge.layer?.cornerRadius = side / 2
            iconLayerView.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            iconLayerView.frame = rect
            iconLayerView.layer?.position = CGPoint(x: rect.midX, y: rect.midY)
            CATransaction.commit()
        } else {
            let rect = bounds.insetBy(dx: 0, dy: 2)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            badge.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            badge.frame = rect
            badge.layer?.position = CGPoint(x: rect.midX, y: rect.midY)
            badge.layer?.cornerRadius = 7
            CATransaction.commit()
        }
        updateVisual(animated: false)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateVisual(animated: true) }
    override func mouseExited(with event: NSEvent) { hovered = false; updateVisual(animated: true) }

    override func mouseDown(with event: NSEvent) {
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.08
                badge.layer?.transform = CATransform3DMakeScale(0.90, 0.90, 1)
            }
        }
        super.mouseDown(with: event)
        if animate {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.16
                badge.layer?.transform = CATransform3DIdentity
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisual(animated: false)
    }

    private func updateVisual(animated: Bool) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration: TimeInterval = (animated && !reduce) ? 0.16 : 0
        let fill: NSColor
        let border: NSColor
        if hasSymbol {
            if isExpanded {
                fill = NSColor.controlAccentColor.withAlphaComponent(hovered ? 0.24 : 0.16)
                border = NSColor.controlAccentColor.withAlphaComponent(0.32)
            } else {
                fill = NSColor.labelColor.withAlphaComponent(hovered ? 0.13 : 0.055)
                border = NSColor.labelColor.withAlphaComponent(hovered ? 0.16 : 0.08)
            }
        } else {
            fill = NSColor.labelColor.withAlphaComponent(hovered && isEnabled ? 0.08 : 0)
            border = .clear
        }
        let tint: NSColor = isExpanded ? .controlAccentColor : (hovered ? .labelColor : .secondaryLabelColor)
        let angle: CGFloat = (rotatesWhenExpanded && isExpanded) ? .pi : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if duration > 0 {
                NSAnimationContext.runAnimationGroup {
                    $0.duration = duration
                    $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    badge.layer?.backgroundColor = fill.cgColor
                    badge.layer?.borderWidth = hasSymbol ? 0.5 : 0
                    badge.layer?.borderColor = border.cgColor
                    iconLayerView.contentTintColor = tint
                    if hasSymbol {
                        iconLayerView.layer?.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
                    }
                }
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                badge.layer?.backgroundColor = fill.cgColor
                badge.layer?.borderWidth = hasSymbol ? 0.5 : 0
                badge.layer?.borderColor = border.cgColor
                iconLayerView.contentTintColor = tint
                if hasSymbol {
                    iconLayerView.layer?.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
                }
                CATransaction.commit()
            }
        }
    }

    @objc private func invoke() { pressed?() }
}

private final class StepList: NSView {
    override var isFlipped: Bool { true }
    var rows: [ProgressRecord.Row] = []
    var tint = NSColor.controlAccentColor
    var tools = false
    private let ring = CAShapeLayer()
    func updateIndicator(reduce:Bool, waiting:Bool) {
        guard !tools, let index = rows.firstIndex(where: { $0.state == .active }) else {
            ring.removeAllAnimations(); ring.removeFromSuperlayer(); return
        }
        wantsLayer = true
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if ring.superlayer == nil { layer?.addSublayer(ring) }
        ring.bounds = CGRect(x:0,y:0,width:11,height:11)
        ring.position = CGPoint(x:11.5,y:CGFloat(index)*25+12.5)
        ring.path = CGPath(ellipseIn:ring.bounds.insetBy(dx:1,dy:1),transform:nil)
        ring.fillColor = nil; ring.strokeColor = tint.cgColor
        ring.lineWidth = 1.6; ring.lineCap = .round; ring.strokeEnd = waiting ? 1 : 0.72
        CATransaction.commit()
        let key = waiting ? "opacity" : "transform.rotation.z"
        if reduce { ring.removeAllAnimations() }
        else if ring.animation(forKey:key) == nil {
            ring.removeAllAnimations()
            let animation = CABasicAnimation(keyPath:key)
            animation.fromValue = waiting ? 0.35 : 0.0
            animation.toValue = waiting ? 1.0 : 2.0 * Double.pi
            animation.autoreverses = waiting
            animation.duration = 0.85; animation.repeatCount = .infinity
            ring.add(animation,forKey:key)
        }
    }
    @objc(view:stringForToolTip:point:userData:) func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let index = Int(point.y / 25)
        return rows.indices.contains(index) ? rows[index].text : ""
    }
    override func draw(_ dirtyRect: NSRect) {
        let begin = max(0,Int(dirtyRect.minY / 25))
        let stop = min(rows.count,Int(dirtyRect.maxY / 25)+1)
        guard stop > begin else { return }
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        for i in begin..<stop {
            let row = rows[i], y = CGFloat(i)*25
            let active = row.state == .active
            let color: NSColor = active ? tint : .secondaryLabelColor
            if active {
                tint.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect:NSRect(x:0,y:y+1,width:bounds.width,height:23),xRadius:8,yRadius:8).fill()
            }
            let mark = row.state == .done ? "✓" : (active ? "" : (tools ? "·" : "○"))
            (mark as NSString).draw(at:NSPoint(x:6,y:y+4),withAttributes:[.foregroundColor:color,.font:NSFont.systemFont(ofSize:13,weight:.medium)])
            (row.text as NSString).draw(in:NSRect(x:24,y:y+5,width:bounds.width-(tools ? 91 : 29),height:16),
                withAttributes:[.font:NSFont.systemFont(ofSize:11.5,weight:active ? .semibold : .regular),
                                .foregroundColor:active || tools ? NSColor.labelColor : NSColor.secondaryLabelColor,
                                .paragraphStyle:style])
            (row.duration as NSString).draw(at:NSPoint(x:bounds.width-61,y:y+6),
                withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:10,weight:.regular),.foregroundColor:color])
        }
    }
}

enum ProgressShape: CaseIterable {
    case planning, searching, executing, writing, waiting, finished
    static func resolve(_ phase:String, _ row:String?, waiting:Bool, complete:Bool) -> Self {
        if waiting { return .waiting }
        if complete { return .finished }
        let text = (row ?? "") + " " + String(phase.prefix(24))
        func has(_ words:[String]) -> Bool { words.contains { text.localizedCaseInsensitiveContains($0) } }
        if has(["检索","读取","查阅","搜索","调研","查找","search","research"]) { return .searching }
        if has(["编译","运行","测试","执行","工具","验证","部署","build","test"]) { return .executing }
        if has(["修改","编辑","实现","生成","撰写","回复","写入","整理","write"]) { return .writing }
        return .planning
    }
}

private final class PhaseOrb: NSView {
    var tint = NSColor.controlAccentColor
    var angle: CGFloat = 0
    var shape = ProgressShape.planning {
        didSet {
            if oldValue != shape { from = oldValue; blend = 0 }
        }
    }
    private var from = ProgressShape.planning
    var blend: CGFloat = 1
    private func point(_ i:Int, _ form:ProgressShape) -> (CGFloat,CGFloat,CGFloat) {
        let t = CGFloat(i)/42, z = 2*t-1, a = CGFloat(i)*2.39996+angle
        let r = sqrt(max(0,1-z*z)), d = r*sin(a)
        let b = CGFloat(i)*2*CGFloat.pi/21.5 + angle
        let side:CGFloat = i%2 == 0 ? 1 : -1
        switch form {
        case .planning:
            let radius = 10.5+1.6*sin(angle*1.6)
            return (radius*r*cos(a),radius*(0.89*z+0.45*d),d)
        case .searching:
            let size:CGFloat = i%3 == 0 ? 5 : 13
            return (size*cos(b),size*sin(b)*0.54+size*cos(b)*0.34,sin(b))
        case .executing:
            return (11*cos(b),side*7*cos(b)+7*sin(b),sin(b))
        case .writing:
            return (24*t-12,side*4+4*sin(10*t+angle*2),cos(10*t+angle*2))
        case .waiting:
            let radius = 10+1.4*sin(angle*2)
            return (radius*cos(b),radius*sin(b),sin(angle*2)*0.6)
        case .finished:
            return (20*t-10,t < 0.35 ? 16*t : 5.6-20*(t-0.35),0.6)
        }
    }
    override func draw(_ rect:NSRect) {
        let m = blend*blend*(3-2*blend)
        for i in 0..<43 {
            let to = point(i,shape), old = blend < 1 ? point(i,from) : to
            let x = bounds.midX + old.0 + (to.0-old.0)*m
            let y = bounds.midY + old.1 + (to.1-old.1)*m
            let depth = old.2 + (to.2-old.2)*m, size = 1.7+depth*0.62
            tint.withAlphaComponent(0.62+depth*0.35).setFill()
            NSBezierPath(ovalIn:NSRect(x:x-size/2,y:y-size/2,width:size,height:size)).fill()
        }
    }
}

final class TaskProgressBody: NSView {
    static var enabled: Bool { UserDefaults.standard.object(forKey:"PerchTaskDetails") as? Bool ?? true }
    static var particles: Bool { UserDefaults.standard.object(forKey:"PerchTaskParticles") as? Bool ?? true }
    private let title = NSTextField(labelWithString:"")
    private let stage = NSTextField(labelWithString:"")
    private let detail = NSTextField(labelWithString:"")
    private let ratio = NSTextField(labelWithString:"")
    private let elapsed = NSTextField(labelWithString:"")
    private let close = TaskChecklistButton("收起进度", symbol: "xmark", pointSize: 9.5, weight: .semibold)
    private let history = TaskChecklistButton("工具调用")
    private let list = StepList()
    private let scroll = NSScrollView()
    private let orb = PhaseOrb()
    private let track = CALayer(), fill = CALayer(), dots = CAShapeLayer()
    private var record = ProgressRecord()
    private var showingTools = false
    private var reduced = false
    private var waitingForInput = false
    private var tint = NSColor.controlAccentColor
    var onClose: (() -> Void)?
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        for label in [title,stage,detail,ratio,elapsed] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.font = .systemFont(ofSize:11,weight:.medium)
            label.textColor = .secondaryLabelColor
            addSubview(label)
        }
        title.font = .systemFont(ofSize:12,weight:.semibold); title.textColor = .labelColor
        stage.font = .systemFont(ofSize:13,weight:.semibold); stage.textColor = .labelColor
        ratio.alignment = .right; elapsed.alignment = .right
        elapsed.font = .monospacedDigitSystemFont(ofSize:10.5,weight:.medium)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay
        scroll.documentView = list; scroll.autohidesScrollers = true
        history.font = .systemFont(ofSize:11,weight:.medium); history.alignment = .left
        for v in [close,history,scroll,orb] as [NSView] { addSubview(v) }
        close.pressed = { [weak self] in self?.onClose?() }
        history.pressed = { [weak self] in
            guard let self else { return }
            self.showingTools.toggle(); self.renderRows(reset:true)
        }
        layer?.addSublayer(track); track.addSublayer(dots); track.addSublayer(fill)
        track.cornerRadius = 2; fill.cornerRadius = 2; track.isHidden = true
        fill.anchorPoint = CGPoint(x:0,y:0.5)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); needsLayout = true
    }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, x: CGFloat = orb.isHidden ? 15 : 51
        title.frame = NSRect(x:15,y:12,width:w-137,height:17)
        ratio.frame = NSRect(x:w-125,y:13,width:87,height:16)
        close.frame = NSRect(x:w-35,y:6,width:28,height:27)
        orb.frame = NSRect(x:12,y:34,width:32,height:32)
        stage.frame = NSRect(x:x,y:32,width:w-x-13,height:18)
        detail.frame = NSRect(x:x,y:50,width:w-x-13,height:16)
        let top: CGFloat = record.steps.isEmpty ? 72 : 84
        scroll.frame = NSRect(x:10,y:top,width:w-20,height:max(0,h-top-36))
        let target = NSSize(width:scroll.contentSize.width,height:CGFloat(list.rows.count)*25)
        if list.frame.size != target {
            list.frame.size = target
            list.removeAllToolTips()
            list.addToolTip(list.bounds,owner:list,userData:nil)
        }
        history.frame = NSRect(x:14,y:h-33,width:w-120,height:26)
        elapsed.frame = NSRect(x:w-107,y:h-26,width:92,height:16)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.backgroundColor = nil
        let path = CGMutablePath()
        path.move(to: .init(x:2,y:2)); path.addLine(to: .init(x:max(2,w-32),y:2))
        dots.path = path; dots.lineDashPattern = [0.5,6]; dots.lineCap = .round
        dots.lineWidth = 2.6; dots.strokeColor = NSColor.labelColor.withAlphaComponent(0.23).cgColor
        dots.frame = CGRect(x:0,y:0,width:max(0,w-30),height:4)
        fill.backgroundColor = tint.cgColor
        track.frame = NSRect(x:15,y:72,width:max(0,w-30),height:4)
        fill.position = CGPoint(x:0,y:2)
        CATransaction.commit()
        let width = track.bounds.width * CGFloat(record.fraction ?? 0)
        if fill.bounds.width != width {
            CATransaction.begin(); CATransaction.setAnimationDuration(reduced ? 0 : 0.3)
            fill.bounds = CGRect(x:0,y:0,width:width,height:4); CATransaction.commit()
        }
    }
    func update(_ data: ProgressRecord, name: String, phase: String, waiting: Bool, reduce: Bool) {
        let motionChanged = reduced != reduce
        reduced = reduce
        title.stringValue = name; title.toolTip = name
        waitingForInput = waiting
        let active = data.steps.first { $0.state == .active }?.text
        let complete = !data.steps.isEmpty && data.done == data.steps.count
        tint = waiting ? .systemOrange : (complete ? .systemGreen : .controlAccentColor)
        orb.shape = ProgressShape.resolve(phase,active,waiting:waiting,complete:complete)
        if reduce || orb.window == nil { orb.blend = 1 }
        stage.stringValue = phase
        stage.toolTip = phase
        orb.isHidden = !Self.particles; orb.tint = tint; orb.needsDisplay = true
        detail.stringValue = active ?? (!data.focus.isEmpty ? data.focus : (complete ? "计划阶段已完成" : (data.steps.isEmpty ? "当前活动" : "等待下一阶段")))
        detail.toolTip = detail.stringValue
        ratio.stringValue = data.fraction.map { "\(data.done)/\(data.steps.count)  ·  \(Int(($0*100).rounded()))%" } ?? ""
        ratio.textColor = tint; track.isHidden = data.steps.isEmpty
        if motionChanged || data != record || list.tint != tint || list.rows.isEmpty {
            let reset = record.steps != data.steps
            record = data
            if data.tools.isEmpty { showingTools = false }
            renderRows(reset:reset && !showingTools)
        }
        tick(); needsLayout = true
    }
    func tick() {
        if let start = record.started {
            let s = max(0, Int(Date().timeIntervalSince(start)))
            elapsed.stringValue = String(format:"用时 %d:%02d",s/60,s%60)
        } else { elapsed.stringValue = "" }
    }
    func rotate() {
        guard !orb.isHidden, !reduced, window?.isVisible == true else { return }
        orb.blend = min(1, orb.blend + 0.20)
        orb.angle += orb.shape == .waiting ? 0.075 : 0.108
        orb.needsDisplay = true
    }
    func setShowingTools(_ show: Bool) {
        guard showingTools != show, (!show || !record.tools.isEmpty) else { return }
        showingTools = show
        renderRows(reset: true)
    }

    private func renderRows(reset: Bool) {
        let tools = showingTools
        let previous = list.rows
        list.tools = tools; list.tint = tint
        list.rows = tools ? Array(record.tools.reversed()) : record.steps
        history.title = showingTools ? "‹  返回任务进度" : "工具调用  \(record.tools.count)\(record.partial ? "+" : "")\(record.tools.isEmpty ? "" : "  ›")"
        history.isEnabled = !record.tools.isEmpty
        if list.rows.isEmpty {
            list.rows = [.init(text:record.partial ? "本轮记录不完整" : "暂无分阶段计划",state:.recorded)]
        }
        list.updateIndicator(reduce:reduced,waiting:waitingForInput)
        needsLayout = true; layoutSubtreeIfNeeded()
        if reset {
            let index = tools ? 0 : (list.rows.firstIndex { $0.state == .active } ?? 0)
            list.scroll(NSPoint(x:0,y:CGFloat(max(0,index-2))*25))
        }
        if !reduced && previous != list.rows {
            list.wantsLayer = true
            let fade = CATransition(); fade.type = .fade; fade.duration = 0.18
            list.layer?.add(fade,forKey:"rows")
        }
        list.needsDisplay = true
    }
}

final class ProgressSession {
    let id: String
    let turn: String?
    let body = TaskProgressBody(frame:NSRect(x:0,y:0,width:292,height:246))
    let log = ProgressLog()
    var panel: FloatingGlassPanel!
    var timer: Timer?
    var motion: Timer?
    var busy = false
    var monitors = [Any]()
    init(id:String, turn:String?) { self.id = id; self.turn = turn }
    func stop() {
        timer?.invalidate(); motion?.invalidate()
        monitors.forEach(NSEvent.removeMonitor); monitors.removeAll()
    }
    deinit { stop() }
    static func frame(near anchor:NSRect, cards:NSRect, screen:NSRect) -> NSRect {
        let area = screen.insetBy(dx:6,dy:6)
        let w = min(292,area.width), h = min(246,area.height)
        var x = anchor.midX-w/2, y = cards.maxY+7
        if y+h > area.maxY {
            if cards.maxX+7+w <= area.maxX { x = cards.maxX+7; y = anchor.midY-h/2 }
            else if cards.minX-7-w >= area.minX { x = cards.minX-w-7; y = anchor.midY-h/2 }
            else { y = cards.minY-7-h }
        }
        return NSRect(x:max(area.minX,min(x,area.maxX-w)),y:max(area.minY,min(y,area.maxY-h)),width:w,height:h)
    }
}
