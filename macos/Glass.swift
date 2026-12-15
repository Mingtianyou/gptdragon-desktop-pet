import AppKit

enum GlassMotion {
    static func unit(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }

    static func ease(_ progress: CGFloat) -> CGFloat {
        let t = unit(progress)
        return t * t * (3 - 2 * t)
    }

    static func mix(_ from: CGFloat, _ to: CGFloat, _ progress: CGFloat) -> CGFloat {
        from + (to - from) * progress
    }

    static func frame(from: NSRect, to: NSRect, progress: CGFloat) -> NSRect {
        NSRect(x: mix(from.minX, to.minX, progress), y: mix(from.minY, to.minY, progress),
               width: mix(from.width, to.width, progress), height: mix(from.height, to.height, progress))
    }

    static func panelSeed(in bounds: NSRect, near point: NSPoint) -> NSRect {
        let width = min(24, bounds.width), height = min(24, bounds.height)
        return NSRect(x: min(max(bounds.minX, point.x - width / 2), bounds.maxX - width),
                      y: min(max(bounds.minY, point.y - height / 2), bounds.maxY - height),
                      width: width, height: height)
    }

    static func taskReveal(_ progress: CGFloat, index: Int, count: Int) -> CGFloat {
        let delay = 0.27 * CGFloat(index) / CGFloat(max(1, count - 1))
        return ease((progress - delay) / (1 - delay))
    }
}

enum GlassMetrics {
    static let inset: CGFloat = 12
    static let commandRowHeight: CGFloat = 31
    static let control = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let heading = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static func symbol(_ name: String, label: String? = nil, size: CGFloat = 13) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }
}

final class GlassCommandButton: NSButton {
    private let icon = NSImageView()
    private let text = NSTextField(labelWithString: "")
    private let value = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    private let wash = NSView()
    private var tracking: NSTrackingArea?
    private var hovered = false
    var keyboardSelected = false { didSet { updateHighlight() } }

    init(label: String, image: NSImage?, detail: String? = nil, opensPage: Bool = false) {
        super.init(frame: .zero)
        isBordered = false
        isTransparent = true
        wash.wantsLayer = true
        wash.layer?.cornerRadius = 7
        wash.layer?.cornerCurve = .continuous
        wash.alphaValue = 0
        addSubview(wash)
        icon.contentTintColor = .labelColor
        icon.imageScaling = .scaleProportionallyDown
        addSubview(icon)
        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.textColor = .labelColor
        text.lineBreakMode = .byTruncatingTail
        addSubview(text)
        value.font = .systemFont(ofSize: 11, weight: .medium)
        value.textColor = .secondaryLabelColor
        value.lineBreakMode = .byTruncatingTail
        value.alignment = .right
        addSubview(value)
        accessory.contentTintColor = .secondaryLabelColor
        addSubview(accessory)
        subviews.forEach { $0.setAccessibilityElement(false) }
        configure(label: label, image: image, detail: detail, accessorySymbol: opensPage ? "chevron.right" : nil)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(label: String, image: NSImage?, detail: String?, accessorySymbol: String? = nil, enabled: Bool = true) {
        if title != label { title = label }
        text.stringValue = label
        icon.image = image
        setAccessibilityLabel(label)
        setAccessibilityValue(detail)
        toolTip = detail.map { label + " · " + $0 }
        value.stringValue = detail ?? ""
        value.isHidden = detail == nil
        accessory.image = accessorySymbol.flatMap { GlassMetrics.symbol($0, size: 11) }
        accessory.isHidden = accessory.image == nil
        if isEnabled != enabled { isEnabled = enabled }
        alphaValue = enabled ? 1 : 0.6
        needsLayout = true
    }

    override func layout() {
        super.layout()
        wash.frame = bounds.insetBy(dx: 1, dy: 1)
        icon.frame = NSRect(x: 10, y: (bounds.height - 15) / 2, width: 15, height: 15)
        var trailing = max(35, bounds.width - 10)
        if !accessory.isHidden {
            accessory.frame = NSRect(x: trailing - 12, y: (bounds.height - 12) / 2, width: 12, height: 12)
            trailing -= 17
        }
        if !value.isHidden {
            let width = min(max(0, (trailing - 42) * 0.48), ceil(value.intrinsicContentSize.width) + 2)
            value.frame = NSRect(x: trailing - width, y: (bounds.height - 16) / 2, width: width, height: 16)
            trailing -= width + 8
        }
        text.frame = NSRect(x: 35, y: (bounds.height - 18) / 2, width: max(0, trailing - 35), height: 18)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateHighlight() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateHighlight() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateHighlight() }
    private func updateHighlight() {
        wash.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.105).cgColor
        let active = isEnabled && (hovered || keyboardSelected)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            wash.alphaValue = active ? 1 : 0
        } else {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.12
                wash.animator().alphaValue = active ? 1 : 0
            }
        }
    }
}

