import AppKit
import ApplicationServices
import CoreFoundation
import Darwin
import SQLite3

enum QuotaProvider: String, CaseIterable {
    case codex, deepseek, antigravity, gemini

    var shortTitle: String {
        switch self {
        case .codex: return "Codex"
        case .deepseek: return "DeepSeek API"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        }
    }

    private static let rotation: [Self] = [.codex, .antigravity, .gemini, .deepseek]

    func nextEnabled(in enabled: Set<Self>) -> Self? {
        let start = Self.rotation.firstIndex(of: self) ?? 0
        let remaining = Self.rotation.dropFirst(start + 1) + Self.rotation.prefix(start + 1)
        return remaining.first(where: enabled.contains)
    }

    // The automatic overview is one stop after the last enabled single source.
    static func nextDisplay(single: Self?, enabled: Set<Self>, hasOverview: Bool) -> Self? {
        let sources = rotation.filter(enabled.contains)
        guard let single, let index = sources.firstIndex(of: single) else { return sources.first }
        if index + 1 < sources.count { return sources[index + 1] }
        return hasOverview ? nil : sources.first
    }

    static func displayed(preferred: Self, opened: Set<Self> = [], codexActive: Bool, agents: Set<CompanionAgent>,
                          enabled: Set<Self> = Set(allCases)) -> [Self] {
        let active = Set(agents.compactMap(\.quotaProvider))
            .union(codexActive ? [.codex] : []).intersection(enabled)
        let combined = opened.intersection(enabled).union(active)
        if combined.count > 1 { return allCases.filter(combined.contains) }
        if !active.isEmpty { return allCases.filter(active.contains) }
        if enabled.contains(preferred) { return [preferred] }
        return rotation.filter(enabled.contains).prefix(1).map { $0 }
    }

    var title: String {
        switch self {
        case .codex: return "Codex 额度"
        case .deepseek: return "DeepSeek 余额"
        case .antigravity: return "Antigravity 额度"
        case .gemini: return AppEdition.isPublic ? "Gemini 网页额度" : "Gemini App 额度"
        }
    }
}

enum CompanionAgent: String, CaseIterable {
    case antigravity, gemini, dsh

    var title: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        case .dsh: return "DeepSeek Harness"
        }
    }

    var quotaProvider: QuotaProvider? {
        switch self {
        case .antigravity: return .antigravity
        case .gemini: return .gemini
        case .dsh: return nil
        }
    }

    var symbol: String {
        switch self {
        case .antigravity: return "triangle.fill"
        case .gemini: return "sparkle"
        case .dsh: return "terminal"
        }
    }

    var accentColor: NSColor {
        switch self {
        case .antigravity: return .systemIndigo
        case .gemini: return .systemBlue
        case .dsh: return .systemTeal
        }
    }

    var icon: NSImage? {
        if self == .gemini { return Self.geminiIcon }
        let bundle: String = self == .antigravity ? AntigravityReadings.bundleID : DSHNativeReadings.bundleID
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return NSWorkspace.shared.icon(forFile: app.path)
        }
        return GlassMetrics.symbol(symbol, label: title)
    }

    private static let geminiIcon: NSImage? = {
        if let url = Bundle.main.url(forResource: "GeminiBrand", withExtension: "svg"),
           let image = NSImage(contentsOf: url) { return image }
        return GlassMetrics.symbol("sparkle", label: "Gemini")
    }()
}

struct CompanionPendingPrompt: Equatable {
    struct Option: Equatable {
        let label: String
        let detail: String
    }

    let kind: String // "command", "fileChange", "permission", "question"
    let title: String
    let details: [String]
    var questionID: String? = nil
    var options: [Option] = []
}

struct CompanionTask: Equatable {
    enum State: String { case thinking, working, waiting, approval, question, idle, completed }

    let agent: CompanionAgent
    let key: String
    let title: String
    let state: State
    var detail: String? = nil
    var pendingPrompt: CompanionPendingPrompt? = nil
    var url: URL? = nil
    var application: URL? = nil
    var completedAt: Date? = nil
    var deliveryFiles: [URL] = []
    var id: String { agent.rawValue + ":" + key }

    var isActive: Bool { state != .completed && state != .idle }

    static func newlyCompleted(_ observed: [Self], after previous: [Self], since lastScan: Date? = nil) -> [Self] {
        let active = Set(previous.filter(\.isActive).map(\.id))
        let stillActive = Set(observed.filter(\.isActive).map(\.id))
        var seen = Set<String>()
        return observed.filter { task in
            guard task.state == .completed, !stillActive.contains(task.id) else { return false }
            if task.agent == .gemini, task.key.hasPrefix("native:"), let prior = previous.first(where: { $0.id == task.id }),
               prior.title != "Gemini 对话", prior.title != task.title { return false }
            let justEnded = task.completedAt.flatMap { end in lastScan.map { end > $0 } } ?? false
            return (active.contains(task.id) || justEnded) && seen.insert(task.id).inserted
        }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    var needsAttention: Bool { [.waiting, .approval, .question].contains(state) }

    var phase: String {
        if let clean = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty,
           state == .working || state == .thinking {
            return agent.title + " · " + clean
        }
        let detail: String
        switch state {
        case .thinking: detail = "思考中"
        case .working: detail = "工作中"
        case .waiting: detail = "等待确认"
        case .approval: detail = "等待审批"
        case .question: detail = "等待回答"
        case .idle: detail = "待机"
        case .completed: detail = "任务完成"
        }
        return agent.title + " · " + detail
    }
}

struct AssistantQuota: Equatable {
    struct Window: Equatable {
        let group: String?
        let title: String
        let minutes: Int?
        let remaining: Int
        let reset: Date?
        var resetLabel: String? = nil
        var unlimited = false
    }

    let observed: Date
    let windows: [Window]

    var featured: [Window] {
        let name = windows.first(where: { $0.group?.localizedCaseInsensitiveContains("Gemini") == true })?.group
            ?? windows.first?.group
        return windows.filter { $0.group == name }
    }
}

enum AntigravityReadings {
    static let bundleID = "com.google.antigravity"
    static let database = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity/conversation_summaries.db")

    static func databaseModificationDate(database: URL = database) -> Date? {
        let wal = URL(fileURLWithPath: database.path + "-wal")
        let d1 = (try? database.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let d2 = (try? wal.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        switch (d1, d2) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    static func taskState(_ status: String, notFullyIdle: Bool = false) -> CompanionTask.State? {
        let prefix = "CASCADE_RUN_STATUS_"
        let upper = status.uppercased()
        switch upper.hasPrefix(prefix) ? String(upper.dropFirst(prefix.count)) : upper {
        case "RUNNING", "BUSY", "WAITING": return .working
        case "WAITING_FOR_USER", "WAITING_FOR_INPUT", "WAITING_FOR_USER_INPUT": return .waiting
        case "WAITING_FOR_APPROVAL", "WAITING_FOR_PERMISSION", "WAITING_FOR_USER_APPROVAL": return .approval
        case "WAITING_FOR_ANSWER", "WAITING_FOR_QUESTION": return .question
        case "IDLE" where notFullyIdle: return .working
        default: return nil
        }
    }

    private static func openReadOnly(_ database: URL, db: inout OpaquePointer?) -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: database.path) else { return false }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if files.fileExists(atPath: database.path + "-wal") || files.fileExists(atPath: database.path + "-shm") {
            return sqlite3_open_v2(database.path, &db, flags, nil) == SQLITE_OK
        }
        // After Antigravity checkpoints, SQLite can otherwise try to create WAL helpers in its directory.
        return sqlite3_open_v2(database.absoluteString + "?mode=ro&immutable=1", &db, flags | SQLITE_OPEN_URI, nil) == SQLITE_OK
    }

    static func reconcile(_ summaries: [CompanionTask], with visible: [CompanionTask]) -> [CompanionTask] {
        var tasks = summaries
        for observation in visible {
            guard let index = tasks.firstIndex(where: { $0.id == observation.id }) else {
                var enriched = observation
                if enriched.detail == nil || enriched.pendingPrompt == nil {
                    let live = liveTranscriptContext(conversationID: enriched.key)
                    if enriched.detail == nil { enriched.detail = live.focusDetail }
                    if enriched.needsAttention, enriched.pendingPrompt == nil { enriched.pendingPrompt = live.pendingPrompt }
                }
                tasks.append(enriched)
                continue
            }
            let summary = tasks[index]
            let specificReview = observation.state == .approval || observation.state == .question
            if specificReview {
                var merged = CompanionTask(agent: summary.agent, key: summary.key, title: summary.title,
                                           state: observation.state, detail: summary.detail ?? observation.detail,
                                           pendingPrompt: summary.pendingPrompt ?? observation.pendingPrompt,
                                           application: summary.application)
                if merged.pendingPrompt == nil {
                    merged.pendingPrompt = liveTranscriptContext(conversationID: summary.key).pendingPrompt
                }
                tasks[index] = merged
            }
        }
        return tasks
    }

    struct TranscriptContext {
        var focusDetail: String?
        var pendingPrompt: CompanionPendingPrompt?
    }

    static func liveTranscriptContext(conversationID: String) -> TranscriptContext {
        guard UUID(uuidString: conversationID) != nil else { return TranscriptContext() }
        let brain = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain/\(conversationID)/.system_generated/logs", isDirectory: true)
        let primary = brain.appendingPathComponent("transcript.jsonl")
        let fallback = brain.appendingPathComponent("transcript_full.jsonl")
        let url = FileManager.default.fileExists(atPath: primary.path) ? primary : fallback
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate,
              Date().timeIntervalSince(modified) < 45 * 60,
              let handle = try? FileHandle(forReadingFrom: url) else { return TranscriptContext() }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return TranscriptContext() }
        let bytes = min(end, 48 * 1024)
        do { try handle.seek(toOffset: end - bytes) } catch { return TranscriptContext() }
        guard let data = try? handle.read(upToCount: Int(bytes)), let newline = data.lastIndex(of: 10) else { return TranscriptContext() }
        let rows = data[...newline].split(separator: 10).dropFirst(end > bytes ? 1 : 0)

        func unwrapString(_ value: Any?) -> String? {
            guard let raw = value as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
               let decoded = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed]) as? String {
                return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return trimmed.isEmpty ? nil : trimmed
        }

