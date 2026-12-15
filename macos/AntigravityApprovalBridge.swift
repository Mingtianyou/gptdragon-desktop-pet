import AppKit
import ApplicationServices

// Reads live approval and multi-choice question controls from Antigravity's Accessibility tree,
// enriches them with transcript.jsonl pending tool context, and forwards one-click AXPress
// confirmations directly from Perch without stealing focus.
final class AntigravityApprovalBridge {
    static let submittedStatus = "已提交到 Antigravity"

    private struct Node {
        let element: AXUIElement
        let role: String
        let labels: [String]
        let url: URL?
        let enabled: Bool?
        let children: [Node]
    }

    private struct ChoiceControl {
        let label: String
        let element: AXUIElement
        let scopeDecision: String?
    }

    private struct Card {
        let window: AXUIElement
        let thread: String // "antigravity:<uuid>"
        let title: String
        let details: [String]
        let isQuestion: Bool
        let buttons: [String: AXUIElement] // "accept", "acceptForSession", "decline"
        let choiceButtons: [String: AXUIElement] // optionLabel -> AXUIElement
        let scopeChoices: [String: AXUIElement] // decision -> radio AXUIElement
        let submitButton: AXUIElement?
        let orderedOptions: [String]

        func describesSameRequest(as other: Card) -> Bool {
            CFEqual(window, other.window) && thread == other.thread && title == other.title &&
                isQuestion == other.isQuestion && Set(buttons.keys) == Set(other.buttons.keys) &&
                orderedOptions == other.orderedOptions
        }

        func matches(_ other: Card) -> Bool {
            describesSameRequest(as: other)
        }

        func review(id: String) -> LiveReview {
            if isQuestion, !orderedOptions.isEmpty {
                let prompt = details.first ?? title
                let items: [[String: Any]] = [[
                    "id": "ag-q-0",
                    "question": prompt,
                    "isOther": false,
                    "options": orderedOptions.map { ["label": $0, "description": ""] }
                ]]
                return LiveReview(
                    thread: thread,
                    owner: "Antigravity",
                    request: id,
                    requestKey: id,
                    method: LiveReview.antigravityQuestionMethod,
                    payload: ["applicationTitle": "Antigravity", "questions": items]
                )
            }
            var allowed: [String] = []
            for key in ["accept", "acceptForSession", "decline"] {
                if buttons[key] != nil || (submitButton != nil && scopeChoices[key] != nil) {
                    allowed.append(key)
                }
            }
            if allowed.isEmpty {
                return LiveReview(
                    thread: thread,
                    owner: "Antigravity",
                    request: id,
                    requestKey: id,
                    method: LiveReview.noticeMethod,
                    payload: [
                        "title": title,
                        "applicationTitle": "Antigravity",
                        "question": isQuestion,
                        "details": details
                    ]
                )
            }
            return LiveReview(
                thread: thread,
                owner: "Antigravity",
                request: id,
                requestKey: id,
                method: LiveReview.antigravityApprovalMethod,
                payload: [
                    "title": title,
                    "details": details,
                    "allowed": allowed,
                    "applicationTitle": "Antigravity"
                ]
            )
        }
    }

    private let queue = DispatchQueue(label: "Perch.antigravity-approval", qos: .utility)
    private var cards: [(id: String, card: Card)] = []
    private var reading = false
    private var target: pid_t?
    private var tasks: [CompanionTask] = []
    private var attempted: Card?
    private(set) var reviews: [LiveReview] = []
    private(set) var trusted = false
    private(set) var submitting = false
    private(set) var status = "等待 Antigravity 审批"
    private(set) var successRevision = 0
    var onChange: (() -> Void)?