final class PetContextMenuView: NSView {
    private let commands: [NSMenuItem]
    private var buttons: [GlassCommandButton] = []
    private var selected: Int?
    var perform: ((NSMenuItem) -> Void)?

    init(items: [NSMenuItem]) {
        commands = items.filter { !$0.isSeparatorItem }
        let rowHeight = GlassMetrics.commandRowHeight
        let height = 14 + items.reduce(CGFloat(0)) { $0 + ($1.isSeparatorItem ? 9 : rowHeight) }
        super.init(frame: NSRect(x: 0, y: 0, width: 226, height: height))
        var y = bounds.height - 7
        for item in items {
            if item.isSeparatorItem {
                let line = NSBox(frame: NSRect(x: 14, y: y - 5, width: bounds.width - 28, height: 1))
                line.boxType = .separator
                addSubview(line)
                y -= 9
            } else {
                y -= rowHeight
                let button = GlassCommandButton(label: item.title, image: item.image)
                button.frame = NSRect(x: 7, y: y, width: bounds.width - 14, height: rowHeight)
                button.target = self
                button.action = #selector(selectCommand(_:))
                button.tag = buttons.count
                addSubview(button)
                buttons.append(button)
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func handleKey(_ event: NSEvent) -> Bool {
        guard !buttons.isEmpty else { return false }
        switch event.keyCode {
        case 125, 126:
            let step = event.keyCode == 125 ? 1 : -1
            let index = (selected ?? (step > 0 ? -1 : 0)) + step
            selected = (index + buttons.count) % buttons.count
            for button in buttons { button.keyboardSelected = button.tag == selected }
            return true
        case 36, 49, 76:
            if let selected { selectCommand(buttons[selected]) }
            return selected != nil
        default: return false
        }
    }

    @objc private func selectCommand(_ sender: NSButton) {
        if commands.indices.contains(sender.tag) { perform?(commands[sender.tag]) }
    }
}

final class TabbedGlassPanel: NSView {
    struct Row {
        enum Control {
            case command(accessory: String?, perform: () -> Void)
            case toggle(isOn: Bool, change: (Bool) -> Void)
        }
        let title: String
        let symbol: String
        let detail: String?
        let enabled: Bool
        let control: Control
        var preview: (() -> Void)?

        init(title: String, symbol: String, detail: String? = nil, opensPage: Bool = false,
             accessory: String? = nil, enabled: Bool = true, perform: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.detail = detail
            self.enabled = enabled
            control = .command(accessory: opensPage ? "chevron.right" : accessory, perform: perform)
        }

        init(title: String, symbol: String, isOn: Bool, detail: String? = nil, preview: (() -> Void)? = nil, change: @escaping (Bool) -> Void) {
            self.title = title
            self.symbol = symbol
            self.detail = detail
            enabled = true
            self.preview = preview
            control = .toggle(isOn: isOn, change: change)
        }
    }

    private final class Document: NSView { override var isFlipped: Bool { true } }
    private final class FirstClickSwitch: NSSwitch {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    private final class FirstClickTabs: NSSegmentedControl {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    private final class SwitchRow: NSView {
        private let label = GlassCommandButton(label: "", image: nil)
        private let toggle = FirstClickSwitch()
        private var change: ((Bool) -> Void)?
        private var preview: (() -> Void)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            label.target = self
            label.action = #selector(toggleFromLabel)
            toggle.controlSize = .small
            toggle.target = self
            toggle.action = #selector(toggleChanged)
            addSubview(label)
            addSubview(toggle)
        }

        required init?(coder: NSCoder) { nil }

        func configure(_ row: Row, isOn: Bool, change: @escaping (Bool) -> Void) {
            self.change = change
            preview = row.preview
            label.configure(label: row.title, image: GlassMetrics.symbol(row.symbol), detail: row.detail)
            label.setAccessibilityElement(preview != nil)
            label.toolTip = preview != nil ? "点击预览，右侧开关控制自动播放" : nil
            toggle.setAccessibilityLabel(row.title)
            toggle.toolTip = row.detail
            let state: NSControl.StateValue = isOn ? .on : .off
            if toggle.state != state { toggle.state = state }
        }

        override func layout() {
            super.layout()
            let size = toggle.intrinsicContentSize
            toggle.frame = NSRect(x: bounds.width - size.width - 10, y: (bounds.height - size.height) / 2,
                                  width: size.width, height: size.height)
            label.frame = NSRect(x: 0, y: 0, width: max(0, toggle.frame.minX), height: bounds.height)
        }

        @objc private func toggleFromLabel() {
            if let preview { preview(); return }
            let next = toggle.state != .on
            toggle.animator().state = next ? .on : .off
            change?(next)
        }

        @objc private func toggleChanged() { change?(toggle.state == .on) }
    }

    private let title: NSTextField
    private let closeButton = NSButton()
    private let backButton = NSButton()
    private let tabs: NSSegmentedControl
    private let scroll = NSScrollView()
    private let document = Document()
    private let rowHeight = GlassMetrics.commandRowHeight
    private var rows: [Row] = []
    private var rowViews: [NSView] = []
    var changeTab: ((Int) -> Void)?
    var dismiss: (() -> Void)?
    var goBack: (() -> Void)? { didSet { backButton.isHidden = goBack == nil; needsLayout = true } }
    var maximumVisibleRows: Int?
    private var headerHeight: CGFloat { tabs.isHidden ? 40 : 70 }
    var preferredHeight: CGFloat { headerHeight + 2 + CGFloat(min(rows.count, maximumVisibleRows ?? rows.count)) * rowHeight }

    init(title: String, categories: [String] = [], tab: Int = 0) {
        self.title = NSTextField(labelWithString: title)
        tabs = FirstClickTabs(labels: categories, trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: .zero)
        self.title.font = GlassMetrics.heading
        closeButton.isBordered = false
        let closeLabel = "关闭" + title
        closeButton.image = GlassMetrics.symbol("xmark", label: closeLabel, size: 10)
        closeButton.toolTip = closeLabel
        closeButton.target = self
        closeButton.action = #selector(close)
        backButton.isBordered = false
        backButton.image = GlassMetrics.symbol("chevron.left", label: "返回桌宠设置", size: 11)
        backButton.toolTip = "返回桌宠设置"
        backButton.setAccessibilityLabel("返回桌宠设置")
        backButton.target = self
        backButton.action = #selector(back)
        backButton.isHidden = true
        tabs.isHidden = categories.count < 2
        if categories.indices.contains(tab) { tabs.selectedSegment = tab }
        tabs.controlSize = .small
        tabs.target = self
        tabs.action = #selector(selectTab)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = document
        [self.title, closeButton, backButton, tabs, scroll].forEach(addSubview)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ rows: [Row], switchingTabs: Bool = false) {
        let offset = switchingTabs ? 0 : scroll.contentView.bounds.minY
        self.rows = rows
        if switchingTabs {
            rowViews.forEach { $0.removeFromSuperview() }
            rowViews.removeAll()
        }
        while rowViews.count > rows.count { rowViews.removeLast().removeFromSuperview() }
        for (index, row) in rows.enumerated() {
            let existing = rowViews.indices.contains(index) ? rowViews[index] : nil
            let view: NSView
            switch row.control {
            case .command(let accessory, _):
                let button = existing as? GlassCommandButton ?? GlassCommandButton(label: row.title, image: nil)
                button.target = self
                button.action = #selector(selectRow(_:))
                button.tag = index
                button.configure(label: row.title, image: GlassMetrics.symbol(row.symbol), detail: row.detail,
                                 accessorySymbol: accessory, enabled: row.enabled)
                view = button
            case .toggle(let isOn, let change):
                let toggle = existing as? SwitchRow ?? SwitchRow(frame: .zero)
                toggle.configure(row, isOn: isOn, change: change)
                view = toggle
            }
            if existing !== view {
                existing?.removeFromSuperview()
                if existing == nil { rowViews.append(view) } else { rowViews[index] = view }
                document.addSubview(view)
            }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(offset, max(0, document.frame.height - scroll.contentSize.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
        if switchingTabs && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            document.wantsLayer = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.28
            fade.toValue = 1
            fade.duration = 0.16
            document.layer?.add(fade, forKey: "settingsTab")
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let leading: CGFloat = goBack == nil ? 14 : 38
        title.frame = NSRect(x: leading, y: max(0, height - 28), width: max(0, width - leading - 38), height: 18)
        backButton.frame = NSRect(x: 9, y: max(0, height - 30), width: 23, height: 20)
        closeButton.frame = NSRect(x: max(0, width - 35), y: max(0, height - 30), width: 23, height: 20)
        tabs.frame = NSRect(x: 13, y: max(0, height - 57), width: max(0, width - 26), height: 22)
        scroll.frame = NSRect(x: 8, y: 8, width: max(0, width - 16), height: max(0, height - headerHeight))
        let contentWidth = scroll.contentSize.width
        document.frame = NSRect(x: 0, y: 0, width: contentWidth, height: rowHeight * CGFloat(rows.count))
        for (index, view) in rowViews.enumerated() {
            view.frame = NSRect(x: 4, y: CGFloat(index) * rowHeight, width: max(0, contentWidth - 8), height: rowHeight)
        }
    }

    @objc private func close() { dismiss?() }
    @objc private func back() { goBack?() }
    @objc private func selectTab() { changeTab?(tabs.selectedSegment) }
    @objc private func selectRow(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag), rows[sender.tag].enabled,
              case .command(_, let perform) = rows[sender.tag].control else { return }
        perform()
    }
}

enum AppAppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    private static let key = "appAppearanceMode"

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色（白天）"
        case .dark: return "深色（夜晚）"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    static var current: AppAppearanceMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: key),
                  let mode = AppAppearanceMode(rawValue: raw) else { return .system }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            newValue.apply()
        }
    }

    static var isDark: Bool {
        switch current {
        case .light: return false
        case .dark: return true
        case .system:
            let app = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
            return app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    func apply() {
        let target = nsAppearance
        NSApp.appearance = target
        for window in NSApp.windows {
            window.appearance = target
        }
    }
}

enum GlassTransparency {
    private static let key = "glassTransparency"

    static var value: Double {
        get {
            guard let saved = UserDefaults.standard.object(forKey: key) as? Double,
                  (0...1).contains(saved) else { return 1 }
            return saved
        }
        set {
            guard (0...1).contains(newValue) else { return }
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }

    static func washOpacity(base: CGFloat, value: Double) -> CGFloat {
        1 - (1 - base) * (0.58 + 0.42 * CGFloat(value))
    }
}

@available(macOS 26.0, *)
private final class TintedGlassView: NSGlassEffectView {
    var tintStrength: CGFloat = 1
    var transparencyScale: CGFloat = 1
    var contrastFloor: CGFloat = 0
    var transparency = GlassTransparency.value

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    func updateTint() {
        let dark = AppAppearanceMode.isDark
        if style == .clear {
            let clearBase = min(contrastFloor, 0.08)
            let opacity = GlassTransparency.washOpacity(base: clearBase, value: transparency)
            tintColor = opacity > 0.004 ? NSColor(white: dark ? 0.10 : 0.98, alpha: opacity) : nil
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor(white: dark ? 1.0 : 0.0, alpha: dark ? 0.16 : 0.11).cgColor
        } else {
            let themedBase: CGFloat = dark ? max(0.54, contrastFloor + 0.46) : max(0.50, contrastFloor + 0.44)
            let opacity = GlassTransparency.washOpacity(base: themedBase, value: transparency)
            tintColor = NSColor(white: dark ? 0.11 : 0.98, alpha: opacity)
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor(white: dark ? 1.0 : 0.0, alpha: dark ? 0.22 : 0.16).cgColor
        }
    }
}

private final class TintedBlurView: NSVisualEffectView {
    let tint = NSView()
    var transparency = GlassTransparency.value
    var contrastFloor: CGFloat = 0

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    func updateTint() {
        let dark = AppAppearanceMode.isDark
        let isClear = material == .hudWindow
        if isClear {
            let clearBase = min(contrastFloor, 0.08)
            let opacity = GlassTransparency.washOpacity(base: clearBase, value: transparency)
            tint.layer?.backgroundColor = NSColor(white: dark ? 0.10 : 0.98, alpha: opacity).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor(white: dark ? 1.0 : 0.0, alpha: dark ? 0.16 : 0.11).cgColor
        } else {
            let themedBase: CGFloat = dark ? max(0.54, contrastFloor + 0.46) : max(0.50, contrastFloor + 0.44)
            let opacity = GlassTransparency.washOpacity(base: themedBase, value: transparency)
            tint.layer?.backgroundColor = NSColor(white: dark ? 0.11 : 0.98, alpha: opacity).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor(white: dark ? 1.0 : 0.0, alpha: dark ? 0.22 : 0.16).cgColor
        }
    }
}

func refreshGlassAppearance(_ view: NSView) {
    if #available(macOS 26.0, *), let glass = view as? TintedGlassView {
        glass.updateTint()
    } else if let blur = view as? TintedBlurView {
        blur.updateTint()
    }
}

func setGlassTransparency(_ view: NSView, value: Double) {
    if #available(macOS 26.0, *), let glass = view as? TintedGlassView {
        glass.transparency = value
        glass.updateTint()
    } else if let blur = view as? TintedBlurView {
        blur.transparency = value
        blur.updateTint()
    }
}

func makeCommandGlass(content: NSView, clear: Bool) -> NSView {
    makeGlass(content: content, radius: 16, clear: clear, textSurface: true, tintStrength: 0,
              interactiveEffect: false, contrastFloor: 0.07)
}

func makeGlass(content: NSView, radius: CGFloat, clear: Bool, textSurface: Bool = false,
               tintStrength: CGFloat = 1, transparencyScale: CGFloat = 1, interactiveEffect: Bool = true,
               contrastFloor: CGFloat = 0) -> NSView {
    content.autoresizingMask = [.width, .height]
    if #available(macOS 26.0, *) {
        let glass: NSGlassEffectView = textSurface ? TintedGlassView() : NSGlassEffectView()
        glass.wantsLayer = true
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        setGlassRadius(glass, radius: radius)
        glass.style = clear ? .clear : .regular
        glass.contentView = content
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) { glass.effectIsInteractive = textSurface && interactiveEffect }
        #endif
        if let tinted = glass as? TintedGlassView {
            tinted.tintStrength = tintStrength
            tinted.transparencyScale = transparencyScale
            tinted.contrastFloor = contrastFloor
            tinted.updateTint()
        }
        return glass
    }
    let blur = TintedBlurView()
    blur.material = clear ? .hudWindow : .popover
    blur.blendingMode = .behindWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerCurve = .continuous
    blur.layer?.cornerRadius = radius
    blur.layer?.masksToBounds = true
    blur.tint.frame = blur.bounds
    blur.tint.autoresizingMask = [.width, .height]
    blur.tint.wantsLayer = true
    blur.contrastFloor = contrastFloor
    blur.addSubview(blur.tint)
    blur.addSubview(content)
    blur.updateTint()
    return blur
}

final class FloatingGlassPanel: NSPanel {
    var onCancel: (() -> Void)?
    var onDraftSubmit: (() -> Void)?
    var onMusicQueuePress: ((NSPoint) -> Bool)?
    var onPreviewKey: ((NSEvent) -> Bool)?
    var filePanelMotion: AnchoredFilePanelMotion?
    var keyAllowed = true
    var allowsOffscreenFrame = false

