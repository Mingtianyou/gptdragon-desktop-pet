import Foundation
import SQLite3

enum TurnStatus: String {
    case inProgress, completed, failed, interrupted
    var label: String {
        switch self {
        case .inProgress: return "进行中"
        case .completed: return "已完成"
        case .failed: return "失败"
        case .interrupted: return "已中断"
        }
    }
    var symbol: String {
        switch self {
        case .inProgress: return "hourglass"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .interrupted: return "pause.circle.fill"
        }
    }
}

struct Turn: Equatable {
    let id: String
    let status: TurnStatus
    let started: Int64
    let ended: Int64
}

struct ChatActivity: Equatable {
    let id: String
    let title: String
    var turn: Turn?
    var stage: WorkStage? = nil
    var isChatGPTWork = false

    var activePhase: String {
        let phase = stage?.label ?? "思考中"
        return isChatGPTWork ? "Work · " + phase : phase
    }
}

struct WorkStage: Equatable {
    let kind: String
    let finishedAt: Int64
    var tool: String? = nil
    var detail: String? = nil

    private var toolLabel: String? {
        guard let tool, !tool.isEmpty, tool.utf8.count <= 36,
              tool.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || [45, 46, 95].contains($0) }) else { return nil }
        switch tool.lowercased() {
        case "js": return "JS"
        case "python": return "Python"
        case "web_search", "search_query": return "网页搜索"
        default: return tool
        }
    }

    static func cleanDetail(kind: String, raw: String?, fileCount: Int = 0) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        func cap(_ text: String, max len: Int) -> String {
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard flat.count > len else { return flat }
            return String(flat.prefix(max(1, len - 1))) + "…"
        }
        switch kind {
        case "commandExecution":
            var cmd = String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in ["/bin/zsh -lc ", "/bin/bash -lc ", "zsh -lc ", "bash -lc ", "/bin/sh -c ", "sh -c "] {
                if cmd.lowercased().hasPrefix(prefix) {
                    cmd = String(cmd.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
            if (cmd.hasPrefix("'") && cmd.hasSuffix("'")) || (cmd.hasPrefix("\"") && cmd.hasSuffix("\"")), cmd.count >= 2 {
                cmd = String(cmd.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if cmd.hasPrefix("cd "), let range = cmd.range(of: " && ") {
                let after = String(cmd[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !after.isEmpty { cmd = after }
            }
            return cmd.isEmpty ? nil : cap(cmd, max: 34)
        case "fileChange":
            let base = URL(fileURLWithPath: trimmed).lastPathComponent
            guard !base.isEmpty, base != "/" else { return nil }
            let suffix = fileCount > 1 ? " 等 \(fileCount) 个文件" : ""
            return cap(base + suffix, max: 34)
        case "webSearch":
            return cap(trimmed, max: 32)
        case "reasoning", "plan":
            let firstLine = String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed))
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#-* ")))
            return firstLine.isEmpty ? nil : cap(firstLine, max: 34)
        default:
            return nil
        }
    }

    var label: String {
        if let detail, !detail.isEmpty {
            switch kind {
            case "commandExecution":
                let cmd = detail.lowercased()
                let executable = cmd.split(separator:" ").first.map { URL(fileURLWithPath:String($0)).lastPathComponent } ?? ""
                let action:String
                switch executable {
                case "rg","grep","find","fd":action="查找相关文件和内容"
                case "cat","head","tail","sed","less","ls","wc":action="检查文件内容"
                case "git":action=cmd.hasPrefix("git diff") ? "核对代码改动":"执行 Git 操作"
                case "pytest","jest","vitest","xctest":action="运行测试"
                case "swift","swiftc","xcodebuild","build.sh","npm","cargo","make","pnpm":
                    if cmd.contains(" test") { action="运行测试" }
                    else if cmd.contains("--check") || cmd.contains("-typecheck") { action="检查代码" }
                    else if cmd.contains("build") || executable=="swiftc" {action="编译项目"}
                    else {action="运行项目工具"}
                default: action="执行终端命令"
                }
                return (finishedAt > 0 ? "刚刚 · ":"正在") + action
            case "fileChange": return (finishedAt > 0 ? "刚修改 · " : "修改 · ") + detail
            case "webSearch": return (finishedAt > 0 ? "刚搜索 · " : "搜索 · ") + detail
            case "reasoning", "plan": return detail
            default: break
            }
        }
        let verb: String
        switch kind {
        case "commandExecution": verb = "执行命令"
        case "fileChange": verb = "修改文件"
        case "webSearch": verb = "搜索网页"
        case "mcpToolCall", "dynamicToolCall": verb = toolLabel.map { "调用 " + $0 } ?? "调用工具"
        case "imageView": verb = "查看图片"
        case "imageGeneration": verb = "生成图片"
        case "plan": verb = "整理计划"
        case "contextCompaction": verb = "整理上下文"
        case "agentMessage": verb = "整理回复"
        case "subAgentActivity", "collabAgentToolCall": verb = "协调子任务"
        default: return "思考中"
        }
        return finishedAt > 0 ? "刚完成 · " + verb : "正在" + verb
    }
}

struct ActiveTaskOrder {
    private(set) var ids: [String] = []

    @discardableResult
    mutating func sync(_ active: [String]) -> [String] {
        let incoming = Set(active)
        var known = Set(ids)
        let added = active.filter { known.insert($0).inserted }
        ids = added + ids.filter { incoming.contains($0) }
        return added
    }

    @discardableResult
    mutating func move(_ id: String, to target: String) -> Bool {
        guard id != target, let sourceIndex = ids.firstIndex(of: id),
              let destination = ids.firstIndex(of: target) else { return false }
        ids.remove(at: sourceIndex)
        ids.insert(id, at: destination)
        return true
    }
}

struct ActivitySnapshot: Equatable {
    var chats: [ChatActivity]
    var turnsAvailable = true
    var catalogAvailable = true
    var reviewThreadAliases: [String: String] = [:]
    var pendingNotices: [LiveReviewNotice] = []
    var confirmedQuestionAnswers: [String: String] = [:]
    var quotaRollouts: [String: URL] = [:]
    var working: [ChatActivity] { chats.filter { $0.turn?.status == .inProgress } }
}

struct LiveReviewNotice: Equatable {
    enum Kind: String { case permissions, command, question }
    let thread: String
    let turn: String
    let call: String
    let kind: Kind
    var questions: [String] = []
    var options: [String] = []
    var questionID: String?
    var permissionLabel: String? = nil
    var details: [String] = []

    var review: LiveReview {
        let heading: String
        switch kind {
        case .permissions: heading = permissionLabel ?? "等待权限确认"
        case .command: heading = "等待命令审批"
        case .question: heading = "等待回答"
        }
        let body = kind == .question ? (questions.isEmpty ? details : questions) : details
        var payload: [String: Any] = [
            "title": heading, "requestKind": kind.rawValue, "turnId": turn,
            "question": kind == .question, "details": body, "messageId": call
        ]
        if !options.isEmpty { payload["options"] = options }
        return LiveReview(thread: thread, owner: "Codex activity", request: call, requestKey: call,
                          method: LiveReview.noticeMethod, payload: payload)
    }

    // Ignore JavaScript strings and comments while locating actual tool-call tokens.
    private static let tokens = try! NSRegularExpression(
        pattern: #"/\*[\s\S]*?\*/|//[^\r\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|[A-Za-z_][A-Za-z_0-9]*|[.(){}\[\]:,]"#)

    private static func name(_ token: Substring) -> String {
        if token.hasPrefix("\"") || token.hasPrefix("'") { return String(token.dropFirst().dropLast()) }
        return String(token)
    }

    private static func permissionLabel(read: Bool, write: Bool) -> String? {
        if read && write { return "等待文件读取和写入授权" }
        if write { return "等待文件写入授权" }
        if read { return "等待文件读取授权" }
        return nil
    }

    struct ClassifiedNotice {
        let kind: Kind
        let label: String?
        var details: [String] = []
        var questions: [String] = []
        var options: [String] = []
        var questionID: String? = nil
    }

    static func classify(_ p: [String: Any]) -> ClassifiedNotice? {
        let tool = p["name"] as? String
        let args: [String: Any]? = {
            if let object = p["arguments"] as? [String: Any] { return object }
            guard let raw = p["arguments"] as? String else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
        }()
        if tool == "request_permissions" {
            let permissions = args?["permissions"] as? [String: Any]
            let files = (permissions?["file_system"] ?? permissions?["fileSystem"]) as? [String: Any]
            let accesses = (files?["entries"] as? [[String: Any]] ?? []).compactMap { $0["access"] as? String }
            let readPaths = files?["read"] as? [String] ?? []
            let writePaths = files?["write"] as? [String] ?? []
            let read = !readPaths.isEmpty || accesses.contains("read")
            let write = !writePaths.isEmpty || accesses.contains("write")
            var details: [String] = []
            if let reason = args?["reason"] as? String, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                details.append(String(reason.prefix(400)))
            }
            for path in readPaths.prefix(4) { details.append("读取 " + String(path.prefix(240))) }
            for path in writePaths.prefix(4) { details.append("写入 " + String(path.prefix(240))) }
            return ClassifiedNotice(kind: .permissions, label: permissionLabel(read: read, write: write), details: details)
        }
        if tool == "request_user_input" {
            var qTexts: [String] = []
            var firstOptions: [String] = []
            var firstID: String?
            if let rows = args?["questions"] as? [[String: Any]] {
                for row in rows.prefix(6) {
                    if let q = row["question"] as? String, !q.isEmpty { qTexts.append(String(q.prefix(400))) }
                }
                if rows.count == 1, let only = rows.first {
                    firstID = only["id"] as? String
                    firstOptions = (only["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
                }
            }
            return ClassifiedNotice(kind: .question, label: nil, questions: qTexts, options: firstOptions, questionID: firstID)
        }
        if tool == "exec_command", args?["sandbox_permissions"] as? String == "require_escalated" {
            var details: [String] = []
            if let cmd = args?["cmd"] as? String ?? args?["command"] as? String, !cmd.isEmpty {
                details.append(String(cmd.prefix(600)))
            }
            if let justification = args?["justification"] as? String, !justification.isEmpty {
                details.append(String(justification.prefix(320)))
            }
            return ClassifiedNotice(kind: .command, label: nil, details: details)
        }
        guard p["type"] as? String == "custom_tool_call", tool == "exec",
              let code = p["input"] as? String, code.utf8.count <= 65_536,
              code.contains("tools"), code.contains("request_") || code.contains("exec_command") else { return nil }
        let parts = tokens.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap {
            Range($0.range, in: code).map { code[$0] }
        }.filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") }
        guard parts.count >= 6 else { return nil }
        for i in 0..<(parts.count - 5) where parts[i] == "await" && parts[i + 1] == "tools" &&
                parts[i + 2] == "." && parts[i + 4] == "(" && parts[i + 5] == "{" {
            let tool = parts[i + 3]
            if tool == "request_user_input" { return ClassifiedNotice(kind: .question, label: nil) }
            guard tool == "request_permissions" || tool == "exec_command" else { continue }
            var depth = 0
            var read = false, write = false, escalated = false
            for j in (i + 5)..<parts.count {
                if parts[j] == "{" || parts[j] == "[" { depth += 1 }
                if parts[j] == "}" || parts[j] == "]" { depth -= 1 }
                if depth == 0 { break }
                guard j + 2 < parts.count, parts[j + 1] == ":" else { continue }
                let key = name(parts[j])
                if depth == 1 && key == "sandbox_permissions" && name(parts[j + 2]) == "require_escalated" {
                    escalated = true
                }
                if (2...4).contains(depth), parts[j + 2] == "[", j + 3 < parts.count, parts[j + 3] != "]" {
                    if key == "read" { read = true }
                    if key == "write" { write = true }
                }
            }
            if tool == "request_permissions" { return ClassifiedNotice(kind: .permissions, label: permissionLabel(read: read, write: write)) }
            if escalated { return ClassifiedNotice(kind: .command, label: nil) }
        }
        return nil
    }

    static func read(url: URL, thread: String, turn: Turn, at now: Date) -> [Self] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return [] }
        let bytes = min(end, 192 * 1024)
        do { try handle.seek(toOffset: end - bytes) } catch { return [] }
        guard let data = try? handle.read(upToCount: Int(bytes)), let newline = data.lastIndex(of: 10) else { return [] }
        let rows = data[...newline].split(separator: 10).dropFirst(end > bytes ? 1 : 0)
        let time = ISO8601DateFormatter()
        time.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plainTime = ISO8601DateFormatter()
        let turnStart = Date(timeIntervalSince1970: Double(turn.started) - 1)
        var reachedTurn = end > bytes
        var pending: [String: Self] = [:]
        for row in rows {
            guard row.count <= 64 * 1024,
                  let record = (try? JSONSerialization.jsonObject(with: Data(row))) as? [String: Any],
                  let p = record["payload"] as? [String: Any], let type = p["type"] as? String else { continue }
            if record["type"] as? String == "event_msg", ["task_started", "task_complete", "turn_aborted", "task_failed"].contains(type) {
                reachedTurn = type == "task_started" && p["turn_id"] as? String == turn.id
                pending.removeAll()
            }
            guard reachedTurn, record["type"] as? String == "response_item",
                  let call = p["call_id"] as? String, !call.isEmpty, call.count <= 160,
                  let stamp = record["timestamp"] as? String, let sent = time.date(from: stamp) ?? plainTime.date(from: stamp),
                  sent >= turnStart else { continue }
            if ["function_call_output", "custom_tool_call_output"].contains(type) {
                pending.removeValue(forKey: call)
            } else if ["function_call", "custom_tool_call"].contains(type), let request = classify(p),
                      now.timeIntervalSince(sent) >= 2 {
                pending[call] = Self(thread: thread, turn: turn.id, call: call, kind: request.kind,
                                     questions: request.questions, options: request.options,
                                     questionID: request.questionID, permissionLabel: request.label,
                                     details: request.details)
            }
        }
        return pending.values.sorted { $0.call < $1.call }
    }
}

enum ActivityError: Error { case database }

private final class ReadDatabase {
    private var handle: OpaquePointer?
    init(_ url: URL) throws {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            handle = nil
            throw ActivityError.database
        }
        sqlite3_busy_timeout(handle, 150)
        guard sqlite3_db_readonly(handle, "main") == 1,
              sqlite3_exec(handle, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA cache_size=-256;", nil, nil, nil) == SQLITE_OK
        else {
            sqlite3_close(handle)
            handle = nil
            throw ActivityError.database
        }
    }
    deinit { sqlite3_close(handle) }
    func rows(_ query: String, bind: ((OpaquePointer) -> Void)? = nil, row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK, let s = statement else { throw ActivityError.database }
        bind?(s)
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: row(s)
            case SQLITE_DONE: return
            default: throw ActivityError.database
            }
        }
    }
}

private func string(_ row: OpaquePointer, _ column: Int32) -> String {
    guard let raw = sqlite3_column_text(row, column) else { return "" }
    return String(cString: raw)
}

enum CodexLinks {
    static func chat(_ id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/\(id)")
    }

    static func draft(_ text: String) -> URL? {
        var link = URLComponents()
        link.scheme = "codex"
        link.host = "threads"
        link.path = "/new"
        if !text.isEmpty {
            // Encode plus as data, as the receiving app may use form-style URLSearchParams.
            let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            guard let value = text.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
            link.percentEncodedQuery = "prompt=" + value
        }
        return link.url
    }
}

struct RecentChatFiles {
    let id: String
    let title: String
    var files: [URL]
    var agent: String? = nil
}

enum DeliveryFiles {
    private static let documentExtensions: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg",
        "mp4", "mov", "m4v", "mp3", "m4a", "wav", "txt", "md", "csv",
        "doc", "docx", "xlsx", "pptx", "pages", "numbers", "key"
    ]
    private static let packageExtensions: Set<String> = ["zip", "dmg", "pkg", "app", "7z", "tar", "gz"]
    private static let reference = try! NSRegularExpression(
        pattern: #"!?\[[^\]\r\n]+\]\((?:<([^>\r\n]+)>|([^<)\r\n]+))\)|:codex-file-citation\{((?:[^"{}\r\n]|"(?:[^"\\\r\n]|\\[^\r\n])*")*)\}"#
    )
    private static let citationAttribute = try! NSRegularExpression(
        pattern: #"(?:^|\s)(path|purpose)\s*=\s*("(?:[^"\\\r\n]|\\[^\r\n])*")"#
    )

    static func canOpen(_ url: URL) -> Bool {
        documentExtensions.contains(url.resolvingSymlinksInPath().pathExtension.lowercased())
    }

    static func appendLinks(in reply: String, to files: inout [URL], limit: Int = 2,
                            accepting: (URL) -> Bool = { _ in true }) {
        var fence: String?
        for raw in reply.split(whereSeparator: \.isNewline) where files.count < limit {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let marker = ["```", "~~~"].first(where: { line.hasPrefix($0) }) {
                if fence == marker { fence = nil }
                else if fence == nil { fence = marker }
                continue
            }
            guard fence == nil else { continue }
            reference.enumerateMatches(in: line, range: NSRange(line.startIndex..., in: line)) { match, _, stop in
                guard let match else { return }
                let target: String?
                if let range = Range(match.range(at: 3), in: line) {
                    target = outputPath(in: String(line[range]))
                } else {
                    target = (Range(match.range(at: 1), in: line) ?? Range(match.range(at: 2), in: line))
                        .map { String(line[$0]) }
                }
                guard let target, let url = localFile(target), accepting(url), !files.contains(url) else { return }
                files.append(url)
                if files.count == limit { stop.pointee = true }
            }
        }
    }

    private static func outputPath(in citation: String) -> String? {
        var attributes: [String: String] = [:]
        for match in citationAttribute.matches(in: citation, range: NSRange(citation.startIndex..., in: citation)) {
            guard let keyRange = Range(match.range(at: 1), in: citation),
                  let valueRange = Range(match.range(at: 2), in: citation),
                  let value = try? JSONDecoder().decode(String.self, from: Data(citation[valueRange].utf8)) else { return nil }
            let key = String(citation[keyRange])
            guard attributes.updateValue(value, forKey: key) == nil else { return nil }
        }
        return attributes["purpose"] == "output" ? attributes["path"] : nil
    }

    private static let barePath = try! NSRegularExpression(
        pattern: #"(?:file://)?(/(?:Users|Volumes|tmp|private/tmp)/[^\s"'`<>()\[\]{}，。；：！？、]+)"#
    )

    static func appendBarePaths(in reply: String, to files: inout [URL], limit: Int = 6,
                                accepting: (URL) -> Bool = { _ in true }) {
        for raw in reply.split(whereSeparator: \.isNewline) where files.count < limit {
            let line = raw.trimmingCharacters(in: .whitespaces)
            barePath.enumerateMatches(in: line, range: NSRange(line.startIndex..., in: line)) { match, _, stop in
                guard let match, let range = Range(match.range(at: 1), in: line) else { return }
                let candidate = String(line[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}"))
                guard let url = localFile(candidate), accepting(url), !files.contains(url) else { return }
                files.append(url)
                if files.count == limit { stop.pointee = true }
            }
        }
    }

    static func localFile(_ destination: String) -> URL? {
        let target = destination.trimmingCharacters(in: .whitespaces)
        let path: String
        if target.hasPrefix("/") && !target.hasPrefix("//") { path = target }
        else if let url = URL(string: target), url.isFileURL,
                url.host == nil || url.host == "" || url.host == "localhost" { path = url.path }
        else { return nil }
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count <= 4_096 else { return nil }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let ext = url.pathExtension.lowercased()
        guard documentExtensions.contains(ext) || packageExtensions.contains(ext) || url.pathComponents.contains("outputs"),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isPackageKey]),
              values.isRegularFile == true || values.isPackage == true else { return nil }
        return url
    }
}