        func unwrapJSON(_ value: Any?) -> Any? {
            if let arr = value as? [Any] { return arr }
            if let dict = value as? [String: Any] { return dict }
            guard let raw = value as? String else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(raw.utf8))
        }

        func cap(_ text: String, max len: Int = 34) -> String {
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard flat.count > len else { return flat }
            return String(flat.prefix(max(1, len - 1))) + "…"
        }

        func toolDetail(name: String, args: [String: Any]) -> String? {
            if let summary = unwrapString(args["toolSummary"]), !summary.isEmpty {
                return cap(summary, max: 32)
            }
            switch name {
            case "edit_file", "write_file":
                if let path = unwrapString(args["Path"]) ?? unwrapString(args["path"]) {
                    return "修改 · " + cap(URL(fileURLWithPath: path).lastPathComponent, max: 26)
                }
                return "修改文件"
            case "read_file":
                if let path = unwrapString(args["Path"]) ?? unwrapString(args["path"]) {
                    return "阅读 · " + cap(URL(fileURLWithPath: path).lastPathComponent, max: 26)
                }
                return "阅读代码"
            case "run_command":
                if let cmd = unwrapString(args["CommandLine"]),
                   let short = WorkStage.cleanDetail(kind: "commandExecution", raw: cmd) {
                    return "运行 · " + short
                }
                return "执行命令"
            case "search_web":
                if let q = unwrapString(args["query"]) { return "搜索 · " + cap(q, max: 26) }
                return "搜索网页"
            case "invoke_subagent":
                if let role = unwrapString(args["Role"]) { return "子任务 · " + cap(role, max: 24) }
                return "运行子代理"
            case "ask_question":
                return "等待你的选择"
            case "mcp_agy-fast_fast_apply_edits":
                return "批量修改代码"
            case "mcp_agy-fast_fast_run_checks":
                return "运行编译与检查"
            case "mcp_agy-fast_fast_batch_search":
                return "检索代码库"
            case "mcp_agy-fast_fast_read_slices", "mcp_agy-fast_fast_quick_outline":
                return "阅读代码结构"
            default:
                return nil
            }
        }

        func pendingFromTool(name: String, args: [String: Any]) -> CompanionPendingPrompt? {
            switch name {
            case "run_command":
                var details: [String] = []
                if let cmd = unwrapString(args["CommandLine"]), !cmd.isEmpty { details.append(String(cmd.prefix(600))) }
                if let summary = unwrapString(args["toolSummary"]), !summary.isEmpty { details.append(summary) }
                guard !details.isEmpty else { return nil }
                return CompanionPendingPrompt(kind: "command", title: "允许 Antigravity 运行此命令？", details: details)
            case "ask_question":
                guard let qs = unwrapJSON(args["questions"]) as? [[String: Any]], let first = qs.first,
                      let qText = first["question"] as? String, !qText.isEmpty else { return nil }
                let rawOpts = first["options"] as? [String] ?? []
                let opts = rawOpts.prefix(10).map { CompanionPendingPrompt.Option(label: $0, detail: "") }
                return CompanionPendingPrompt(kind: "question", title: "需要回答", details: [String(qText.prefix(600))],
                                              questionID: "ag-q-0", options: opts)
            case "edit_file", "write_file":
                guard let path = unwrapString(args["Path"]) ?? unwrapString(args["path"]), !path.isEmpty else { return nil }
                return CompanionPendingPrompt(kind: "fileChange", title: "允许 Antigravity 修改文件？", details: [path])
            case "ask_custom_permission":
                guard let grant = unwrapString(args["Grant"]), !grant.isEmpty else { return nil }
                return CompanionPendingPrompt(kind: "permission", title: "Antigravity 请求授权", details: [String(grant.prefix(400))])
            default:
                return nil
            }
        }

        var focusDetail: String?
        var stepDetail: String?
        var latestToolDetail: String?
        var pendingPrompt: CompanionPendingPrompt?
        var checkedLatestPlanner = false