    override var canBecomeKey: Bool { keyAllowed }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsOffscreenFrame ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        // Consume only the queue toggle before a glass/scroll subview starts
        // mouse tracking. Do not dispatch a second button action on release.
        if event.type == .leftMouseDown, onMusicQueuePress?(event.locationInWindow) == true { return }
        if event.type == .keyDown {
            if event.keyCode == 53, (firstResponder as? NSTextView)?.hasMarkedText() != true {
                cancelOperation(nil)
                return
            }
            if onPreviewKey?(event) == true { return }
            if let text = firstResponder as? NSTextView, !text.hasMarkedText(),
               (event.keyCode == 36 || event.keyCode == 76),
               event.modifierFlags.intersection([.shift, .option, .control]).isEmpty,
               let onDraftSubmit {
                onDraftSubmit()
                return
            }
            if let text = firstResponder as? NSTextView, handleEditingShortcut(event, text: text) { return }
        }
        super.sendEvent(event)
    }

    private func handleEditingShortcut(_ event: NSEvent, text: NSTextView) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if flags == [.command, .shift], key == "z" {
            text.undoManager?.redo()
            return true
        }
        guard flags == .command else { return false }
        switch key {
        case "v": text.paste(nil)
        case "c": text.copy(nil)
        case "x": text.cut(nil)
        case "a": text.selectAll(nil)
        case "z": text.undoManager?.undo()
        default: return false
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) { if let onCancel { onCancel() } else { close() } }
}

func setGlassRadius(_ view: NSView, radius: CGFloat) {
    if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
        if glass.cornerRadius != radius { glass.cornerRadius = radius }
    }
    // Keep the system layer outline in step with the glass radius as the rail grows.
    if let layer = view.layer, layer.cornerRadius != radius { layer.cornerRadius = radius }
}

func setGlassStyle(_ view: NSView, clear: Bool) {
    if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
        glass.style = clear ? .clear : .regular
        (glass as? TintedGlassView)?.updateTint()
    } else if let blur = view as? NSVisualEffectView {
        blur.material = clear ? .hudWindow : .popover
        (blur as? TintedBlurView)?.updateTint()
    }
}