struct ActivityReader {
    let root: URL
    var fallbackRoot: URL? = nil

    static func local(override: URL? = nil) -> ActivityReader {
        if let override { return ActivityReader(root: override) }
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        let configured = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        guard let configured else { return ActivityReader(root: home) }
        return ActivityReader(root: URL(fileURLWithPath: configured, isDirectory: true), fallbackRoot: home)
    }

    func read(launchedAt: Date?) throws -> ActivitySnapshot {
        do {
            let primary = try read(root: root, launchedAt: launchedAt)
            if (primary.catalogAvailable && primary.turnsAvailable) || fallbackRoot == nil { return primary }
            if let fallbackRoot, let fallback = try? read(root: fallbackRoot, launchedAt: launchedAt),
               fallback.catalogAvailable && (fallback.turnsAvailable || !primary.catalogAvailable) { return fallback }
            return primary
        } catch {
            guard let fallbackRoot else { throw error }
            return try read(root: fallbackRoot, launchedAt: launchedAt)
        }
    }

    func recentDeliveryFiles() -> [RecentChatFiles] {
        if let files = try? recentDeliveryFiles(in: root) { return files }
        guard let fallbackRoot else { return [] }
        return (try? recentDeliveryFiles(in: fallbackRoot)) ?? []
    }