    func update(process: NSRunningApplication?, tasks: [CompanionTask], active: Bool) {
        let pid = active ? process?.processIdentifier : nil
        let allowed = AXIsProcessTrusted()
        let changed = trusted != allowed || target != pid
        trusted = allowed
        target = pid
        self.tasks = tasks.filter { $0.agent == .antigravity }
        if changed {
            cards = []
            attempted = nil
            reviews = []
            status = "等待 Antigravity 审批"
            onChange?()
        }
        guard allowed, let pid, !reading, !submitting else { return }
        let attentionTasks = self.tasks.filter { $0.needsAttention }
        guard !attentionTasks.isEmpty || !cards.isEmpty else { return }
        let snapshotTasks = self.tasks
        reading = true
        queue.async { [weak self] in
            let nextCards = Self.scan(pid: pid, tasks: snapshotTasks)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                guard self.target == pid, self.trusted, !self.submitting else { return }
                self.publish(nextCards)
            }
        }
    }

    func canSubmit(_ review: LiveReview) -> Bool {
        guard !submitting, let card = cards.first(where: { $0.id == review.requestKey })?.card else { return false }
        return attempted?.matches(card) != true
    }

    func requiresHandoff(_ review: LiveReview) -> Bool {
        guard let attempted, let card = cards.first(where: { $0.id == review.requestKey })?.card else { return false }
        return attempted.matches(card)
    }

    func submitDecision(_ review: LiveReview, decision: String) {
        guard canSubmit(review), let pid = target, AXIsProcessTrusted(),
              let card = cards.first(where: { $0.id == review.requestKey })?.card else { return }
        let snapshotTasks = tasks
        submitting = true
        status = "正在提交到 Antigravity"
        onChange?()
        queue.async { [weak self] in
            let latest = Self.scan(pid: pid, tasks: snapshotTasks)
            guard let live = latest.first(where: { $0.describesSameRequest(as: card) }) else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.target == pid { self.attempted = card }
                    self.finish(pid: pid, status: "审批控件已更新，请在 Antigravity 核对", next: latest)
                }
                return
            }
            if let direct = live.buttons[decision], Self.canPress(direct) {
                let result = AXUIElementPerformAction(direct, kAXPressAction as CFString)
                self?.confirmAfterPress(pid: pid, card: card, primary: direct, tasks: snapshotTasks,
                                        acknowledged: result == .success || result == .cannotComplete, retry: true)
            } else if let radio = live.scopeChoices[decision], let submit = live.submitButton,
                      Self.canPress(radio), Self.canPress(submit) {
                let r1 = AXUIElementPerformAction(radio, kAXPressAction as CFString)
                self?.queue.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                    let r2 = AXUIElementPerformAction(submit, kAXPressAction as CFString)
                    let ok = (r1 == .success || r1 == .cannotComplete) && (r2 == .success || r2 == .cannotComplete)
                    self?.confirmAfterPress(pid: pid, card: card, primary: submit, tasks: snapshotTasks,
                                            acknowledged: ok, retry: true)
                }
            } else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.target == pid { self.attempted = card }
                    self.finish(pid: pid, status: "无法直接点击，请前往 Antigravity 处理", next: latest)
                }
            }
        }
    }

    func submitAnswer(_ review: LiveReview, option: String) {
        guard canSubmit(review), let pid = target, AXIsProcessTrusted(),
              let card = cards.first(where: { $0.id == review.requestKey })?.card else { return }
        let snapshotTasks = tasks
        submitting = true
        status = "正在提交到 Antigravity"
        onChange?()
        queue.async { [weak self] in
            let latest = Self.scan(pid: pid, tasks: snapshotTasks)
            guard let live = latest.first(where: { $0.describesSameRequest(as: card) }),
                  let choice = live.choiceButtons[option], Self.canPress(choice) else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.target == pid { self.attempted = card }
                    self.finish(pid: pid, status: "选项已更新，请在 Antigravity 核对", next: latest)
                }
                return
            }
            let r1 = AXUIElementPerformAction(choice, kAXPressAction as CFString)
            if let submit = live.submitButton, Self.canPress(submit) {
                self?.queue.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                    let r2 = AXUIElementPerformAction(submit, kAXPressAction as CFString)
                    let ok = (r1 == .success || r1 == .cannotComplete) && (r2 == .success || r2 == .cannotComplete)
                    self?.confirmAfterPress(pid: pid, card: card, primary: submit, tasks: snapshotTasks,
                                            acknowledged: ok, retry: true)
                }
            } else {
                self?.confirmAfterPress(pid: pid, card: card, primary: choice, tasks: snapshotTasks,
                                        acknowledged: r1 == .success || r1 == .cannotComplete, retry: true)
            }
        }
    }

    private func confirmAfterPress(pid: pid_t, card: Card, primary: AXUIElement, tasks: [CompanionTask],
                                   acknowledged: Bool, retry: Bool) {
        queue.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self else { return }
            let next = Self.scan(pid: pid, tasks: tasks)
            let removed = !next.contains(where: { $0.describesSameRequest(as: card) }) || Self.isInvalid(primary)
            if !removed && retry {
                self.confirmAfterPress(pid: pid, card: card, primary: primary, tasks: tasks,
                                       acknowledged: acknowledged, retry: false)
                return
            }
            DispatchQueue.main.async {
                guard self.target == pid else { self.finish(pid: pid, status: self.status, next: nil); return }
                if !removed { self.attempted = card }
                let msg = acknowledged && removed ? Self.submittedStatus : "未获确认 · 请在 Antigravity 查看"
                self.finish(pid: pid, status: msg, next: next)
            }
        }
    }

    private func finish(pid: pid_t, status: String, next: [Card]?) {
        submitting = false
        guard target == pid else { onChange?(); return }
        self.status = status
        if status == Self.submittedStatus { successRevision += 1 }
        if let next { publish(next, forceNotify: true) } else { onChange?() }
    }

    private func publish(_ next: [Card], forceNotify: Bool = false) {
        let previousKeys = reviews.map(\.key)
        if let attempted, !next.contains(where: attempted.matches) { self.attempted = nil }
        cards = next.map { card in
            (cards.first(where: { $0.card.matches(card) })?.id ?? UUID().uuidString, card)
        }
        reviews = cards.map { $0.card.review(id: $0.id) }
        if forceNotify || previousKeys != reviews.map(\.key) {
            onChange?()
        }
    }

    // MARK: - AX Scanning & Classification

    private static let nodeAttributes = [
        kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        kAXValueAttribute, kAXURLAttribute, kAXEnabledAttribute,
        kAXChildrenAttribute, "AXChildrenInNavigationOrder"
    ]

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
    }

    private static func isInvalid(_ button: AXUIElement) -> Bool {
        var role: CFTypeRef?
        return AXUIElementCopyAttributeValue(button, kAXRoleAttribute as CFString, &role) == .invalidUIElement
    }

    private static func canPress(_ button: AXUIElement) -> Bool {
        var actions: CFArray?
        return AXUIElementCopyActionNames(button, &actions) == .success &&
            (actions as? [String])?.contains(kAXPressAction) == true
    }

    private static func normalizeLabel(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: #"\s*(?:[（(][^()（）]{1,24}[）)]|[↵⏎⎋↩]|⌘[a-z])\s*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\d{1,2}[.、:]?\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: #"\s*,\s*"#, with: ",", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func classifyButton(_ raw: String) -> String? {
        let norm = normalizeLabel(raw)
        switch norm {
        case "deny", "reject", "decline", "拒绝", "拒絕", "不允许", "不允許":
            return "decline"
        case "always allow", "allow this session", "allow this conversation",
             "always allow in this conversation", "allow for this workspace",
             "始终允许", "允许此会话", "允许此对话", "本次会话允许", "在本会话中始终允许", "在此工作区中始终允许":
            return "acceptForSession"
        case "run", "run command", "allow", "allow once", "allow this time", "only allow this time",
             "approve", "approve request", "allow file access", "accept",
             "运行", "运行命令", "执行", "允许", "允许一次", "允许本次", "仅本次允许", "批准", "批准请求", "允许访问文件", "接受", "允許", "允許一次":
            return "accept"
        case "submit", "submit answers", "send answers", "提交", "提交答案", "发送答案", "提交回答", "送出":
            return "submit"
        case "skip", "skip question", "skip questions", "跳过", "跳過", "跳过问题":
            return "skip"
        default:
            return nil
        }
    }

    static func classifyScopeOption(_ raw: String) -> String? {
        var norm = normalizeLabel(raw)
        for prefix in ["yes,", "是,"] where norm.hasPrefix(prefix) {
            norm = String(norm.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if ["deny", "reject", "decline", "no", "拒绝", "不允许", "否"].contains(norm) { return "decline" }
        if norm.contains("always allow") || norm.contains("this conversation") || norm.contains("this session") ||
            norm.contains("this workspace") || norm.contains("始终允许") || norm.contains("本次会话") || norm.contains("此工作区") {
            return "acceptForSession"
        }
        if norm.contains("allow once") || norm.contains("allow this time") || norm.contains("only allow") ||
            norm.hasPrefix("allow ") || norm == "allow" || norm.contains("仅本次") || norm.contains("允许本次") ||
            norm.contains("允许一次") || norm.contains("允许运行") || norm.contains("允许访问") {
            return "accept"
        }
        return nil
    }

    private static func scan(pid: pid_t, tasks: [CompanionTask]) -> [Card] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        let tasksByKey = Dictionary(uniqueKeysWithValues: tasks.map { ($0.key.lowercased(), $0) })
        let attentionTasks = tasks.filter { $0.needsAttention }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65

        func read(_ element: AXUIElement, depth: Int, remaining: inout Int) -> Node? {
            guard remaining > 0, depth < 34, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            remaining -= 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, nodeAttributes as CFArray, [], &values) == .success,
                  let row = values as? [Any], row.count == nodeAttributes.count,
                  let role = row[0] as? String else { return nil }
            let labels = [row[1], row[2], row[3]].compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let url = row[4] as? URL ?? (row[4] as? String).flatMap { URL(string: $0) }
            let ordinary = row[6] as? [AXUIElement] ?? []
            let elements = ordinary.isEmpty ? (row[7] as? [AXUIElement] ?? []) : ordinary
            let children = elements.suffix(80).reversed().compactMap {
                read($0, depth: depth + 1, remaining: &remaining)
            }
            return Node(element: element, role: role, labels: labels, url: url,
                        enabled: row[5] as? Bool, children: children.reversed())
        }

        func webAreas(_ node: Node) -> [(Node, String?)] {
            if node.role == "AXWebArea" {
                let key = node.url.flatMap(BrowserReadings.antigravityConversationKey)
                return [(node, key)]
            }
            return node.children.flatMap(webAreas)
        }

        var found: [Card] = []
        var seenThreads = Set<String>()

        for window in windows.prefix(4) {
            var remaining = 560
            guard let root = read(window, depth: 0, remaining: &remaining) else { continue }
            for (area, key) in webAreas(root) {
                let matchedKey: String?
                if let key {
                    matchedKey = key
                } else if attentionTasks.count == 1 {
                    matchedKey = attentionTasks[0].key.lowercased()
                } else {
                    continue
                }
                guard let convKey = matchedKey else { continue }
                let threadID = CompanionAgent.antigravity.rawValue + ":" + convKey
                guard seenThreads.insert(threadID).inserted else { continue }
                let task = tasksByKey[convKey]

                var buttons: [String: AXUIElement] = [:]
                var submitButton: AXUIElement?
                var hasSkip = false
                var choices: [ChoiceControl] = []
                var textSnippets: [String] = []

                func gather(_ node: Node, insideChoice: Bool = false) {
                    if [kAXRadioButtonRole, kAXCheckBoxRole].contains(node.role), node.enabled != false {
                        let captionParts = node.labels + node.children.flatMap { $0.labels + $0.children.flatMap(\.labels) }
                        let caption = captionParts.first(where: { !$0.isEmpty && $0.count <= 140 }) ?? ""
                        if !caption.isEmpty, canPress(node.element) {
                            choices.append(ChoiceControl(label: caption, element: node.element,
                                                         scopeDecision: classifyScopeOption(caption)))
                        }
                        return
                    }
                    if [kAXButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole].contains(node.role), node.enabled != false {
                        let allLabels = node.labels + node.children.flatMap { $0.labels + $0.children.flatMap(\.labels) }
                        for label in allLabels where label.count <= 80 {
                            if let cls = classifyButton(label) {
                                if cls == "submit" {
                                    if submitButton == nil, canPress(node.element) { submitButton = node.element }
                                } else if cls == "skip" {
                                    hasSkip = true
                                } else if buttons[cls] == nil, canPress(node.element) {
                                    buttons[cls] = node.element
                                }
                                return
                            }
                        }
                    }
                    if !insideChoice, [kAXStaticTextRole, kAXHeadingRole, "AXCode"].contains(node.role) {
                        for label in node.labels where (2...320).contains(label.count) {
                            if classifyButton(label) == nil, textSnippets.last != label {
                                textSnippets.append(label)
                            }
                        }
                    }
                    for child in node.children {
                        gather(child, insideChoice: insideChoice)
                    }
                }
                gather(area)

                let prompt = task?.pendingPrompt ?? AntigravityReadings.liveTranscriptContext(conversationID: convKey).pendingPrompt

                // Case 1: Direct approval buttons (Run / Allow + Deny)
                if buttons["decline"] != nil, buttons["accept"] != nil || buttons["acceptForSession"] != nil {
                    let title = prompt?.title ?? "Antigravity 等待审批"
                    let axTail = Array(textSnippets.suffix(4))
                    let details = (prompt?.details.isEmpty == false ? prompt!.details : axTail)
                    found.append(Card(window: window, thread: threadID, title: title, details: details,
                                      isQuestion: false, buttons: buttons, choiceButtons: [:],
                                      scopeChoices: [:], submitButton: nil, orderedOptions: []))
                    continue
                }

                // Case 2: Radio-scope permission card (Allow once / Always allow / Deny + Submit)
                let scopeMap = Dictionary(choices.compactMap { c in c.scopeDecision.map { ($0, c.element) } },
                                          uniquingKeysWith: { first, _ in first })
                if submitButton != nil, !scopeMap.isEmpty,
                   scopeMap["accept"] != nil || scopeMap["acceptForSession"] != nil {
                    let title = prompt?.title ?? "Antigravity 请求权限"
                    let axTail = Array(textSnippets.suffix(4))
                    let details = (prompt?.details.isEmpty == false ? prompt!.details : axTail)
                    found.append(Card(window: window, thread: threadID, title: title, details: details,
                                      isQuestion: false, buttons: buttons, choiceButtons: [:],
                                      scopeChoices: scopeMap, submitButton: submitButton, orderedOptions: []))
                    continue
                }

                // Case 3: Multi-choice question card (ask_question)
                if !choices.isEmpty, (submitButton != nil || hasSkip || prompt?.kind == "question") {
                    var choiceButtons: [String: AXUIElement] = [:]
                    var ordered: [String] = []
                    for c in choices where choiceButtons[c.label] == nil {
                        choiceButtons[c.label] = c.element
                        ordered.append(c.label)
                    }
                    if ordered.count >= 2 {
                        let qTitle = prompt?.details.first ?? textSnippets.last ?? "Antigravity 需要你的回答"
                        found.append(Card(window: window, thread: threadID, title: "需要回答", details: [qTitle],
                                          isQuestion: true, buttons: [:], choiceButtons: choiceButtons,
                                          scopeChoices: [:], submitButton: submitButton, orderedOptions: ordered))
                    }
                }
            }
        }
        return found
    }
}