        for row in rows.reversed() {
            guard row.count <= 96 * 1024,
                  let obj = (try? JSONSerialization.jsonObject(with: Data(row))) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            if type == "USER_INPUT" { break }
            guard type == "PLANNER_RESPONSE", let calls = obj["tool_calls"] as? [[String: Any]] else { continue }
            for call in calls.reversed() {
                guard let name = call["name"] as? String else { continue }
                let args = call["args"] as? [String: Any] ?? [:]
                if focusDetail == nil, name == "update_focus", let f = unwrapString(args["focus"]), !f.isEmpty {
                    focusDetail = cap(f, max: 34)
                }
                if stepDetail == nil, name == "update_steps", let steps = unwrapJSON(args["steps"]) as? [[String: Any]] {
                    if let active = steps.first(where: { ($0["status"] as? String) == "in_progress" }),
                       let title = active["title"] as? String, !title.isEmpty {
                        stepDetail = cap(title, max: 34)
                    }
                }
                if latestToolDetail == nil, name != "update_focus", name != "update_steps" {
                    latestToolDetail = toolDetail(name: name, args: args)
                }
                if !checkedLatestPlanner, pendingPrompt == nil {
                    pendingPrompt = pendingFromTool(name: name, args: args)
                }
            }
            checkedLatestPlanner = true
            if focusDetail != nil && pendingPrompt != nil { break }
        }
        return TranscriptContext(focusDetail: focusDetail ?? stepDetail ?? latestToolDetail, pendingPrompt: pendingPrompt)
    }

    // Read only the native pending interaction envelope. An ordinary WAITING
    // step, a stale interaction or conversation text cannot indicate consent.
    static func pendingInteraction(in summary: Data, after lastInput: Int32) -> CompanionTask.State? {
        var fields = ProtobufFields(summary)
        var hasQuestion = false
        // CascadeTrajectorySummary.waiting_steps contains indexed Step messages.
        while let field = fields.next() {
            guard field.id == 8, let bytes = field.bytes else { continue }
            var indexed = ProtobufFields(bytes)
            var step: Data?
            var index: UInt64 = 0
            while let part = indexed.next() {
                if part.id == 1 { step = part.bytes }
                if part.id == 2, let number = part.number { index = number }
            }
            guard let step, lastInput < 0 || index > UInt64(lastInput) else { continue }
            var stepFields = ProtobufFields(step)
            var request: Data?
            var status: UInt64?
            while let part = stepFields.next() {
                if part.id == 4 { status = part.number }
                if part.id == 56 { request = part.bytes }
            }
            guard status == 9, let request else { continue }
            var interaction = ProtobufFields(request)
            while let action = interaction.next() {
                guard action.bytes != nil else { continue }
                switch action.id {
                case 2...5, 7...9, 13...15, 17...19, 21, 23: return .approval
                case 20, 22: hasQuestion = true
                default: break
                }
            }
        }
        return hasQuestion ? .question : nil
    }

    static func tasks(database: URL = database, application: URL?, launchedAt: Date?, includeCompletions: Bool = false) -> [CompanionTask] {
        var db: OpaquePointer?
        guard openReadOnly(database, db: &db) else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 125)
        guard sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF;", nil, nil, nil) == SQLITE_OK else { return [] }
        let metadata = "COALESCE(not_fully_idle, 0), COALESCE(step_count, 0), COALESCE(last_user_input_step_index, -1)"
        let sql = """
        SELECT conversation_id, title, status, \(metadata), (julianday(last_modified_time) - 2440587.5) * 86400,
               CASE WHEN length(raw_summary) BETWEEN 1 AND 65536 THEN raw_summary END
        FROM conversation_summaries
        WHERE COALESCE(parent_conversation_id, '') = '' AND killed = 0
          AND julianday(last_modified_time) >= julianday(?)
        ORDER BY CASE WHEN upper(status) IN ('IDLE','CASCADE_RUN_STATUS_IDLE','COMPLETED','CASCADE_RUN_STATUS_COMPLETED')
                      THEN 1 ELSE 0 END, last_modified_time DESC LIMIT 40
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            let legacy = sql.replacingOccurrences(of: metadata, with: "0, 0, -1")
                .replacingOccurrences(of: "CASE WHEN length(raw_summary) BETWEEN 1 AND 65536 THEN raw_summary END", with: "NULL")
            guard sqlite3_prepare_v2(db, legacy, -1, &stmt, nil) == SQLITE_OK else { return [] }
        }
        guard let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        // Ignore summaries from earlier app sessions. A pending approval can outlive the activity window.
        let recent = Date().addingTimeInterval(-45 * 60)
        let cutoff = launchedAt?.addingTimeInterval(-3) ?? recent
        sqlite3_bind_text(stmt, 1, ISO8601DateFormatter().string(from: cutoff), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        func string(_ column: Int32) -> String {
            sqlite3_column_text(stmt, column).map { String(cString: $0) } ?? ""
        }
        var tasks: [CompanionTask] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let key = string(0).lowercased()
            guard UUID(uuidString: key) != nil else { continue }
            let status = string(2).uppercased()
            let unfinished = sqlite3_column_int(stmt, 3) != 0
            let lastInput = sqlite3_column_int(stmt, 5)
            let modified = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
            let state: CompanionTask.State
            let active = taskState(status, notFullyIdle: unfinished)
            if active != .approval, active != .question,
               let blob = sqlite3_column_blob(stmt, 7),
               let pending = pendingInteraction(in: Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 7))), after: lastInput) {
                state = pending
            } else if let active {
                state = active
            } else {
                guard includeCompletions, !unfinished,
                      ["IDLE", "CASCADE_RUN_STATUS_IDLE", "COMPLETED", "CASCADE_RUN_STATUS_COMPLETED"].contains(status),
                      sqlite3_column_int(stmt, 4) > lastInput + 1 else { continue }
                state = .completed
            }
            if (state == .working || state == .completed) && modified < recent { continue }
            let title = string(1)
            let end = state == .completed ? modified : nil
            let live = state != .completed ? liveTranscriptContext(conversationID: key) : TranscriptContext()
            tasks.append(CompanionTask(agent: .antigravity, key: key,
                                       title: title.isEmpty ? "Antigravity 任务" : String(title.prefix(180)),
                                       state: state,
                                       detail: live.focusDetail,
                                       pendingPrompt: (state == .approval || state == .question || state == .waiting) ? live.pendingPrompt : nil,
                                       application: application, completedAt: end))
        }
        return tasks
    }

    static func recentConversations(database: URL = database, application: URL?, limit: Int = 8) -> [CompanionTask] {
        var db: OpaquePointer?
        guard openReadOnly(database, db: &db) else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)
        guard sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF;", nil, nil, nil) == SQLITE_OK else { return [] }
        let sql = """
        SELECT conversation_id, title, (julianday(last_modified_time) - 2440587.5) * 86400
        FROM conversation_summaries
        WHERE COALESCE(parent_conversation_id, '') = '' AND killed = 0
        ORDER BY last_modified_time DESC LIMIT ?1
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var results: [CompanionTask] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let key = sqlite3_column_text(stmt, 0).map { String(cString: $0).lowercased() } ?? ""
            guard UUID(uuidString: key) != nil else { continue }
            let rawTitle = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let modified = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            results.append(CompanionTask(
                agent: .antigravity, key: key,
                title: rawTitle.isEmpty ? "Antigravity 对话" : String(rawTitle.prefix(180)),
                state: .completed, application: application, completedAt: modified
            ))
        }
        return results
    }

    static func recentDeliveryFiles(database: URL = database, limit: Int = 8) -> [RecentChatFiles] {
        let conversations = recentConversations(database: database, application: nil, limit: max(limit * 2, 12))
        var groups: [RecentChatFiles] = []
        for task in conversations where groups.count < limit {
            let files = deliveryFiles(conversationID: task.key, limit: 6)
            if !files.isEmpty {
                groups.append(RecentChatFiles(id: task.id, title: task.title, files: files,
                                              agent: CompanionAgent.antigravity.rawValue))
            }
        }
        return groups
    }

    static func deliveryFiles(conversationID: String, limit: Int = 6) -> [URL] {
        guard UUID(uuidString: conversationID) != nil else { return [] }
        let logs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain/\(conversationID)/.system_generated/logs", isDirectory: true)
        let compact = logs.appendingPathComponent("transcript.jsonl")
        let full = logs.appendingPathComponent("transcript_full.jsonl")
        let entries = readTranscriptTail(compact)
        guard !entries.isEmpty else { return [] }
        let start = entries.lastIndex(where: { ($0["type"] as? String) == "USER_INPUT" || ($0["source"] as? String) == "USER" })
            .map { $0 + 1 } ?? 0
        let turn = entries[start...]
        guard !turn.isEmpty else { return [] }
        let acceptable: (URL) -> Bool = { url in
            let path = url.path
            return !path.contains("/.system_generated/") && !path.contains("/.agents/collab/")
        }
        var files: [URL] = []
        let finalStep = turn.last { ($0["type"] as? String) == "PLANNER_RESPONSE" && (($0["tool_calls"] as? [[String: Any]])?.isEmpty ?? true) }
            ?? turn.last { ($0["type"] as? String) == "PLANNER_RESPONSE" && ($0["content"] as? String)?.isEmpty == false }
        if let finalStep {
            var content = finalStep["content"] as? String ?? ""
            if let truncated = finalStep["truncated_fields"] as? [String], truncated.contains("content"),
               let stepIndex = (finalStep["step_index"] as? NSNumber)?.intValue,
               let fullEntry = readTranscriptTail(full, maxBytes: 524_288).last(where: { ($0["step_index"] as? NSNumber)?.intValue == stepIndex }),
               let fullContent = fullEntry["content"] as? String {
                content = fullContent
            }
            if !content.isEmpty {
                DeliveryFiles.appendLinks(in: content, to: &files, limit: limit, accepting: acceptable)
            }
        }
        for step in turn where files.count < limit {
            guard isPlannerResponse(step), let calls = step["tool_calls"] as? [[String: Any]] else { continue }
            for call in calls where files.count < limit {
                guard (call["name"] as? String) == "write_file",
                      let args = call["args"] as? [String: Any],
                      let rawPath = args["Path"] as? String else { continue }
                let cleaned = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                let meta = args["ArtifactMetadata"] as? String ?? ""
                let userFacing = meta.contains("\"UserFacing\":true") || meta.contains("\"UserFacing\": true")
                guard let url = DeliveryFiles.localFile(cleaned), acceptable(url),
                      (userFacing || !url.path.contains("/.gemini/antigravity/brain/")),
                      !files.contains(url) else { continue }
                files.append(url)
            }
        }
        return files
    }

    private static func isPlannerResponse(_ entry: [String: Any]) -> Bool {
        (entry["type"] as? String) == "PLANNER_RESPONSE"
    }

    private static func readTranscriptTail(_ url: URL, maxBytes: Int = 262_144) -> [[String: Any]] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return [] }
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return [] }
        var lines = text.split(whereSeparator: \.isNewline)
        if offset > 0 && !lines.isEmpty { lines.removeFirst() }
        return lines.compactMap { line in
            guard let raw = line.data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        }
    }

    static func quota(_ response: [String: Any], at now: Date = Date()) -> AssistantQuota? {
        let payload = (response["response"] as? [String: Any]) ?? response
        let quota = (payload["quotaSummary"] as? [String: Any]) ??
                    (payload["summary"] as? [String: Any]) ?? payload
        var windows: [AssistantQuota.Window] = []
        for group in (quota["groups"] as? [[String: Any]] ?? []).prefix(8) {
            let name = String((group["displayName"] as? String ?? "模型").prefix(60))
            for bucket in (group["buckets"] as? [[String: Any]] ?? []).prefix(12) {
                let remaining = bucket["remaining"] as? [String: Any] ?? [:]
                let unlimited = (bucket["unlimited"] as? Bool == true || remaining["unlimited"] as? Bool == true ||
                                 (remaining["case"] as? String)?.lowercased() == "unlimited")
                let wrapped = remaining["value"] as? [String: Any]
                let value = remaining["remainingFraction"] ?? bucket["remainingFraction"] ?? wrapped?["remainingFraction"] ?? remaining["value"]
                guard let fraction = unlimited ? 0 : fraction(value) else { continue }
                let id = (bucket["bucketId"] as? String ?? "").lowercased()
                let display = bucket["displayName"] as? String ?? "模型额度"
                let periodText = id + " " + display.lowercased()
                let minutes: Int?
                if ["5h", "5-hour", "5 hour", "5 小时", "session"].contains(where: periodText.contains) { minutes = 300 }
                else if ["weekly", "7d", "每周", "本周", "周额度"].contains(where: periodText.contains) { minutes = 10080 }
                else { minutes = nil }
                let title = minutes == 300 ? "5 小时" : minutes == 10080 ? "每周" : String(display.prefix(45))
                let reset = parseDate(remaining["resetTime"] ?? remaining["resetsAt"] ?? remaining["resetAt"] ??
                    bucket["resetTime"] ?? bucket["resetsAt"] ?? bucket["resetAt"])
                let description = (bucket["description"] as? String).flatMap { text -> String? in
                    let lower = text.lowercased()
                    return text.count <= 140 && (lower.contains("reset") || lower.contains("重置")) ? text : nil
                }
                windows.append(.init(group: name, title: title, minutes: minutes, remaining: fraction, reset: reset,
                                     resetLabel: description, unlimited: unlimited))
            }
        }
        let status = (payload["userStatus"] as? [String: Any]) ?? payload
        let models = (status["cascadeModelConfigData"] as? [String: Any]) ?? status
        if windows.isEmpty, let entries = models["clientModelConfigs"] as? [[String: Any]] {
            for model in entries.prefix(30) {
                guard let label = model["label"] as? String, !label.isEmpty,
                      let usage = model["quotaInfo"] as? [String: Any],
                      let remaining = fraction(usage["remainingFraction"]) else { continue }
                let group = label.localizedCaseInsensitiveContains("Gemini") ? "Gemini 模型" : "其他模型"
                windows.append(.init(group: group, title: String(label.prefix(45)), minutes: nil,
                                     remaining: remaining, reset: parseDate(usage["resetTime"])))
            }
        }
        return windows.isEmpty ? nil : AssistantQuota(observed: now, windows: windows)
    }

    private static func fraction(_ data: Any?) -> Int? {
        let value: Double?
        if let number = data as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { value = number.doubleValue }
        else { value = (data as? String).flatMap(Double.init) }
        guard let value, (0...1).contains(value) else { return nil }
        return Int((value * 100).rounded())
    }

    private static func parseDate(_ data: Any?) -> Date? {
        if let fields = data as? [String: Any] { return parseDate(fields["seconds"]) }
        if let epoch = (data as? NSNumber)?.doubleValue ?? (data as? String).flatMap(Double.init),
           (1_500_000_000...9_000_000_000).contains(epoch) { return Date(timeIntervalSince1970: epoch) }
        if let text = data as? String {
            let parser = ISO8601DateFormatter()
            if let date = parser.date(from: text) { return date }
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return parser.date(from: text)
        }
        return nil
    }
}