    func deliveryFiles(chatID: String, historyID: String?, turnID: String) -> [URL] {
        for folder in [root, fallbackRoot].compactMap({ $0 }) {
            if let files = try? deliveryFiles(in: folder, chatID: chatID,
                                              historyID: historyID ?? chatID, turnID: turnID), !files.isEmpty {
                return files
            }
        }
        return []
    }

    func handoffFiles(chatID: String, historyID: String?) -> [URL] {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var files: [URL] = []
        for folder in [root, fallbackRoot].compactMap({ $0 }) {
            guard let (history, columns) = try? deliveryHistory(in: folder) else { continue }
            try? history.rows("""
                WITH recent AS (
                    SELECT * FROM thread_turns
                    WHERE thread_id IN (?1, ?2) AND status='completed'
                    ORDER BY completed_at DESC, rollout_ordinal DESC LIMIT 40
                )
                SELECT \(deliveryReply)
                FROM recent r \(deliveryReplyJoin(columns: columns))
                WHERE i.item_type='agentMessage'
                ORDER BY r.completed_at DESC, r.rollout_ordinal DESC
                """, bind: { row in
                    sqlite3_bind_text(row, 1, chatID, -1, transient)
                    sqlite3_bind_text(row, 2, historyID ?? chatID, -1, transient)
                }) { row in
                    DeliveryFiles.appendLinks(in: string(row, 0), to: &files, limit: 24,
                                              accepting: FileShelfStorage.isFile)
                }
            if !files.isEmpty { break }
        }
        return files
    }

