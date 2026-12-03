import AppKit
import ApplicationServices

final class NativeApprovalBridge {
    static let enabled = Bundle.main.object(forInfoDictionaryKey: "GPTDragonNativeApprovalTrial") as? Bool == true
    static let submittedStatus = "已提交到 Codex"

    private struct Node {
        let element: AXUIElement
        let role: String
        let labels: [String]
        let url: URL?
        let enabled: Bool?
        let children: [Node]
        let complete: Bool
    }

    private struct Snapshot {
        var windowCount = 0
        var areaCount = 0
        var decisionButtons = 0
        var threads: Set<String> = []
        var requestedThreads: Set<String> = []
        var cards: [Card] = []

        var waitingStatus: String {
            if windowCount == 0 { return "后台审批测试 · 读不到 Codex 窗口" }
            if areaCount == 0 { return "后台审批测试 · 读不到窗口内的对话" }
            if threads.isEmpty { return "后台审批测试 · 暂未匹配到当前对话" }
            if !requestedThreads.isEmpty && threads.isDisjoint(with: requestedThreads) {
                return "后台审批测试 · 已发现等待请求，未匹配到它的窗口"
            }
            if decisionButtons > 0 { return "后台审批测试 · 找到按钮，暂未匹配到完整审批卡" }
            return "后台审批测试 · 等待可识别的审批"
        }
    }

    private struct Card {
        let element: AXUIElement
        let window: AXUIElement
        let thread: String
        let title: String
        let details: [String]
        let buttons: [String: AXUIElement]
        var question: LiveReviewNotice?

        func matches(_ other: Card) -> Bool {
            guard CFEqual(window, other.window), thread == other.thread, title == other.title, details == other.details,
                  question?.questionID == other.question?.questionID,
                  Set(buttons.keys) == Set(other.buttons.keys) else { return false }
            if buttons.isEmpty { return CFEqual(element, other.element) }
            return buttons.allSatisfy { key, button in other.buttons[key].map { CFEqual(button, $0) } == true }
        }

        func review(id: String) -> LiveReview {
            if let question, let key = question.questionID {
                let items: [[String: Any]] = [["id": key, "question": title, "isOther": false,
                    "options": question.options.map { ["label": $0, "description": ""] }]]
                return LiveReview(thread: thread, owner: "macOS", request: id, requestKey: id,
                                  method: LiveReview.nativeQuestionMethod,
                                  payload: ["turnId": question.turn, "messageId": question.call, "questions": items])
            }
            let allowed = ["accept", "acceptForSession", "decline"].filter { buttons[$0] != nil }
            return LiveReview(thread: thread, owner: "macOS", request: id, requestKey: id,
                              method: allowed.isEmpty ? LiveReview.noticeMethod : LiveReview.nativeApprovalMethod,
                              payload: ["title": title, "details": details, "allowed": allowed])
        }
    }

    private let queue = DispatchQueue(label: "GPTDragon.native-approval", qos: .utility)
    private var cards: [(id: String, card: Card)] = []
    private var reading = false
    private var target: pid_t?
    private var chats: [ChatActivity] = []
    private var aliases: [String: String] = [:]
    private var notices: [LiveReviewNotice] = []
    private var attempted: Card?
    private var questionSubmission: (card: Card, id: String, answer: String)?
    private var confirmedAnswers: [String: String] = [:]
    private(set) var reviews: [LiveReview] = []
    private(set) var trusted = false
    private var lastScan: (time: Date, threads: Set<String>)?

    func hasCurrentReviewState(for thread: String) -> Bool {
        guard let lastScan, trusted, !submitting, !reading else { return false }
        return lastScan.threads.contains(thread) && Date().timeIntervalSince(lastScan.time) < 6
    }
    private(set) var submitting = false
    private(set) var status = "等待桌面审批"
    private(set) var successRevision = 0
    var onChange: (() -> Void)?