final class AntigravityQuotaConnection: NSObject, URLSessionTaskDelegate {
    private struct Endpoint {
        let pid: Int32
        let port: UInt16
        let token: String
        let scheme: String
    }

    private struct HubDescriptor: Decodable {
        let pid: pid_t
        let csrfToken: String
        let httpsPort: UInt16?
        let httpPort: UInt16?

        static func read(from file: URL) -> Self? {
            // Current desktop builds publish a local session descriptor instead
            // of placing the CSRF token on the process command line.
            let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var metadata = stat()
            guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
                  metadata.st_uid == getuid(), metadata.st_mode & 0o022 == 0,
                  (1...4096).contains(metadata.st_size),
                  let data = try? handle.read(upToCount: 4097), data.count <= 4096,
                  let descriptor = try? JSONDecoder().decode(Self.self, from: data),
                  descriptor.pid > 1, validToken(descriptor.csrfToken) != nil else { return nil }
            return descriptor
        }
    }

    private let worker = DispatchQueue(label: "perch.antigravity.quota", qos: .utility)
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func read(application: URL, pid: pid_t, explicit: Bool, done: @escaping (AssistantQuota?) -> Void) {
        worker.async {
            let hosts = Self.endpoints(in: application, pid: pid)
            let session = self.session
            Task {
                for host in hosts {
                    guard Self.listens(host) else { continue }
                    for method in ["RetrieveUserQuotaSummary", "GetUserStatus", "GetCommandModelConfigs"] {
                        if let response = await self.request(method, endpoint: host, session: session, explicit: explicit),
                           let quota = AntigravityReadings.quota(response) { done(quota); return }
                    }
                }
                done(nil)
            }
        }
    }

    private func request(_ method: String, endpoint: Endpoint, session: URLSession, explicit: Bool) async -> [String: Any]? {
        guard let url = URL(string: "\(endpoint.scheme)://127.0.0.1:\(endpoint.port)/exa.language_server_pb.LanguageServerService/\(method)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let payload: [String: Any] = method == "RetrieveUserQuotaSummary" ? ["forceRefresh": explicit] : [:]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(endpoint.token, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 1_048_576 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // This dedicated session only requests process-owned loopback sockets
        // and rejects all redirections. Those sockets may use self-issued TLS.
        if challenge.protectionSpace.host == "127.0.0.1",
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else { completionHandler(.performDefaultHandling, nil) }
    }

    private static func validToken(_ value: String?) -> String? {
        guard let value, value.range(of: #"\A[A-Za-z0-9_+./=-]{8,256}\z"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func executable(of pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : nil
    }

    private static func hubEndpoints(matching contains: (String) -> Bool) -> [Endpoint] {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/daemon", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let descriptors = files.filter { $0.lastPathComponent.range(of: #"^hub_[0-9]{1,5}\.json$"#, options: .regularExpression) != nil }
        return descriptors.prefix(12).flatMap { file -> [Endpoint] in
            guard let hub = HubDescriptor.read(from: file),
                  let path = executable(of: hub.pid), contains(path),
                  let namedPort = UInt16(file.deletingPathExtension().lastPathComponent.dropFirst(4)),
                  namedPort == hub.httpsPort || namedPort == hub.httpPort else { return [] }
            let activePorts = ports(of: hub.pid)
            return [("https", hub.httpsPort), ("http", hub.httpPort)].compactMap { scheme, port in
                guard let port, activePorts.contains(port) else { return nil }
                return Endpoint(pid: hub.pid, port: port, token: hub.csrfToken, scheme: scheme)
            }
        }
    }

    private static func endpoints(in app: URL, pid: pid_t) -> [Endpoint] {
        let resources = app.standardizedFileURL.resolvingSymlinksInPath().path + "/Contents/Resources/"
        let names = ["language_server", "language_server_macos_arm", "language_server_macos_arm64", "language_server_macos_x64"]
        func matches(_ executable: String) -> Bool {
            guard executable.hasPrefix(resources),
                  let name = executable.split(separator: "/").last else { return false }
            return names.contains(String(name))
        }

        let registered = hubEndpoints(matching: matches)
        if !registered.isEmpty { return Array(registered.prefix(6)) }

        var descendants = [pid]
        for _ in 0..<3 {
            let children = descendants.suffix(48).flatMap(childPIDs)
            let knownPIDs = Set(descendants)
            descendants += children.filter { !knownPIDs.contains($0) }.prefix(128)
        }
        var candidates = descendants.compactMap { child -> (pid_t, [String])? in
            guard let path = executable(of: child), matches(path) else { return nil }
            return arguments(of: child).map { (child, $0) }
        }
        if candidates.isEmpty, let rows = output("/bin/ps", ["-axww", "-o", "uid=,pid=,command="]) {
            candidates = rows.split(separator: "\n").compactMap { row in
                let fields = row.split(maxSplits: 2, whereSeparator: \.isWhitespace)
                guard fields.count == 3, UInt32(fields[0]) == getuid(), let child = pid_t(fields[1]),
                      let flags = fields[2].range(of: " --"), matches(String(fields[2][..<flags.lowerBound])) else { return nil }
                return (child, fields[2][flags.lowerBound...].split(whereSeparator: \.isWhitespace).map(String.init))
            }
        }

        var found: [Endpoint] = []
        for (child, args) in candidates.prefix(4) {
            func flag(_ names: String...) -> String? {
                for name in names {
                    if let index = args.firstIndex(of: name), args.indices.contains(index + 1) { return args[index + 1] }
                    let prefix = name + "="
                    if let arg = args.first(where: { $0.hasPrefix(prefix) }) { return String(arg.dropFirst(prefix.count)) }
                }
                return nil
            }
            guard let primary = validToken(flag("--csrf_token", "--csrf-token")) else { continue }
            let localPorts = ports(of: child)
            let httpPort = flag("--extension_server_port", "--extension-server-port").flatMap(UInt16.init)
            let httpsPort = flag("--server_port", "--server-port").flatMap(UInt16.init)
            let ordered = (httpsPort.map { [$0] } ?? []) + localPorts.filter { $0 != httpsPort }
            for port in ordered where localPorts.contains(port) && port != httpPort {
                found.append(.init(pid: child, port: port, token: primary, scheme: "https"))
            }
            if let httpPort, localPorts.contains(httpPort) {
                found.append(.init(pid: child, port: httpPort,
                                   token: validToken(flag("--extension_server_csrf_token", "--extension-server-csrf-token")) ?? primary, scheme: "http"))
            }
        }
        return Array(found.prefix(6))
    }

    private static func childPIDs(_ parent: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 80)
        return pids.withUnsafeMutableBytes { bytes in
            let count = Int(proc_listchildpids(parent, bytes.baseAddress, Int32(bytes.count)))
            guard count > 0 else { return [] }
            return bytes.bindMemory(to: pid_t.self).prefix(count).filter { $0 > 0 }
        }
    }

    private static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var bytes = [UInt8](repeating: 0, count: 262_144)
        var size = bytes.count
        let result = bytes.withUnsafeMutableBytes { buffer in
            sysctl(&mib, 3, buffer.baseAddress, &size, nil, 0)
        }
        guard result == 0, size > MemoryLayout<Int32>.size,
              let offset = bytes[MemoryLayout<Int32>.size..<size].firstIndex(of: 0) else { return nil }
        let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard (1...1024).contains(argc) else { return nil }
        var start = offset + 1
        while start < size, bytes[start] == 0 { start += 1 }
        var args: [String] = []
        for _ in 0..<argc {
            guard start < size, let end = bytes[start..<size].firstIndex(of: 0) else { return nil }
            args.append(String(decoding: bytes[start..<end], as: UTF8.self))
            start = end + 1
        }
        return args
    }

    private static func listens(_ endpoint: Endpoint) -> Bool { ports(of: endpoint.pid).contains(endpoint.port) }