    private func deliveryFiles(in folder: URL, chatID: String, historyID: String, turnID: String) throws -> [URL] {
        let (history, columns) = try deliveryHistory(in: folder)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var files: [URL] = []
        try history.rows("""
            SELECT \(deliveryReply)
            FROM thread_turns r \(deliveryReplyJoin(columns: columns))
            WHERE r.thread_id IN (?1, ?2) AND r.turn_id=?3 AND r.status='completed'
              AND i.item_type='agentMessage'
            ORDER BY (r.thread_id=?2) DESC, r.rollout_ordinal DESC LIMIT 1
            """, bind: { row in
                sqlite3_bind_text(row, 1, chatID, -1, transient)
                sqlite3_bind_text(row, 2, historyID, -1, transient)
                sqlite3_bind_text(row, 3, turnID, -1, transient)
            }) { row in
                DeliveryFiles.appendLinks(in: string(row, 0), to: &files)
            }
        return files
    }

    private func deliveryHistory(in folder: URL) throws -> (ReadDatabase, Set<String>) {
        try database(in: folder, prefix: "thread_history", knownVersion: 1, table: "thread_turns",
                     requiring: ["thread_id", "turn_id", "rollout_ordinal", "status", "completed_at"])
    }

    private var deliveryReply: String {
        "CASE WHEN json_valid(i.item_json) THEN substr(json_extract(i.item_json,'$.text'),1,32768) END"
    }