    func update(process: NSRunningApplication?, chats: [ChatActivity], aliases: [String: String],
                notices: [LiveReviewNotice], confirmedAnswers: [String: String], active: Bool) {
        guard Self.enabled else { return }
        let pid = active ? process?.processIdentifier : nil
        let allowed = AXIsProcessTrusted()
        let changed = trusted != allowed || target != pid
        trusted = allowed
        target = pid
        self.chats = chats
        self.aliases = aliases
        self.notices = notices
        self.confirmedAnswers = confirmedAnswers
        if changed {
            lastScan = nil
            cards = []
            attempted = nil
            if questionSubmission != nil { submitting = false }
            questionSubmission = nil
            reviews = []
            status = "后台审批测试 · 等待 Codex 发起请求"
        }
        if changed { onChange?() }
        if let submission = questionSubmission, confirmedAnswers[submission.id] == submission.answer, let pid {
            questionSubmission = nil
            finish(pid: pid, status: Self.submittedStatus, next: cards.map(\.card).filter { !$0.matches(submission.card) })
        }
        guard allowed, let pid, !reading, !submitting,
              !notices.isEmpty || !cards.isEmpty || chats.contains(where: { $0.turn?.status == .inProgress }) else { return }
        reading = true
        queue.async { [weak self] in
            let next = Self.scan(pid: pid, chats: chats, aliases: aliases, notices: notices)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                guard self.target == pid, self.trusted, !self.submitting else { return }
                self.receive(next)
            }
        }
    }

    func canSubmit(_ review: LiveReview) -> Bool {
        guard !submitting, let card = cards.first(where: { $0.id == review.requestKey })?.card else { return false }
        return attempted?.matches(card) != true
    }

    func submit(_ review: LiveReview, decision: String) {
        guard canSubmit(review), let pid = target, AXIsProcessTrusted(),
              let card = cards.first(where: { $0.id == review.requestKey })?.card,
              let button = card.buttons[decision] else { return }
        let chats = self.chats, aliases = self.aliases, notices = self.notices
        submitting = true
        status = "正在提交到 Codex"
        onChange?()
        queue.async { [weak self] in
            let latest = Self.scan(pid: pid, chats: chats, aliases: aliases, notices: notices)
            let live = latest.cards.filter(card.matches)
            guard live.count == 1, let current = live.first?.buttons[decision], CFEqual(current, button),
                  Self.canPress(current) else {
                DispatchQueue.main.async {
                    self?.finish(pid: pid, status: "审批控件已更新，请核对后再试", next: latest.cards)
                }
                return
            }
            // Deliberately never activate the application, move the pointer, or send a keystroke.
            let result = AXUIElementPerformAction(current, kAXPressAction as CFString)
            guard let self else { return }
            guard result == .success || result == .cannotComplete else {
                DispatchQueue.main.async { [weak self] in
                    self?.finish(pid: pid, status: "提交未确认 · 请核对后重试", next: nil)
                }
                return
            }
            if let questionID = card.question?.questionID {
                DispatchQueue.main.async { self.confirmQuestion(pid: pid, card: card, id: questionID, answer: decision) }
                return
            }
            self.confirmPress(pid: pid, card: card, button: current, chats: chats, aliases: aliases,
                              notices: notices, acknowledged: result == .success, retry: true)
        }
    }

    private func confirmQuestion(pid: pid_t, card: Card, id: String, answer: String) {
        guard target == pid else { finish(pid: pid, status: status, next: nil); return }
        if confirmedAnswers[id] == answer {
            finish(pid: pid, status: Self.submittedStatus, next: cards.map(\.card).filter { !$0.matches(card) })
            return
        }
        questionSubmission = (card, id, answer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
            guard let self, let pending = self.questionSubmission, pending.id == id, self.target == pid else { return }
            self.questionSubmission = nil
            self.attempted = card
            self.finish(pid: pid, status: "答案未获确认 · 请在 Codex 查看", next: nil)
        }
    }

    private func confirmPress(pid: pid_t, card: Card, button: AXUIElement, chats: [ChatActivity],
                              aliases: [String: String], notices: [LiveReviewNotice], acknowledged: Bool, retry: Bool) {
        queue.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self else { return }
            let next = Self.scan(pid: pid, chats: chats, aliases: aliases, notices: notices)
            let removed = next.threads.contains(card.thread) && !next.cards.contains(where: card.matches) && Self.isInvalid(button)
            if !removed && retry {
                self.confirmPress(pid: pid, card: card, button: button, chats: chats, aliases: aliases,
                                  notices: notices, acknowledged: acknowledged, retry: false)
                return
            }
            DispatchQueue.main.async {
                guard self.target == pid else { self.finish(pid: pid, status: self.status, next: nil); return }
                if !removed { self.attempted = card }
                let status = acknowledged && removed ? Self.submittedStatus : "未获确认 · 请在 Codex 查看"
                self.finish(pid: pid, status: status,
                            next: next.threads.isEmpty ? nil : next.cards)
            }
        }
    }

    private func finish(pid: pid_t, status: String, next: [Card]?) {
        submitting = false
        guard target == pid else { onChange?(); return }
        self.status = status
        if status == Self.submittedStatus { successRevision += 1 }
        if let next { publish(next) }
        onChange?()
    }

    private func receive(_ next: Snapshot) {
        lastScan = (Date(), next.threads)
        let previousStatus = status
        let previous = reviews.map(\.key)
        publish(next.cards)
        if previous != reviews.map(\.key) || status.hasPrefix("后台审批测试") {
            if attempted == nil {
                status = reviews.isEmpty ? next.waitingStatus : "桌面审批试验"
            }
        }
        if previous != reviews.map(\.key) || previousStatus != status { onChange?() }
    }

    private func publish(_ next: [Card]) {
        if let attempted, !next.contains(where: attempted.matches) { self.attempted = nil }
        cards = next.map { card in
            (cards.first(where: { $0.card.matches(card) })?.id ?? UUID().uuidString, card)
        }
        reviews = cards.map { $0.card.review(id: $0.id) }
    }

    private static let nodeAttributes = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                         kAXValueAttribute, kAXURLAttribute, kAXEnabledAttribute, kAXChildrenAttribute,
                                         "AXChildrenInNavigationOrder"]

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

    private static func scan(pid: pid_t, chats: [ChatActivity], aliases: [String: String], notices: [LiveReviewNotice]) -> Snapshot {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return Snapshot() }
        let requestedThreads = Set(notices.map(\.thread))
        let targetTitles = Set(chats.filter { requestedThreads.contains($0.id) }.map(\.title))
        let focused = attribute(app, kAXFocusedWindowAttribute)
        func normalizeWindowTitle(_ title: String) -> String {
            for suffix in [" - ChatGPT", " – ChatGPT", " — ChatGPT", " - Codex", " – Codex", " — Codex"] where title.hasSuffix(suffix) {
                return String(title.dropLast(suffix.count))
            }
            return title
        }
        let candidates = windows.prefix(12).enumerated().map { index, window in
            let title = (attribute(window, kAXTitleAttribute) as? String).map(normalizeWindowTitle) ?? ""
            let priority = targetTitles.contains(title) ? 0 : (focused.map { CFEqual($0, window) } == true ? 1 : 2)
            return (index: index, element: window, priority: priority)
        }.sorted { ($0.priority, $0.index) < ($1.priority, $1.index) }
        func read(_ element: AXUIElement, depth: Int, deadline: TimeInterval, remaining: inout Int) -> Node? {
            guard remaining > 0, depth < 43, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            remaining -= 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, nodeAttributes as CFArray, [], &values) == .success,
                  let row = values as? [Any], row.count == nodeAttributes.count,
                  let role = row[0] as? String else { return nil }
            let labels = [row[1], row[2], row[3]].compactMap { $0 as? String }.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
            let url = row[4] as? URL ?? (row[4] as? String).flatMap { URL(string: $0) }
            let ordinary = row[6] as? [AXUIElement] ?? []
            let elements = ordinary.isEmpty ? (row[7] as? [AXUIElement] ?? []) : ordinary
            let children = elements.suffix(250).reversed().compactMap {
                read($0, depth: depth + 1, deadline: deadline, remaining: &remaining)
            }
            return Node(element: element, role: role, labels: labels, url: url,
                        enabled: row[5] as? Bool, children: children.reversed(),
                        complete: children.count == elements.count && children.allSatisfy(\.complete))
        }
        let ids = Set(chats.map(\.id))
        func webAreas(_ node: Node) -> [Node] {
            if node.role == "AXWebArea" { return [node] }
            return node.children.flatMap(webAreas)
        }
        func threadID(area: Node, window: Node) -> String? {
            for url in [area.url, window.url].compactMap({ $0 }) {
                guard let component = url.pathComponents.last else { continue }
                if ids.contains(component) { return component }
                let canonical = aliases.filter { $0.value == component && ids.contains($0.key) }
                if canonical.count == 1 { return canonical.first?.key }
            }
            // The primary window title can be used only when it identifies one known conversation.
            let title = normalizeWindowTitle(window.labels.first ?? "")
            let matches = chats.filter { !$0.title.isEmpty && $0.title == title }
            return matches.count == 1 ? matches.first?.id : nil
        }
        let knownTitles = Dictionary(grouping: chats, by: \.title)
        func sidebarNotices(in node: Node, window: AXUIElement) -> [Card] {
            if ["AXLink", kAXButtonRole, kAXRowRole, "AXListItem"].contains(node.role) {
                let labels = node.labels + node.children.prefix(6).flatMap {
                    $0.labels + $0.children.prefix(6).flatMap(\.labels)
                }
                if let title = sidebarApprovalTitle(labels: labels, knownTitles: knownTitles.keys),
                   let matches = knownTitles[title], matches.count == 1, let chat = matches.first {
                    return [Card(element: node.element, window: window, thread: chat.id,
                                 title: "Codex 有待审批请求", details: [], buttons: [:])]
                }
            }
            return node.children.flatMap { sidebarNotices(in: $0, window: window) }
        }
        func nativeQuestion(in area: Node, window: AXUIElement, notice: LiveReviewNotice) -> Card? {
            guard let title = notice.questions.first, notice.questionID != nil,
                  (2...8).contains(notice.options.count), Set(notice.options).count == notice.options.count else { return nil }
            let options = Set(notice.options)
            func locate(_ node: Node) -> (texts: [String], radios: [(String, AXUIElement)], cards: [Card], size: Int) {
                if node.role == kAXRadioButtonRole {
                    let option = node.enabled != false ? node.labels.first(where: options.contains) : nil
                    return ([], [(option ?? "", node.element)], [], 1)
                }
                let children = node.children.map(locate)
                let texts = (textRoles.contains(node.role) ? node.labels : []) + children.flatMap(\.texts)
                let radios = children.flatMap(\.radios)
                let size = children.reduce(1) { $0 + $1.size }
                var cards = children.flatMap(\.cards)
                if cards.isEmpty, node.complete, size <= 160, node.role != "AXWebArea", node.role != kAXWindowRole,
                   texts.contains(title), radios.count == options.count,
                   Set(radios.map(\.0)) == options, radios.allSatisfy({ canPress($0.1) }) {
                    cards.append(Card(element: node.element, window: window, thread: notice.thread, title: title, details: [],
                                      buttons: Dictionary(uniqueKeysWithValues: radios), question: notice))
                }
                return (texts, radios, cards, size)
            }
            let matches = locate(area).cards
            return matches.count == 1 ? matches.first : nil
        }
        var result = Snapshot(windowCount: windows.count, requestedThreads: requestedThreads)
        var badgeCards: [Card] = []
        let totalDeadline = ProcessInfo.processInfo.systemUptime + (requestedThreads.isEmpty ? 0.45 : 0.9)
        for candidate in candidates.prefix(requestedThreads.isEmpty ? 2 : 4) {
            let element = candidate.element
            let deadline = min(totalDeadline, ProcessInfo.processInfo.systemUptime + 0.35)
            var remaining = requestedThreads.isEmpty ? 450 : 780
            guard let window = read(element, depth: 0, deadline: deadline, remaining: &remaining) else { continue }
            if !knownTitles.isEmpty { badgeCards += sidebarNotices(in: window, window: element) }
            let areas = webAreas(window)
            result.areaCount += areas.count
            for area in areas.isEmpty ? [window] : areas {
                guard let thread = threadID(area: area, window: window) else { continue }
                result.threads.insert(thread)
                let firstCard = result.cards.count
                let remainder = collect(area, window: element, thread: thread, found: &result.cards)
                if !result.cards[firstCard...].contains(where: { !$0.buttons.isEmpty }) {
                    let matchingNotices = notices.filter { $0.thread == thread && $0.kind != .question }
                    let tokens = approvalTokens(in: area)
                    result.decisionButtons += tokens.filter { $0.choice != nil }.count
                    if let card = reconcile(tokens, thread: thread,
                                            notice: matchingNotices.count == 1 ? matchingNotices.first : nil,
                                            window: element) {
                        if card.buttons.isEmpty {
                            if !result.cards[firstCard...].contains(where: { $0.title == card.title }) {
                                result.cards.append(card)
                            }
                        } else {
                            result.cards.removeSubrange(firstCard...)
                            result.cards.append(card)
                        }
                    }
                } else {
                    result.decisionButtons += remainder.buttons.count + result.cards[firstCard...].reduce(0) { $0 + $1.buttons.count }
                }
                let questions = notices.filter { $0.thread == thread && $0.kind == .question && $0.questionID != nil }
                for question in questions where questions.filter({ $0.questions == question.questions && $0.options == question.options }).count == 1 {
                    if let card = nativeQuestion(in: area, window: element, notice: question) { result.cards.append(card) }
                }
            }
        }
        var spotted = Set(result.cards.filter { $0.question == nil }.map(\.thread))
        for card in badgeCards where spotted.insert(card.thread).inserted { result.cards.append(card) }
        return result
    }

    private struct Content {
        var text: [String] = []
        var buttons: [(String, AXUIElement)] = []
        var hasHiddenDetails = false
        var otherGrant = false
    }

    private struct Token {
        let label: String
        var button: AXUIElement? = nil
        var choice: String? { button == nil ? nil : decision(for: label) }
    }

    static func sidebarApprovalTitle<S: Sequence>(labels: [String], knownTitles: S) -> String? where S.Element == String {
        let badges = ["待审批", "等待审批", "Needs approval", "Pending approval", "Awaiting approval"]
        guard labels.contains(where: { label in badges.contains(where: label.contains) }) else { return nil }
        func normalize(_ label: String) -> String { label.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let normalized = Set(labels.map(normalize))
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,·:：()（）"))
        let candidates = knownTitles.filter { title in
            let expected = normalize(title)
            guard !expected.isEmpty else { return false }
            return badges.contains { badge in
                (normalized.contains(expected) && normalized.contains(badge)) ||
                    normalized.contains { label in
                        let clean = label.trimmingCharacters(in: separators)
                        guard clean.hasSuffix(badge) else { return false }
                        return clean.dropLast(badge.count).trimmingCharacters(in: separators) == expected
                    }
            }
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func buttonToken(in node: Node) -> Token? {
        guard [kAXButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole].contains(node.role), node.enabled != false else { return nil }
        let labels = node.labels + node.children.flatMap { $0.labels + $0.children.compactMap { $0.labels.first } }
        guard let label = labels.first(where: { decision(for: $0) != nil }) ?? labels.first else { return nil }
        if decision(for: label) != nil && node.enabled == nil && !canPress(node.element) { return nil }
        return Token(label: label, button: node.element)
    }

    private static let textRoles = [kAXStaticTextRole, kAXHeadingRole, "AXLink", "AXCode"]

    private static func textToken(in node: Node) -> String? {
        guard textRoles.contains(node.role) else { return nil }
        return node.labels.first
    }

    private static func approvalTokens(in node: Node) -> [Token] {
        if let token = buttonToken(in: node), token.choice != nil || detailExpanderLabels.contains(token.label) ||
            alwaysGrantLabels.contains(token.label) { return [token] }
        if let label = textToken(in: node) ?? buttonToken(in: node)?.label { return [Token(label: label)] }
        return node.children.flatMap(approvalTokens)
    }

    // Chromium may flatten the anonymous card container. A nearby heading and
    // one pair of decision buttons can still identify the pending approval.
    private static func reconcile(_ tokens: [Token], thread: String, notice: LiveReviewNotice?, window: AXUIElement) -> Card? {
        if let match = toolApprovalNotice(tokens.map { ($0.label, $0.button != nil) }),
           let deny = tokens[match.denyIndex].button {
            // The desktop may offer persistent and session grants. Only the
            // indication is mirrored here, with no forwarded button.
            return Card(element: deny, window: window, thread: thread, title: match.title, details: [], buttons: [:])
        }
        let decisions = tokens.indices.filter { tokens[$0].choice != nil }
        guard decisions.count == 2, let first = decisions.first, let last = decisions.last, last - first <= 8,
              let allowIndex = decisions.first(where: { tokens[$0].choice == "accept" }),
              let denyIndex = decisions.first(where: { tokens[$0].choice == "decline" }),
              let allow = tokens[allowIndex].button, let deny = tokens[denyIndex].button else { return nil }
        let before = tokens[max(0, first - 80) ..< first]
        let text = before.filter { $0.button == nil }.map(\.label)
        guard let heading = approvalHeading(in: text) else { return nil }
        let confirmedCategory: Bool
        switch notice?.kind {
        case .permissions: confirmedCategory = heading.category == .fileSystem || heading.category == .network
        case .command: confirmedCategory = heading.category == .command || heading.category == .network
        case .question, nil: confirmedCategory = false
        }
        let details = Array(text.dropFirst(heading.range.upperBound))
        let canSubmit = confirmedCategory && (!details.isEmpty || heading.category == .fileSystem) &&
            details.joined().count <= 3200 && details.allSatisfy { !$0.hasSuffix("…") && !$0.hasSuffix("...") } &&
            !before.contains { $0.button != nil && detailExpanderLabels.contains($0.label) }
        guard canSubmit || heading.category != .generic else { return nil }
        return Card(element: allow, window: window, thread: thread, title: heading.title,
                    details: canSubmit ? details : [], buttons: canSubmit ? ["accept": allow, "decline": deny] : [:])
    }

    static func toolApprovalNotice(_ tokens: [(label: String, button: Bool)]) -> (title: String, denyIndex: Int)? {
        var matches: [(title: String, denyIndex: Int)] = []
        for index in tokens.indices where tokens[index].button && decision(for: tokens[index].label) == "decline" {
            let start = max(0, index - 16)
            let end = min(tokens.count, index + 7)
            let nearby = tokens[start ..< end]
            guard nearby.filter({ $0.button && decision(for: $0.label) == "decline" }).count == 1,
                  nearby.contains(where: { $0.button &&
                      (["accept", "acceptForSession"].contains(decision(for: $0.label) ?? "") || alwaysGrantLabels.contains($0.label)) }) else { continue }
            let text = tokens[start ..< index].filter { !$0.button }.map(\.label)
            guard let heading = approvalHeading(in: text), heading.category == .tool else { continue }
            matches.append((heading.title, index))
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static let alwaysGrantLabels: Set<String> = ["Always allow", "始终允许", "总是允许"]
    private static let detailExpanderLabels: Set<String> = ["展开", "展开命令", "Expand", "Show more", "Expand command"]

    private static func collect(_ node: Node, window: AXUIElement, thread: String, found: inout [Card]) -> Content {
        var result = Content()
        if let token = buttonToken(in: node), let element = token.button {
            let label = token.label
            if let choice = token.choice { result.buttons.append((choice, element)) }
            result.otherGrant = ["Always allow", "Allow", "Accept", "始终允许", "总是允许", "允许", "接受", "同意"].contains(label)
            result.hasHiddenDetails = detailExpanderLabels.contains(label)
            if token.choice == nil, !result.otherGrant, !result.hasHiddenDetails { result.text.append(label) }
            return result
        } else if let label = textToken(in: node) {
            result.text.append(label)
            return result
        }
        for child in node.children {
            let content = collect(child, window: window, thread: thread, found: &found)
            result.hasHiddenDetails = result.hasHiddenDetails || content.hasHiddenDetails || content.text.count + result.text.count > 64
            result.otherGrant = result.otherGrant || content.otherGrant
            result.text.append(contentsOf: content.text.prefix(max(0, 64 - result.text.count)))
            result.buttons.append(contentsOf: content.buttons)
        }
        let kinds = result.buttons.map(\.0)
        guard [kAXGroupRole, "AXSection", "AXForm"].contains(node.role), node.complete, kinds.contains("decline"),
              kinds.contains("accept") || kinds.contains("acceptForSession") || result.otherGrant else { return result }
        let text = result.text.filter { decision(for: $0) == nil }
        guard let heading = approvalHeading(in: text) else { return result }
        let details = text.enumerated().compactMap { index, value in
            heading.range.contains(index) || Self.cardCategories.contains(value) ? nil : value
        }
        let canSubmit = heading.category.canSubmit && !result.hasHiddenDetails && Set(kinds).count == kinds.count &&
            (kinds.contains("accept") || kinds.contains("acceptForSession")) &&
            (!details.isEmpty || heading.category == .fileSystem) && (heading.title + details.joined()).count <= 8000 &&
            details.allSatisfy { !$0.hasSuffix("…") && !$0.hasSuffix("...") }
        found.append(Card(element: node.element, window: window, thread: thread, title: heading.title,
                          details: details, buttons: canSubmit ? Dictionary(uniqueKeysWithValues: result.buttons) : [:]))
        return Content()
    }

    static func decision(for label: String) -> String? {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = text.replacingOccurrences(of: #"(?:\s*(?i:Esc(?:ape)?|Return|Enter)|\s*[↵⏎⎋↩⌅])+$"#,
                                                   with: "", options: .regularExpression)
        switch normalized {
        case "Allow once", "允许一次": return "accept"
        case "Allow this conversation", "允许此对话", "允许本次对话": return "acceptForSession"
        case "Deny", "Decline", "拒绝": return "decline"
        default: return nil
        }
    }

    private static let cardCategories: Set<String> = ["权限", "终端", "Permission", "Permissions", "Terminal"]
    private enum ApprovalCategory {
        case fileSystem, command, network, fileChanges, tool, generic

        var canSubmit: Bool { self != .tool && self != .generic }
    }

    private struct Heading {
        let title: String
        let range: Range<Int>
        let category: ApprovalCategory
    }

    private static let fixedHeadings: [String: ApprovalCategory] = [
        "允许 ChatGPT 运行此命令？": .command, "Allow ChatGPT to run this command?": .command,
        "允许运行此命令？": .command, "Allow this command?": .command,
        "允许网络访问？": .network, "Allow network access?": .network,
        "是否允许网络访问？": .network, "Allow ChatGPT to connect to the internet?": .network,
        "允许 ChatGPT 修改文件？": .fileChanges, "Allow ChatGPT to edit these files?": .fileChanges
    ]

    private static let fileSystemHeadings = [
        #"^允许\s*(?:ChatGPT|Codex)\s*(?:查看|读取|读写|编辑|修改|写入|访问|打开)(?:\s*(?:并|和|及|、)\s*(?:查看|读取|编辑|修改|写入))?\s*[^？?]{1,7600}?(?:的内容)?\s*(?:吗)?\s*[？?]$"#,
        #"(?i)^allow\s+(?:ChatGPT|Codex)\s+to\s+(?:view|read|access|edit|modify|write(?:\s+to)?|open)(?:\s+and\s+(?:edit|read|modify|write(?:\s+to)?))?\s+[^?]{1,7600}\?$"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static let networkHeadings = [
        #"^允许\s*ChatGPT\s*连接到?\s*[^\n？?]{1,220}?\s*(?:吗)?\s*[？?]$"#,
        #"^Allow ChatGPT to connect to [^\n?]{1,220}\?$"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static let fileHeadings = [
        #"^允许\s*ChatGPT\s*(?:编辑|修改)(?:下列|以下|这些)文件\s*(?:吗)?\s*[？?]$"#,
        #"^Allow ChatGPT to edit the following files?\?$"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static let toolHeadings = [
        #"^允许\s*ChatGPT\s*使用\s*[^\n？?]{1,200}?\s*(?:吗)?\s*[？?]$"#,
        #"^Allow ChatGPT to use [^\n?]{1,200}\?$"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static func matches(_ label: String, patterns: [NSRegularExpression]) -> Bool {
        let range = NSRange(label.startIndex..., in: label)
        return patterns.contains { $0.firstMatch(in: label, range: range) != nil }
    }

    private static func category(for title: String) -> ApprovalCategory? {
        if let category = fixedHeadings[title] ?? fixedHeadings[title.replacingOccurrences(of: "?", with: "？")] {
            return category
        }
        if matches(title, patterns: networkHeadings) { return .network }
        if matches(title, patterns: fileHeadings) { return .fileChanges }
        if matches(title, patterns: fileSystemHeadings) {
            let lower = title.lowercased()
            guard !["http://", "https://"].contains(where: { lower.hasPrefix("allow chatgpt to access " + $0) }) else { return .network }
            let referencesContent = title.contains("的内容") || lower.contains("contents of")
            let explicitPath = title.contains("/") || lower.contains("file") || lower.contains("folder")
                || title.contains("文件") || title.contains("目录")
            if referencesContent || explicitPath || title.contains(".app") { return .fileSystem }
        }
        if matches(title, patterns: toolHeadings) { return .tool }
        return nil
    }

    static func isFileSystemApprovalHeading(_ fragments: [String]) -> Bool {
        approvalHeading(in: fragments)?.category == .fileSystem
    }

    private static func approvalHeading(in text: [String]) -> Heading? {
        var headings: [Heading] = []
        for start in text.indices {
            let startText = text[start].trimmingCharacters(in: .whitespacesAndNewlines)
            guard startText.hasPrefix("允许") || startText.hasPrefix("是否允许") || startText.hasPrefix("Allow") else { continue }
            var candidate = ""
            // Inline resource links, separators and trailing text are separate
            // accessibility nodes. Assemble the whole question before classifying it.
            for end in start ..< min(start + 48, text.count) {
                let fragment = text[end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if end > start && (cardCategories.contains(fragment) || fragment.hasPrefix("允许 ChatGPT ") ||
                                    fragment.hasPrefix("Allow ChatGPT to ")) { break }
                if !candidate.isEmpty { candidate += " " }
                candidate += fragment
                if candidate.count > 8000 { break }
                if fragment.hasSuffix("?") || fragment.hasSuffix("？") {
                    if let category = category(for: candidate) {
                        headings.append(Heading(title: candidate, range: start ..< end + 1, category: category))
                    }
                    break
                }
            }
        }
        if headings.count == 1 { return headings.first }
        guard headings.isEmpty else { return nil }
        let generic: Set<String> = ["请求权限", "Permission request", "Request permissions", "Request permission"]
        let candidates = text.indices.filter { generic.contains(text[$0]) }
        if candidates.count == 1, let index = candidates.first {
            return Heading(title: text[index], range: index ..< index + 1, category: .generic)
        }
        return nil
    }
}