    private static func ports(of pid: Int32) -> [UInt16] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let requested = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0))
        if requested > 0, requested <= stride * 16_384 {
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: requested / stride + 16)
            let written = files.withUnsafeMutableBytes { buffer in
                Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count)))
            }
            let ports: [UInt16] = files.prefix(max(0, written / stride)).compactMap { file in
                guard file.proc_fdtype == PROX_FDTYPE_SOCKET else { return nil }
                var socket = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size,
                      socket.psi.soi_kind == SOCKINFO_TCP,
                      socket.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { return nil }
                let tcp = socket.psi.soi_proto.pri_tcp.tcpsi_ini
                let local = UInt32(bigEndian: tcp.insi_laddr.ina_46.i46a_addr4.s_addr)
                guard socket.psi.soi_family == AF_INET, local == 0 || local == 0x7f000001 else { return nil }
                let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.insi_lport))
                return port == 0 ? nil : port
            }
            if !ports.isEmpty { return Array(Set(ports)).sorted() }
        }
        guard let rows = output("/usr/sbin/lsof", ["-nP", "-a", "-p", String(pid), "-i4TCP", "-sTCP:LISTEN", "-Fn"]) else { return [] }
        return rows.split(separator: "\n").compactMap { row in
            guard row.hasPrefix("n127.0.0.1:") || row.hasPrefix("n*:") else { return nil }
            return row.split(separator: ":").last.flatMap { UInt16($0) }
        }
    }

    private static func output(_ executable: String, _ arguments: [String]) -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, data.count <= 2_000_000 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

enum BrowserReadings {
    static let usagePage = URL(string: "https://gemini.google.com/usage")!
    static let geminiAppID = "com.google.GeminiMacOS"
    static let geminiAppUsageHint = "在「额度来源」连接 Gemini"
    static let browsers = ["com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac",
                           "com.brave.Browser", "org.mozilla.firefox", "company.thebrowser.Browser"]

    struct Line {
        let text: String
        var used: Int? = nil
    }

    static func isGemini(_ url: URL, page: String) -> Bool {
        guard url.scheme == "https", url.host?.lowercased() == "gemini.google.com",
              url.user == nil, url.port == nil || url.port == 443 else { return false }
        var components = url.pathComponents.filter { $0 != "/" }
        if components.first == "u", components.count >= 3, Int(components[1]) != nil { components.removeFirst(2) }
        return components.first == page && (page != "usage" || components.count == 1)
    }