    private func deliveryReplyJoin(columns: Set<String>) -> String {
        let finalAgentID = columns.contains("final_agent_item_id") ? "nullif(r.final_agent_item_id,'')," : ""
        return """
            JOIN thread_items i ON i.thread_id=r.thread_id AND i.turn_id=r.turn_id
            AND i.item_id=coalesce(\(finalAgentID) (
                SELECT f.item_id FROM thread_items f
                WHERE f.thread_id=r.thread_id AND f.turn_id=r.turn_id AND f.item_type='agentMessage'
                  AND CASE WHEN json_valid(f.item_json) THEN json_extract(f.item_json,'$.phase') END='final_answer'
                ORDER BY f.rollout_ordinal DESC LIMIT 1
            ), '')
            """
    }

    private func recentDeliveryFiles(in folder: URL) throws -> [RecentChatFiles] {
        let (history, columns) = try deliveryHistory(in: folder)
        let catalog = try? database(in: folder, prefix: "state", knownVersion: 5, table: "threads", requiring: ["id"])
        let titleFields = ["name", "title"].filter { catalog?.1.contains($0) == true }.map { "nullif(trim(\($0)), '')" }
        let titleSQL = "coalesce(" + (titleFields + ["NULL", "''"]).joined(separator: ",") + ")"
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var groups: [RecentChatFiles] = []
        var catalogIDs: [String: (String, String)] = [:]
        func conversation(_ historyID: String) -> (String, String) {
            if let cached = catalogIDs[historyID] { return cached }
            var result = (historyID, "未命名对话")
            if let (db, cols) = catalog {
                let byRollout = cols.contains("rollout_path")
                let alias = byRollout ? " OR substr(rollout_path, -length(?2))=?2" : ""
                try? db.rows("SELECT id, substr(\(titleSQL),1,100) FROM threads WHERE id=?1\(alias) ORDER BY (id=?1) DESC LIMIT 1", bind: { row in
                    sqlite3_bind_text(row, 1, historyID, -1, transient)
                    if byRollout { sqlite3_bind_text(row, 2, "_\(historyID).jsonl", -1, transient) }
                }) { row in
                    let title = string(row, 1)
                    result = (string(row, 0), title.isEmpty ? "未命名对话" : title)
                }
            }
            catalogIDs[historyID] = result
            return result
        }
        try history.rows("""
            WITH recent AS (
                SELECT * FROM thread_turns
                WHERE status='completed' AND completed_at IS NOT NULL
                ORDER BY completed_at DESC, rollout_ordinal DESC LIMIT 48
            )
            SELECT r.thread_id, \(deliveryReply)
            FROM recent r \(deliveryReplyJoin(columns: columns))
            WHERE i.item_type='agentMessage'
            ORDER BY r.completed_at DESC, r.rollout_ordinal DESC
            """) { row in
                let (id, title) = conversation(string(row, 0))
                if let index = groups.firstIndex(where: { $0.id == id }) {
                    DeliveryFiles.appendLinks(in: string(row, 1), to: &groups[index].files)
                } else if groups.count < 3 {
                    var files: [URL] = []
                    DeliveryFiles.appendLinks(in: string(row, 1), to: &files)
                    if !files.isEmpty { groups.append(RecentChatFiles(id: id, title: title, files: files)) }
                }
            }
        return groups
    }

    private func database(in folder: URL, prefix: String, knownVersion: Int, table: String, requiring required: Set<String>) throws -> (ReadDatabase, Set<String>) {
        let fm = FileManager.default
        let known = folder.appendingPathComponent("\(prefix)_\(knownVersion).sqlite")
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        let versions = names.compactMap { name -> (Int, String)? in
            let beginning = prefix + "_"
            guard name.hasPrefix(beginning), name.hasSuffix(".sqlite"),
                  let version = Int(name.dropFirst(beginning.count).dropLast(7)) else { return nil }
            return (version, name)
        }.sorted { $0.0 > $1.0 }
        let urls = versions.map { folder.appendingPathComponent($0.1) } + (versions.isEmpty ? [known] : [])
        for url in urls {
            guard let db = try? ReadDatabase(url) else { continue }
            var columns: Set<String> = []
            try? db.rows("PRAGMA table_info(\(table))") { columns.insert(string($0, 1)) }
            if required.isSubset(of: columns) { return (db, columns) }
        }
        throw ActivityError.database
    }

    private func read(root: URL, launchedAt: Date?) throws -> ActivitySnapshot {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let currentStart = launchedAt.map { Int64($0.timeIntervalSince1970) - 2 } ?? Int64.max
        var active: [(String, Turn)] = []
        // A resumed/paginated conversation can keep its visible ID while its
        // current turns are written under the suffix of its rollout filename.
        var activeHistoryIDs: [String: String] = [:]
        var rolloutPaths: [String: URL] = [:]
        var chats: [ChatActivity] = []
        var catalogAvailable = false
        var turnsAvailable = false
        let historyInfo = try? database(in: root, prefix: "thread_history", knownVersion: 1, table: "thread_turns", requiring: ["thread_id","turn_id","status","started_at","completed_at","rollout_ordinal"])
        let history = historyInfo.flatMap { info in
            Set(["thread_id","turn_id","status","started_at","completed_at","rollout_ordinal"]).isSubset(of: info.1) ? info.0 : nil
        }

        func turn(_ row: OpaquePointer, offset: Int32) -> Turn? {
            guard let status = TurnStatus(rawValue: string(row, offset + 1)) else { return nil }
            return Turn(id: string(row, offset), status: status, started: sqlite3_column_int64(row, offset + 2),
                        ended: sqlite3_column_int64(row, offset + 3))
        }
        if let history {
            do {
                var seen = Set<String>()
                try history.rows("""
                    SELECT thread_id,turn_id,status,started_at,completed_at FROM thread_turns
                    WHERE status='inProgress' AND started_at>=? ORDER BY started_at DESC LIMIT 32
                    """, bind: { sqlite3_bind_int64($0, 1, currentStart) }) { row in
                    let id = string(row, 0)
                    if UUID(uuidString: id) != nil, seen.insert(id).inserted, let value = turn(row, offset: 1) {
                        active.append((id, value))
                    }
                }
                turnsAvailable = true
            } catch { active.removeAll() }
        }

        if let (state, cols) = try? database(in: root, prefix: "state", knownVersion: 5, table: "threads", requiring: ["id"]) {
            let titleColumns = ["name","title"].filter { cols.contains($0) }.map { "nullif(trim(\($0)), '')" }
            let title = "coalesce(" + (titleColumns + ["NULL", "''"]).joined(separator: ",") + ")"
            let order = ["recency_at_ms","updated_at_ms","recency_at","updated_at","created_at"].first { cols.contains($0) } ?? "id"
            var filters = ["1"]
            if cols.contains("archived") { filters.append("coalesce(archived,0)=0") }
            if cols.contains("source") { filters.append("coalesce(source,'') NOT LIKE '%subagent%'") }
            let rollout = cols.contains("rollout_path") ? "coalesce(rollout_path,'')" : "''"
            let isChatGPTWork = cols.contains("originator") ? "lower(trim(originator)) = 'codex_work_desktop'" : "0"
            let base = "SELECT id,substr(\(title),1,100),\(rollout),\(isChatGPTWork) FROM threads WHERE " + filters.joined(separator: " AND ")
            var seen = Set<String>()
            func append(_ row: OpaquePointer) {
                let id = string(row, 0)
                guard UUID(uuidString: id) != nil, seen.insert(id).inserted else { return }
                let title = string(row, 1).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                let path = string(row, 2)
                if !path.isEmpty { rolloutPaths[id] = URL(fileURLWithPath: path) }
                // Keep the current history ID after a turn stops being active,
                // so completion and failure are read from the same record.
                if activeHistoryIDs[id] == nil {
                    let filename = URL(fileURLWithPath: string(row, 2)).lastPathComponent
                    let parts = filename.hasSuffix(".jsonl") ? String(filename.dropLast(6)).split(separator: "_") : []
                    if parts.count >= 2, parts[parts.count - 2].lowercased().hasSuffix(id.lowercased()) {
                        let actual = String(parts[parts.count - 1])
                        if UUID(uuidString: actual) != nil { activeHistoryIDs[id] = actual }
                    }
                }
                chats.append(ChatActivity(id: id, title: title.isEmpty ? "未命名对话" : title, turn: nil,
                                          isChatGPTWork: sqlite3_column_int(row, 3) != 0))
            }
            do {
                for (id, _) in active {
                    try state.rows(base + " AND id=? LIMIT 1", bind: { sqlite3_bind_text($0, 1, id, -1, transient) }) { row in
                        if activeHistoryIDs[id] == nil { activeHistoryIDs[id] = id }
                        append(row)
                    }
                    if cols.contains("rollout_path") {
                        let suffix = "_\(id).jsonl"
                        try state.rows(base + " AND substr(rollout_path, -length(?)) = ? LIMIT 1", bind: { statement in
                            sqlite3_bind_text(statement, 1, suffix, -1, transient)
                            sqlite3_bind_text(statement, 2, suffix, -1, transient)
                        }) { row in
                            let visibleID = string(row, 0)
                            guard UUID(uuidString: visibleID) != nil else { return }
                            if activeHistoryIDs[visibleID] == nil { activeHistoryIDs[visibleID] = id }
                            append(row)
                        }
                    }
                }
                try state.rows(base + " ORDER BY \(order) DESC,id DESC LIMIT 12", row: append)
                catalogAvailable = true
            } catch { chats.removeAll() }
        }
        if !catalogAvailable {
            chats = active.map { ChatActivity(id: $0.0, title: "本机任务", turn: nil) }
        }
        guard catalogAvailable || turnsAvailable else { throw ActivityError.database }
        if let history, turnsAvailable {
            do {
                for index in chats.indices {
                    let id = chats[index].id
                    var latest: Turn?
                    let historyID = activeHistoryIDs[id] ?? id
                    try history.rows("""
                        SELECT turn_id,status,started_at,completed_at FROM thread_turns
                        WHERE thread_id=? ORDER BY rollout_ordinal DESC LIMIT 1
                        """, bind: { sqlite3_bind_text($0, 1, historyID, -1, transient) }) { row in latest = turn(row, offset: 0) }
                    if latest?.status == .inProgress && (latest?.started ?? 0) < currentStart { latest = nil }
                    chats[index].turn = latest
                }
            } catch {
                turnsAvailable = false
                for index in chats.indices { chats[index].turn = nil }
            }
        }
        if let history, turnsAvailable {
            // Read only the tool identifier from tool events, never its arguments or output.
            var itemColumns = Set<String>()
            try? history.rows("PRAGMA table_info(thread_items)") { itemColumns.insert(string($0, 1)) }
            let toolField = itemColumns.contains("item_json") ? """
                CASE WHEN item_type IN ('mcpToolCall','dynamicToolCall') AND json_valid(item_json)
                THEN json_extract(item_json,'$.tool') END
                """ : "NULL"
            let detailField = itemColumns.contains("item_json") ? """
                CASE
                  WHEN item_type='commandExecution' AND json_valid(item_json)
                    THEN substr(coalesce(json_extract(item_json,'$.command'),''), 1, 240)
                  WHEN item_type='fileChange' AND json_valid(item_json)
                    THEN substr(coalesce(json_extract(item_json,'$.changes[0].path'),''), 1, 240)
                  WHEN item_type='webSearch' AND json_valid(item_json)
                    THEN substr(coalesce(json_extract(item_json,'$.query'), json_extract(item_json,'$.action.query'),''), 1, 180)
                  WHEN item_type='reasoning' AND json_valid(item_json)
                    THEN substr(coalesce(json_extract(item_json,'$.summary[0]'),''), 1, 180)
                END
                """ : "NULL"
            let changeCountField = itemColumns.contains("item_json") ? """
                CASE WHEN item_type='fileChange' AND json_valid(item_json)
                     THEN coalesce(json_array_length(item_json,'$.changes'), 0) ELSE 0 END
                """ : "0"
            let activeFirst = itemColumns.contains("started_at_ms")
                ? "CASE WHEN completed_at_ms IS NULL AND started_at_ms IS NOT NULL THEN 0 ELSE 1 END," : ""
            let cutoff = Int64(Date().timeIntervalSince1970 * 1000) - 12_000
            for index in chats.indices where chats[index].turn?.status == .inProgress {
                guard let turn = chats[index].turn else { continue }
                let threadID = activeHistoryIDs[chats[index].id] ?? chats[index].id
                try? history.rows("""
                    SELECT item_type,coalesce(completed_at_ms,0),\(toolField),\(detailField),\(changeCountField) FROM thread_items
                    WHERE thread_id=? AND turn_id=? AND item_type NOT IN ('','userMessage')
                    ORDER BY \(activeFirst) updated_at_ordinal DESC LIMIT 1
                    """, bind: { row in
                    sqlite3_bind_text(row, 1, threadID, -1, transient)
                    sqlite3_bind_text(row, 2, turn.id, -1, transient)
                }) { row in
                    let ended = sqlite3_column_int64(row, 1)
                    if ended == 0 || ended >= cutoff {
                        let kind = string(row, 0)
                        let detail = WorkStage.cleanDetail(kind: kind, raw: string(row, 3),
                                                           fileCount: Int(sqlite3_column_int(row, 4)))
                        chats[index].stage = WorkStage(kind: kind, finishedAt: ended, tool: string(row, 2), detail: detail)
                    }
                }
            }
        }
        chats.sort { ($0.turn?.status == .inProgress ? 0 : 1) < ($1.turn?.status == .inProgress ? 0 : 1) }
        let sessionRoot = root.standardizedFileURL.appendingPathComponent("sessions").path + "/"
        let quotaRollouts = rolloutPaths.compactMapValues { url -> URL? in
            let path = url.standardizedFileURL
            return path.path.hasPrefix(sessionRoot) && path.pathExtension == "jsonl" ? path : nil
        }
        let now = Date()
        // A live local request can raise a read-only reminder even without a desktop action route.
        var pendingNotices = launchedAt != nil && turnsAvailable ? chats.lazy.filter { $0.turn?.status == .inProgress }.prefix(8).flatMap { chat in
            guard let turn = chat.turn, let path = quotaRollouts[chat.id] else { return [LiveReviewNotice]() }
            return LiveReviewNotice.read(url: path, thread: chat.id, turn: turn, at: now)
        } : []
        // Asynchronous prompts are written as completed agent messages. Their
        // tool output only acknowledges delivery; the answer is a separate item.
        // Query the latest turn even if the assistant has already finished it.
        var confirmedQuestionAnswers: [String: String] = [:]
        if let history, turnsAvailable, launchedAt != nil {
            for chat in chats.prefix(8) {
                guard let turn = chat.turn, turn.status == .inProgress ||
                        (turn.status == .completed && turn.ended >= currentStart) else { continue }
                let historyID = activeHistoryIDs[chat.id] ?? chat.id
                var items = [[String: Any]]()
                try? history.rows("""
                    SELECT item_json FROM thread_items WHERE thread_id=? AND turn_id=?
                    AND length(item_json) <= 65536 AND json_valid(item_json) AND (
                      (item_type='agentMessage' AND json_array_length(item_json,'$.questions') > 0) OR
                      (item_type IN ('userMessage','steeringUserMessage') AND
                       instr(item_json, '<send_user_message_question_reply>') > 0))
                    ORDER BY updated_at_ordinal DESC LIMIT 128
                    """, bind: { row in
                    sqlite3_bind_text(row, 1, historyID, -1, transient)
                    sqlite3_bind_text(row, 2, turn.id, -1, transient)
                }) { row in
                    if let item = (try? JSONSerialization.jsonObject(with: Data(string(row, 0).utf8))) as? [String: Any] {
                        items.append(item)
                    }
                }
                items.reverse()
                confirmedQuestionAnswers.merge(AsyncReviewRequests.answers(in: items), uniquingKeysWith: { _, latest in latest })
                let byMessage = Dictionary(grouping: AsyncReviewRequests.unanswered(in: items), by: \.messageID)
                for id in byMessage.keys.sorted() {
                    guard let questions = byMessage[id] else { continue }
                    pendingNotices.append(LiveReviewNotice(thread: chat.id, turn: turn.id, call: id, kind: .question,
                                                           questions: questions.map(\.title),
                                                           options: questions.count == 1 ? questions[0].options : [],
                                                           questionID: questions.count == 1 ? questions[0].id : nil))
                }
            }
        }
        return ActivitySnapshot(chats: chats, turnsAvailable: turnsAvailable, catalogAvailable: catalogAvailable,
                                reviewThreadAliases: activeHistoryIDs, pendingNotices: pendingNotices,
                                confirmedQuestionAnswers: confirmedQuestionAnswers, quotaRollouts: quotaRollouts)
    }
}