    static func quota(_ input: [Line], observed: Date = Date()) -> AssistantQuota? {
        var rows: [AssistantQuota.Window] = []
        var period: Int?
        var percent: Int?
        var reset: String?
        var unlimited = false
        func finish() {
            guard let period, percent != nil || unlimited else { return }
            rows.append(.init(group: nil, title: period == 300 ? "5 小时" : "每周",
                              minutes: period, remaining: percent.map { 100 - $0 } ?? 0,
                              reset: nil, resetLabel: reset, unlimited: unlimited))
        }
        for line in input {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            let markers = ["current usage", "5-hour limit", "5 hour limit", "当前用量", "当前使用量", "目前用量",
                           "目前使用量", "5 小时限额", "5 小时用量", "5 小時", "5 小时", "uso actual"]
            let week = ["weekly limit", "weekly usage", "每周限额", "每周用量", "每周上限", "每週", "周使用量",
                        "周限额", "周上限", "每周额度", "límite semanal"]
            let hasReset = lower.contains("reset") || lower.contains("重置") || lower.contains("reini")
            if !hasReset {
                let next = week.contains(where: lower.contains) ? 10080 :
                    markers.contains(where: lower.contains) ? 300 : nil
                if let next, next != period {
                    finish()
                    period = next
                    percent = nil
                    reset = nil
                    unlimited = false
                }
            }
            guard period != nil else { continue }
            if ["unlimited", "不限", "無限制", "无限制"].contains(lower) { unlimited = true }
            if !hasReset && ["current usage unlimited", "5-hour limit unlimited", "5 小时不限", "当前用量不限"].contains(lower) {
                unlimited = true
            }
            if hasReset && text.count <= 140 { reset = text }
            if let used = line.used, (0...100).contains(used) { percent = used }
            else if let range = text.range(of: #"(?<![0-9.])[0-9]{1,3}(?:\.[0-9]+)?\s*[%％]"#, options: .regularExpression),
                    let number = Double(text[range].filter { $0.isASCII && ($0.isNumber || $0 == ".") }),
                    (0...100).contains(number) {
                let remaining = lower.contains("remaining") || lower.contains("left") || text.contains("剩余") || text.contains("剩餘")
                percent = remaining ? 100 - Int(number.rounded()) : Int(number.rounded())
            }
        }
        finish()
        var seen = Set<Int>()
        let unique = rows.filter { $0.minutes.map { seen.insert($0).inserted } ?? false }
        return unique.isEmpty ? nil : AssistantQuota(observed: observed, windows: unique)
    }

    static func taskState(_ controls: Set<String>) -> CompanionTask.State? {
        let labels = Set(controls.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) })
        let denies: Set<String> = ["deny", "reject", "拒绝", "拒絕"]
        let permits: Set<String> = ["allow once", "allow this time", "allow this conversation", "允许一次", "允許一次", "允许此对话"]
        if !labels.isDisjoint(with: denies), !labels.isDisjoint(with: permits) { return .approval }
        if !labels.isDisjoint(with: ["submit answers", "send answers", "提交答案", "发送答案", "送出答案"]) &&
            !labels.isDisjoint(with: ["skip question", "skip questions", "跳过问题", "略過問題"]) { return .question }
        if !labels.isDisjoint(with: ["stop response", "stop generating", "stop generating response", "停止生成", "停止回答",
                                    "停止回复", "停止回覆", "停止生成回复", "停止生成回答", "detener respuesta",
                                    "stop response (esc)", "stop (esc)"]) { return .working }
        return nil
    }

    static func scan(apps: [(pid: pid_t, url: URL?)], quotaOnly: Bool, includeCompletions: Bool = false)
        -> (quota: AssistantQuota?, tasks: [CompanionTask], isOpen: Bool) {
        guard AXIsProcessTrusted() else { return (nil, [], false) }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.7
        var budget = quotaOnly ? 430 : 370
        var tasks: [CompanionTask] = []
        var pageOpen = false
        let pages = quotaOnly ? ["usage"] : ["app", "usage"]
        for candidate in apps.prefix(4) {
            let application = AXUIElementCreateApplication(candidate.pid)
            AXUIElementSetMessagingTimeout(application, 0.09)
            let windows: [AXUIElement] = value(application, kAXWindowsAttribute) ?? []
            for window in windows.prefix(3) {
                let minimized: Bool = value(window, kAXMinimizedAttribute) ?? false
                let windowURL = url(window)
                if let windowURL, pages.contains(where: { isGemini(windowURL, page: $0) }) { pageOpen = true }
                for (area, address) in areas(in: window, inheritedURL: windowURL, pages: pages, deadline: deadline, budget: &budget) {
                    pageOpen = true
                    // The usage page counts as open, but has no conversation state to scan.
                    guard !minimized, quotaOnly || isGemini(address, page: "app") else { continue }
                    var lines: [Line] = []
                    var controls = Set<String>()
                    walk(area, quotaOnly: quotaOnly, deadline: deadline, budget: &budget, lines: &lines, controls: &controls)
                    if quotaOnly {
                        if let quota = quota(lines) { return (quota, [], true) }
                    } else if let state = taskState(controls) ?? (includeCompletions ? finishedGemini(controls, address: address) : nil) {
                        let windowTitle: String = value(window, kAXTitleAttribute) ?? ""
                        let title = windowTitle.split(separator: "–").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "Gemini 对话"
                        let key = address.path == "/app" ? String(candidate.pid) + ":app" : address.path
                        let files = state == .completed ? geminiDeliveryFiles(lines: lines) : []
                        tasks.append(.init(agent: .gemini, key: key, title: title.isEmpty ? "Gemini 对话" : String(title.prefix(160)),
                                           state: state, url: address, application: candidate.url, deliveryFiles: files))
                    }
                }
            }
        }
        var seen = Set<String>()
        return (nil, tasks.filter { seen.insert($0.id).inserted }, pageOpen)
    }

    static func finishedGemini(_ controls: Set<String>, address: URL) -> CompanionTask.State? {
        guard isGemini(address, page: "app"), address.pathComponents.last != "app" else { return nil }
        return geminiReadyWithReply(controls) ? .completed : nil
    }

    static func geminiReadyWithReply(_ controls: Set<String>) -> Bool {
        let labels = Set(controls.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) })
        let result: Set<String> = ["good response", "bad response", "copy response", "满意的回答", "不满意的回答",
                                   "复制回答", "好的回答", "不好的回答", "複製回覆", "實用的回覆", "不實用的回覆"]
        let voiceEntry = ["use microphone", "activate microphone", "open microphone", "microphone", "使用麦克风", "开启麦克风", "使用麥克風"]
        return !labels.isDisjoint(with: result) && labels.contains { label in
            isGeminiSend(label) || voiceEntry.contains { label == $0 || label.hasPrefix($0 + " (") }
        }
    }

    private static func isGeminiSend(_ label: String) -> Bool {
        ["send message", "send prompt", "send", "submit prompt", "发送消息", "发送提示", "发送", "傳送訊息", "傳送"]
            .contains(label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func geminiAppTasks(pid: pid_t, application: URL) -> [CompanionTask] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        var budget = 210
        var tasks: [CompanionTask] = []
        for window in windows.prefix(4) {
            let title: String = value(window, kAXTitleAttribute) ?? ""
            guard title.hasPrefix("Gemini - "), (value(window, kAXMinimizedAttribute) as Bool?) != true else { continue }
            var controls = Set<String>()
            var lines: [Line] = []
            var composerBudget = min(budget, 65)
            walk(window, quotaOnly: false, deadline: deadline, budget: &composerBudget, lines: &lines,
                 controls: &controls, skipScrollAreas: true)
            let name = String(title.dropFirst("Gemini - ".count).prefix(160))
            let untitled = ["", "新对话", "新對話", "New conversation", "New chat"].contains(name)
            let state: CompanionTask.State
            if let working = taskState(controls) { state = working }
            else {
                guard !untitled else { continue }
                walk(window, quotaOnly: false, deadline: deadline, budget: &budget, lines: &lines, controls: &controls)
                if let working = taskState(controls) { state = working }
                else if geminiReadyWithReply(controls) { state = .completed }
                else { continue }
            }
            let files = state == .completed ? geminiDeliveryFiles(lines: lines) : []
            tasks.append(.init(agent: .gemini, key: "native:\(pid):\(CFHash(window))", title: untitled ? "Gemini 对话" : name,
                               state: state, application: application, deliveryFiles: files))
        }
        return tasks
    }

    static func geminiDeliveryFiles(lines: [Line], limit: Int = 6) -> [URL] {
        var files: [URL] = []
        let recentText = lines.suffix(50).map(\.text).joined(separator: "\n")
        guard !recentText.isEmpty else { return [] }
        DeliveryFiles.appendLinks(in: recentText, to: &files, limit: limit)
        if files.count < limit { DeliveryFiles.appendBarePaths(in: recentText, to: &files, limit: limit) }
        return files
    }

    static func geminiDownloadedFiles(since startedAt: Date?, limit: Int = 6) -> [URL] {
        let now = Date()
        let earliest = max(startedAt?.addingTimeInterval(-5) ?? now.addingTimeInterval(-90), now.addingTimeInterval(-180))
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: downloads, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .addedToDirectoryDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        let matched = entries.compactMap { url -> (URL, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .addedToDirectoryDateKey]),
                  values.isRegularFile == true,
                  let stamp = values.addedToDirectoryDate ?? values.contentModificationDate,
                  stamp >= earliest, stamp <= now.addingTimeInterval(5),
                  DeliveryFiles.localFile(url.path) != nil,
                  isGeminiOriginFile(url) else { return nil }
            return (url.standardizedFileURL, stamp)
        }.sorted { $0.1 > $1.1 }
        return Array(matched.prefix(limit).map(\.0))
    }

    static func recentGeminiFiles(limit: Int = 8) -> [RecentChatFiles] {
        let now = Date()
        let earliest = now.addingTimeInterval(-14 * 86_400)
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: downloads, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .addedToDirectoryDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        let matched = entries.compactMap { url -> (URL, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .addedToDirectoryDateKey]),
                  values.isRegularFile == true,
                  let stamp = values.addedToDirectoryDate ?? values.contentModificationDate,
                  stamp >= earliest, stamp <= now.addingTimeInterval(5),
                  DeliveryFiles.localFile(url.path) != nil,
                  isGeminiOriginFile(url) else { return nil }
            return (url.standardizedFileURL, stamp)
        }.sorted { $0.1 > $1.1 }
        let urls = Array(matched.prefix(limit).map(\.0))
        guard !urls.isEmpty else { return [] }
        return [RecentChatFiles(id: "gemini:downloads", title: "Gemini 下载文件", files: urls,
                                agent: CompanionAgent.gemini.rawValue)]
    }

    private static func isGeminiOriginFile(_ url: URL) -> Bool {
        if url.lastPathComponent.hasPrefix("Gemini_Generated_Image") { return true }
        let attr = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(url.path, attr, nil, 0, 0, 0)
        guard size > 0 && size <= 16_384 else { return false }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { ptr in
            getxattr(url.path, attr, ptr.baseAddress, size, 0, 0)
        }
        guard read > 0,
              let list = (try? PropertyListSerialization.propertyList(from: data.prefix(read), format: nil)) as? [String] else { return false }
        return list.contains { origin in
            let lower = origin.lowercased()
            return lower.contains("gemini.google.com") || lower.contains("googleusercontent.com") || lower.contains("aistudio.google.com")
        }
    }

    // Fallback only for the app’s own usage/settings surface. Never parse a conversation.
    static func geminiUsageWindow(pid: pid_t) -> AssistantQuota? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        var budget = 300
        for window in windows.prefix(5) {
            let title: String = value(window, kAXTitleAttribute) ?? ""
            guard ["用量","使用量","用量限制","设置","設定","Usage","Usage limits","Settings","Gemini Settings","Gemini 设置"].contains(title) else { continue }
            var lines: [Line] = []
            var controls = Set<String>()
            walk(window, quotaOnly: true, deadline: deadline, budget: &budget, lines: &lines,
                 controls: &controls, acceptWebArea: true)
            if let result = quota(lines), result.windows.contains(where: { $0.resetLabel != nil || $0.unlimited }) {
                return result
            }
        }
        return nil
    }

    static func antigravityQuota(pid: pid_t) -> AssistantQuota? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.09)
        let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        var budget = 360
        for window in windows.prefix(3) {
            if (value(window, kAXMinimizedAttribute) as Bool?) == true { continue }
            var lines: [Line] = []
            var controls = Set<String>()
            walk(window, quotaOnly: true, deadline: deadline, budget: &budget,
                 lines: &lines, controls: &controls, acceptWebArea: true)
            if let quota = parseAntigravityQuota(lines) { return quota }
        }
        return nil
    }

    static func parseAntigravityQuota(_ lines: [Line], at now: Date = Date()) -> AssistantQuota? {
        var windows: [AssistantQuota.Window] = []
        var group: String?
        for (index, line) in lines.enumerated() {
            let label = line.text.lowercased()
            if ["gemini models", "gemini 模型", "claude models", "claude and gpt models", "claude 模型"].contains(label) {
                group = line.text
                continue
            }
            let remaining = label.contains("remaining") || label.contains("剩余") || label.contains("剩餘")
            guard remaining else { continue }
            let minutes: Int
            if ["five hour", "five-hour", "5 hour", "5-hour", "5 小时", "5小时", "五小时"].contains(where: label.contains) { minutes = 300 }
            else if ["weekly", "每周", "每週", "本周", "本週", "周额度"].contains(where: label.contains) { minutes = 10_080 }
            else { continue }
            guard !windows.contains(where: { $0.group == group && $0.minutes == minutes }) else { continue }
            let adjacent = lines.dropFirst(index + 1).prefix(3).prefix { row in
                let text = row.text.lowercased()
                return !(text.contains("remaining") || text.contains("剩余") || text.contains("剩餘"))
            }
            func percent(_ text: String) -> Int? {
                guard let range = text.range(of: #"(?<![0-9])(?:100|[0-9]{1,2})(?:\.[0-9]+)?\s*[%％]"#, options: .regularExpression) else { return nil }
                return Int(text[range].prefix(while: { $0.isASCII && $0.isNumber }))
            }
            // The page labels these as remaining; a bare accessibility progress value
            // has no direction and is deliberately left out of this fallback.
            let unlimited = ([label] + adjacent.map { $0.text.lowercased() }).contains {
                $0.contains("unlimited") || $0.contains("不限") || $0.contains("无限")
            }
            guard let amount = unlimited ? 0 : percent(label) ?? adjacent.lazy.compactMap({ percent($0.text) }).first else { continue }
            let reset = ([line] + Array(adjacent)).lazy.compactMap { row -> String? in
                let words = row.text
                if let range = words.range(of: #"(?:\d+\s*(?:天|小时|小時|分钟|分鐘)\s*){1,3}(?=后|後)"#, options: .regularExpression) {
                    return words[range].trimmingCharacters(in: .whitespaces) + "后重置"
                }
                return !words.contains("%") && (words.lowercased().contains("reset") || words.contains("重置")) ? words : nil
            }.first
            windows.append(.init(group: group, title: minutes == 300 ? "5 小时" : "每周", minutes: minutes,
                                 remaining: amount, reset: nil, resetLabel: reset, unlimited: unlimited))
        }
        return windows.isEmpty ? nil : AssistantQuota(observed: now, windows: windows)
    }

    static func antigravityConversationKey(_ address: URL) -> String? {
        let path = address.pathComponents
        guard address.scheme == "http" || address.scheme == "https",
              ["127.0.0.1", "localhost", "[::1]", "::1"].contains(address.host ?? ""),
              path.count == 3, path[1] == "c", UUID(uuidString: path[2]) != nil else { return nil }
        return path[2].lowercased()
    }

    static func antigravityInteraction(_ controls: Set<String>) -> CompanionTask.State? {
        let labels = Set(controls.map { $0.lowercased().replacingOccurrences(
            of: #"\s*(?:[（(][^()（）]{1,24}[）)]|[↵⏎]|⌘[a-z])\s*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\d{1,2}[.、:]?\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: #"\s*,\s*"#, with: ",", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) })
        func has(_ values: Set<String>) -> Bool { !labels.isDisjoint(with: values) }
        let decline: Set<String> = ["deny", "reject", "decline", "拒绝", "拒絕", "不允许", "不允許"]
        let approve: Set<String> = ["run", "run command", "allow", "allow once", "always allow", "approve", "approve request",
                                     "allow file access", "allow this session", "accept", "运行", "运行命令", "执行", "允许", "允许一次",
                                     "始终允许", "允许此会话", "批准", "批准请求", "允许访问文件", "接受", "允許", "允許一次", "接受變更"]
        if has(decline), has(approve) { return .approval }
        let skip: Set<String> = ["skip", "skip question", "skip questions", "跳过", "跳過", "跳过问题", "略過問題"]
        let submit: Set<String> = ["submit", "submit answers", "send answers", "提交", "提交答案", "发送答案", "提交回答", "送出"]
        let permissionScopes: Set<String> = [
            "allow this time", "only allow this time", "allow once", "always allow", "and always allow",
            "allow this session", "allow this conversation", "always allow in this conversation",
            "and always allow in this conversation", "allow for this workspace", "allow for this project",
            "grant permission", "grant access", "trust this workspace", "allow access", "allow command",
            "仅本次允许", "仅限本次", "允许本次", "允许一次", "本次允许", "单次允许", "本次会话允许",
            "并在本会话中始终允许", "在本会话中始终允许", "在此工作区中始终允许", "并始终允许", "始终允许",
            "允许此工作区", "允许此项目", "允许访问", "允许运行", "授予权限", "信任此工作区",
            "僅本次允許", "允許這次", "永遠允許"
        ]
        let permissionPrefixes = [
            "allow this time", "only allow this time", "allow once", "always allow",
            "allow for ", "allow access", "allow running ", "allow command", "allow file ",
            "grant permission", "grant access", "trust ",
            "仅本次允许", "仅限本次", "允许本次", "允许一次", "本次允许", "本次会话允许",
            "始终允许", "允许访问", "允许运行", "允许执行", "允许此", "允许读取",
            "允许修改", "允许写入", "授予权限", "信任此", "僅本次允許", "永遠允許"
        ]
        let scopes = labels.map { label in
            let prefix = ["yes,", "是,"].first(where: label.hasPrefix)
            return prefix.map { String(label.dropFirst($0.count)) } ?? label
        }
        let isPermissionScope = !permissionScopes.isDisjoint(with: scopes)
            || scopes.contains { scope in permissionPrefixes.contains { scope.hasPrefix($0) } }
        if has(submit), has(["<choice>"]), isPermissionScope {
            return .approval
        }
        if has(skip), has(submit), has(["<choice>"]) || has(["submit answers", "send answers", "提交答案", "提交回答"]) {
            return .question
        }
        if has(["cancel generation", "stop generation", "stop generating", "取消生成", "停止生成", "取消產生", "停止產生"]) {
            return .working
        }
        return taskState(labels)
    }

    static func antigravityControls(pid: pid_t, application: URL) -> [CompanionTask] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        var result: [CompanionTask] = []
        for window in windows.prefix(3) {
            var areaBudget = 60
            guard let (area, key) = antigravityArea(window, deadline: deadline, budget: &areaBudget) else { continue }
            var budget = 300
            var controls = Set<String>()
            var ignored: [Line] = []
            walk(area, quotaOnly: false, deadline: deadline, budget: &budget,
                 lines: &ignored, controls: &controls, includeChoices: true)
            if let state = antigravityInteraction(controls) {
                let title: String = value(area, kAXTitleAttribute) ?? "Antigravity 任务"
                result.append(.init(agent: .antigravity, key: key, title: String(title.prefix(160)),
                                    state: state, application: application))
            }
        }
        return result
    }

    @discardableResult
    static func focusAntigravityConversation(pid: pid_t, key: String, title: String) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        guard !windows.isEmpty else { return false }
        let normalizedKey = key.lowercased()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55

        func raise(_ window: AXUIElement) {
            if (value(window, kAXMinimizedAttribute) as Bool?) == true {
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }

        // 1. If any Antigravity window is already on this conversation, raise that exact window.
        var webAreas: [(AXUIElement, AXUIElement)] = []
        for window in windows.prefix(6) {
            var areaBudget = 60
            if let (area, currentKey) = antigravityArea(window, deadline: deadline, budget: &areaBudget) {
                if currentKey == normalizedKey {
                    raise(window)
                    return true
                }
                webAreas.append((window, area))
            } else if let area = firstWebArea(window, deadline: deadline, budget: &areaBudget) {
                webAreas.append((window, area))
            }
        }

        // 2. Otherwise find the conversation link (/c/<uuid>) or matching sidebar item and press it.
        let cleanTitle = normalizeConversationTitle(title)
        let searchableTitle = cleanTitle.count >= 4 && cleanTitle != "antigravity 任务" ? cleanTitle : nil
        for (window, area) in webAreas {
            let winFrame = elementFrame(window)
            let sidebarRight = winFrame.map { $0.minX + min(420, max(260, $0.width * 0.42)) }
            var budget = 1100
            var exactLink: AXUIElement?
            var exactTitleTarget: AXUIElement?
            var prefixTitleTarget: AXUIElement?
            findConversationTarget(
                area, key: normalizedKey, title: searchableTitle, sidebarRight: sidebarRight,
                clickableAncestor: nil, deadline: deadline, budget: &budget, depth: 0,
                exactLink: &exactLink, exactTitle: &exactTitleTarget, prefixTitle: &prefixTitleTarget
            )
            if let target = exactLink ?? exactTitleTarget ?? prefixTitleTarget {
                raise(window)
                if pressElement(target) { return true }
            }
        }
        return false
    }

    private static func firstWebArea(_ node: AXUIElement, deadline: TimeInterval, budget: inout Int, depth: Int = 0) -> AXUIElement? {
        guard budget > 0, depth < 9, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        budget -= 1
        if (value(node, kAXRoleAttribute) as String?) == "AXWebArea" { return node }
        let children: [AXUIElement] = value(node, kAXChildrenAttribute) ?? []
        for child in children.prefix(16) {
            if let match = firstWebArea(child, deadline: deadline, budget: &budget, depth: depth + 1) { return match }
        }
        return nil
    }

    private static func normalizeConversationTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .lowercased()
    }

    private static func elementFrame(_ node: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(node, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    private static func supportsPress(_ node: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(node, &names) == .success,
              let actions = names as? [String] else { return false }
        return actions.contains(kAXPressAction as String)
    }

    private static func pressElement(_ node: AXUIElement) -> Bool {
        if AXUIElementPerformAction(node, kAXPressAction as CFString) == .success { return true }
        var current: AXUIElement? = node
        for _ in 0..<5 {
            guard let parent: AXUIElement = current.flatMap({ value($0, kAXParentAttribute) }) else { break }
            if AXUIElementPerformAction(parent, kAXPressAction as CFString) == .success { return true }
            current = parent
        }
        return false
    }

    private static func findConversationTarget(
        _ node: AXUIElement, key: String, title: String?, sidebarRight: CGFloat?,
        clickableAncestor: AXUIElement?, deadline: TimeInterval, budget: inout Int, depth: Int,
        exactLink: inout AXUIElement?, exactTitle: inout AXUIElement?, prefixTitle: inout AXUIElement?
    ) {
        guard exactLink == nil, budget > 0, depth < 24, ProcessInfo.processInfo.systemUptime < deadline else { return }
        budget -= 1
        let role: String = value(node, kAXRoleAttribute) ?? ""
        if role == "AXWebArea", depth > 0 { return }
        let isClickable = ["AXLink", kAXButtonRole, kAXRowRole, kAXCellRole, kAXMenuItemRole].contains(role) || supportsPress(node)
        let activeClickable = isClickable ? node : clickableAncestor
        if let address = url(node), antigravityConversationKey(address) == key {
            exactLink = activeClickable ?? node
            return
        }
        if let title, exactTitle == nil, let pressTarget = activeClickable {
            let inSidebar = sidebarRight.map { limit in
                guard let frame = elementFrame(node), frame.width > 0 else { return true }
                return frame.minX < limit
            } ?? true
            if inSidebar {
                let candidates: [String] = [value(node, kAXTitleAttribute), value(node, kAXDescriptionAttribute),
                                            value(node, kAXValueAttribute)].compactMap { $0 }
                for raw in candidates where raw.count <= 240 {
                    let norm = normalizeConversationTitle(raw)
                    guard norm.count >= 4 else { continue }
                    if norm == title {
                        exactTitle = pressTarget
                        break
                    }
                    if prefixTitle == nil {
                        let stripped = norm.trimmingCharacters(in: CharacterSet(charactersIn: "….")).trimmingCharacters(in: .whitespaces)
                        if stripped.count >= 6 && (title.hasPrefix(stripped) || stripped.hasPrefix(title)) {
                            prefixTitle = pressTarget
                        }
                    }
                }
            }
        }
        let children: [AXUIElement] = value(node, kAXChildrenAttribute) ?? []
        for child in children.prefix(48) {
            findConversationTarget(
                child, key: key, title: title, sidebarRight: sidebarRight,
                clickableAncestor: activeClickable, deadline: deadline, budget: &budget, depth: depth + 1,
                exactLink: &exactLink, exactTitle: &exactTitle, prefixTitle: &prefixTitle
            )
            if exactLink != nil { return }
        }
    }

    private static func antigravityArea(_ node: AXUIElement, deadline: TimeInterval, budget: inout Int,
                                         depth: Int = 0) -> (AXUIElement, String)? {
        guard budget > 0, depth < 9, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        budget -= 1
        if (value(node, kAXRoleAttribute) as String?) == "AXWebArea" {
            return url(node).flatMap(antigravityConversationKey).map { (node, $0) }
        }
        let children: [AXUIElement] = value(node, kAXChildrenAttribute) ?? []
        for child in children.prefix(16) {
            if let match = antigravityArea(child, deadline: deadline, budget: &budget, depth: depth + 1) { return match }
        }
        return nil
    }

    private static func value<T>(_ node: AXUIElement, _ attribute: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, attribute as CFString, &result) == .success else { return nil }
        return result as? T
    }

    private static func url(_ node: AXUIElement) -> URL? {
        if let url: URL = value(node, kAXURLAttribute) { return url }
        if let address: String = value(node, kAXURLAttribute) { return URL(string: address) }
        return nil
    }

    private static func areas(in node: AXUIElement, inheritedURL: URL?, pages: [String], deadline: TimeInterval,
                              budget: inout Int, depth: Int = 0) -> [(AXUIElement, URL)] {
        guard budget > 0, depth < 10, ProcessInfo.processInfo.systemUptime < deadline else { return [] }
        budget -= 1
        let role: String = value(node, kAXRoleAttribute) ?? ""
        if role == "AXWebArea" {
            guard let address = url(node) ?? inheritedURL,
                  pages.contains(where: { isGemini(address, page: $0) }) else { return [] }
            return [(node, address)]
        }
        // Look only for the top web area. Never walk an unrelated webpage.
        let children: [AXUIElement] = value(node, kAXChildrenAttribute) ?? []
        return children.prefix(24).flatMap {
            areas(in: $0, inheritedURL: inheritedURL, pages: pages, deadline: deadline, budget: &budget, depth: depth + 1)
        }
    }

    private static func walk(_ node: AXUIElement, quotaOnly: Bool, deadline: TimeInterval, budget: inout Int,
                             lines: inout [Line], controls: inout Set<String>, depth: Int = 0, acceptWebArea: Bool = false,
                             labelLimit: Int = 200, includeChoices: Bool = false, skipScrollAreas: Bool = false,
                             insideChoice: Bool = false) {
        guard budget > 0, depth < 28, ProcessInfo.processInfo.systemUptime < deadline else { return }
        budget -= 1
        let role: String = value(node, kAXRoleAttribute) ?? ""
        if role == "AXWebArea", depth > 0, !acceptWebArea { return }
        if skipScrollAreas && role == kAXScrollAreaRole { return }
        let choice = includeChoices && [kAXRadioButtonRole, kAXCheckBoxRole].contains(role)
        if quotaOnly, [kAXStaticTextRole, kAXHeadingRole, kAXProgressIndicatorRole, kAXGroupRole].contains(role) {
            let labels: [String] = [value(node, kAXTitleAttribute), value(node, kAXDescriptionAttribute),
                                    value(node, kAXValueDescriptionAttribute), value(node, kAXValueAttribute)].compactMap { $0 }
            for label in labels where label.count <= labelLimit && lines.last?.text != label { lines.append(Line(text: label)) }
            if role == kAXProgressIndicatorRole, let n: NSNumber = value(node, kAXValueAttribute) {
                let low: NSNumber = value(node, kAXMinValueAttribute) ?? 0
                if let high: NSNumber = value(node, kAXMaxValueAttribute), high.doubleValue > low.doubleValue {
                    let fraction = (n.doubleValue - low.doubleValue) / (high.doubleValue - low.doubleValue)
                    if (0...1).contains(fraction) { lines.append(Line(text: "", used: Int((fraction * 100).rounded()))) }
                }
            }
        } else if choice {
            if (value(node, kAXEnabledAttribute) as Bool?) != false {
                controls.insert("<choice>")
                for label in [value(node, kAXTitleAttribute), value(node, kAXDescriptionAttribute),
                              value(node, kAXValueAttribute)] as [String?] {
                    if let label, label.count <= 90 { controls.insert(label) }
                }
            }
        } else if insideChoice && [kAXStaticTextRole, kAXHeadingRole].contains(role) {
            // Electron can put a radio's caption in a child text node.
            let labels: [String] = [value(node, kAXValueAttribute), value(node, kAXTitleAttribute),
                                    value(node, kAXDescriptionAttribute)].compactMap { $0 }
            controls.formUnion(labels.filter { $0.count <= 105 })
        } else if !quotaOnly && [kAXButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole].contains(role) {
            let enabled = (value(node, kAXEnabledAttribute) as Bool?) != false
            let labels: [String] = [value(node, kAXTitleAttribute), value(node, kAXDescriptionAttribute),
                                    value(node, kAXHelpAttribute)].compactMap { $0 }
            controls.formUnion(labels.filter {
                $0.count <= 80 && (enabled || isGeminiSend($0) || (includeChoices &&
                    $0.range(of: #"(?i)^(submit|提交|送出)(?:\s|$)"#, options: .regularExpression) != nil))
            })
        }
        let children: [AXUIElement] = value(node, kAXChildrenAttribute) ?? []
        if quotaOnly {
            for child in children.prefix(40) {
                walk(child, quotaOnly: quotaOnly, deadline: deadline, budget: &budget,
                     lines: &lines, controls: &controls, depth: depth + 1, acceptWebArea: acceptWebArea, labelLimit: labelLimit)
            }
        } else {
            // The stop/confirm controls are at the bottom near the composer.
            for child in children.suffix(40).reversed() {
                walk(child, quotaOnly: quotaOnly, deadline: deadline, budget: &budget,
                     lines: &lines, controls: &controls, depth: depth + 1, acceptWebArea: acceptWebArea,
                     includeChoices: includeChoices, skipScrollAreas: skipScrollAreas, insideChoice: insideChoice || choice)
            }
        }
    }
}

enum DSHReadings {
    static func tasks(file: URL, now: Date = Date(), includeCompletions: Bool = false) -> [CompanionTask] {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let modified = values.contentModificationDate, now.timeIntervalSince(modified) < 900,
              let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let length = try? handle.seekToEnd() else { return [] }
        let count = min(length, 96 * 1024)
        do { try handle.seek(toOffset: length - count) } catch { return [] }
        guard let data = try? handle.read(upToCount: Int(count)), let newline = data.lastIndex(of: 10) else { return [] }
        let lines = data.prefix(upTo: newline).split(separator: 10).dropFirst(length > count ? 1 : 0)
        var entries: [String: CompanionTask] = [:]
        var pending: [String: [String: CompanionTask.State]] = [:]
        for line in lines where line.count <= 24_000 {
            guard let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            let declared = row["source"] as? String ?? row["agent"] as? String ?? "dsh"
            guard declared.lowercased() == "dsh" || declared.lowercased() == "deepseek-harness" else { continue }
            let data = row["data"] as? [String: Any] ?? [:]
            let key = (row["sessionId"] as? String ?? data["sessionId"] as? String ?? "main")
            guard key.count <= 160, !key.isEmpty else { continue }
            let event = (row["event"] as? String ?? "").lowercased()
            let label = (row["sessionName"] as? String ?? data["sessionName"] as? String ?? row["projectName"] as? String ?? "DSH 任务")
            let request = row["requestId"] as? String ?? row["approvalId"] as? String ?? row["rpcId"] as? String ??
                data["requestId"] as? String ?? data["approvalId"] as? String ?? data["rpcId"] as? String
            let state: CompanionTask.State
            switch event {
            case "turn/start", "user/message", "turn.started": state = .thinking
            case "tool/call", "tool/result", "assistant/message", "step/start", "step/started", "command/start": state = .working
            case "approval/request", "approval/requested", "approval/asked":
                pending[key, default: [:]][request ?? "approval"] = .approval
                state = .approval
            case "question/requested":
                pending[key, default: [:]][request ?? "question"] = .question
                state = .question
            case "approval/decided", "approval/resolved", "question/resolved":
                let kind: CompanionTask.State = event.hasPrefix("approval") ? .approval : .question
                if let request { pending[key]?.removeValue(forKey: request) }
                pending[key]?.removeValue(forKey: kind == .approval ? "approval" : "question")
                state = .working
            case "turn/end", "turn/ended", "turn/completed", "turn/error", "session/end", "agent/offline", "session/deleted":
                let previous = entries[key]
                let running = previous?.isActive == true
                let reason = DSHNativeReadings.endReason(row) ?? DSHNativeReadings.endReason(data)
                let success = DSHNativeReadings.isSuccessfulEnd(reason) &&
                    ["turn/end", "turn/ended", "turn/completed"].contains(event)
                if includeCompletions, success, running, let previous {
                    entries[key] = .init(agent: .dsh, key: key, title: previous.title, state: .completed,
                                         completedAt: DSHNativeReadings.endDate(row) ?? DSHNativeReadings.endDate(data))
                    pending.removeValue(forKey: key)
                    continue
                }
                if key == "main", event == "agent/offline" { entries.removeAll(); pending.removeAll() }
                entries.removeValue(forKey: key)
                pending.removeValue(forKey: key)
                continue
            case "agent/status", "agentstatus":
                let raw = (row["status"] as? String ?? row["state"] as? String ?? data["status"] as? String ?? data["state"] as? String ?? "").lowercased()
                if raw == "working" || raw == "running" { state = .working }
                else if raw == "thinking" { state = .thinking }
                else if ["waiting_approval", "waiting_question", "attention"].contains(raw) {
                    state = raw == "waiting_question" ? .question : raw == "waiting_approval" ? .approval : .waiting
                } else if raw == "success", includeCompletions, let previous = entries[key], previous.isActive {
                    entries[key] = .init(agent: .dsh, key: key, title: previous.title, state: .completed)
                    pending.removeValue(forKey: key)
                    continue
                } else if ["idle", "offline", "error", "success"].contains(raw) {
                    entries.removeValue(forKey: key)
                    pending.removeValue(forKey: key)
                    continue
                } else { continue }
            default: continue
            }
            let blocked = pending[key]?.values.contains(.approval) == true ? CompanionTask.State.approval
                : pending[key]?.values.contains(.question) == true ? .question : nil
            entries[key] = .init(agent: .dsh, key: key, title: String(label.prefix(160)), state: blocked ?? state)
        }
        return Array(entries.values.sorted { $0.id < $1.id }.prefix(10))
    }
}