// On demand only. Restrict tool history to the active turn and never select command arguments.
extension ActivityReader {
    func progressItems(thread: String, turn: String) -> [(String, Int64, Int64, String)] {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for folder in [root, fallbackRoot].compactMap({ $0 }) {
            guard let (db, _) = try? database(in: folder, prefix: "thread_history", knownVersion: 1,
                table: "thread_items", requiring: ["thread_id","turn_id","item_type","rollout_ordinal"]) else { continue }
            var items: [(String, Int64, Int64, String)] = []
            do {
                try db.rows("""
                    SELECT item_type, coalesce(started_at_ms,created_at_ms,0), coalesce(completed_at_ms,0),
                      CASE WHEN item_type='agentMessage' AND json_valid(item_json)
                           THEN substr(json_extract(item_json,'$.text'),1,768)
                           WHEN item_type='plan' AND json_valid(item_json)
                           THEN substr(json_extract(item_json,'$.text'),1,16384)
                           WHEN item_type='fileChange' AND json_valid(item_json)
                           THEN substr(json_extract(item_json,'$.changes[0].path'),1,512)
                           WHEN item_type IN ('mcpToolCall','dynamicToolCall') AND json_valid(item_json)
                           THEN substr(json_extract(item_json,'$.tool'),1,72)
                           WHEN item_type='commandExecution' AND json_valid(item_json)
                           THEN substr(coalesce(json_extract(item_json,'$.commandActions[0].name'),
                                     json_extract(item_json,'$.commandActions[0].type')),1,72)
                           ELSE '' END
                    FROM thread_items WHERE thread_id=? AND turn_id=?
                      AND ((item_type='agentMessage' AND json_valid(item_json) AND
                            (json_extract(item_json,'$.text') LIKE '任务阶段｜%' OR
                             json_extract(item_json,'$.text') LIKE '已完成阶段｜%'))
                         OR item_type IN ('commandExecution','fileChange','mcpToolCall','webSearch','imageView',
                      'collabAgentToolCall','dynamicToolCall','imageGeneration','plan','computerUse','toolCall'))
                    ORDER BY rollout_ordinal
                    """, bind: { s in
                        sqlite3_bind_text(s, 1, thread, -1, transient)
                        sqlite3_bind_text(s, 2, turn, -1, transient)
                    }) { s in items.append((string(s,0), sqlite3_column_int64(s,1), sqlite3_column_int64(s,2), string(s,3))) }
                if !items.isEmpty { return items }
            } catch { continue }
        }
        return []
    }
}
