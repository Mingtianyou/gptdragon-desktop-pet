import Foundation
import Darwin
import CoreFoundation


struct ReviewQuestion {
    struct Option {
        let label: String
        let detail: String
    }
    let id: String
    let title: String
    let text: String
    let options: [Option]
    let allowsOther: Bool
    let secret: Bool
}

struct ReviewFormField {
    let id: String
    let question: ReviewQuestion
    let type: String
    let options: [String]
}

struct LiveReview {
    static let permissionHookMethod = "gptdragon/permissionHook"
    static let nativeApprovalMethod = "gptdragon/nativeApproval"
    static let nativeQuestionMethod = "gptdragon/nativeQuestion"
    static let antigravityApprovalMethod = "perch/antigravityApproval"
    static let antigravityQuestionMethod = "perch/antigravityQuestion"
    static let noticeMethod = "gptdragon/reviewNotice"
    let thread: String
    let owner: String
    let request: Any
    let requestKey: String
    let method: String
    let payload: [String: Any]

    enum Kind {
        case decision(title: String, detail: String, allowed: [String], route: String)
        case permissions(detail: String, grants: [String: Any])
        case questions([ReviewQuestion])
        case computerUse(message: String, detail: String)
        case form(message: String, fields: [ReviewFormField])
        case native
    }

    var key: String { thread + ":" + method + ":" + requestKey }
    func matchesRequest(_ other: LiveReview) -> Bool {
        key == other.key && owner == other.owner && NSDictionary(dictionary: payload).isEqual(to: other.payload)
    }
    var isQuestion: Bool {
        ["item/tool/requestUserInput", "item/tool/requestOptionPicker", "gptdragon/asyncQuestions",
         Self.nativeQuestionMethod, Self.antigravityQuestionMethod].contains(method) ||
            (method == Self.noticeMethod && payload["question"] as? Bool == true)
    }
    var canRespondInPet: Bool {
        if case .native = kind { return false }
        return true
    }
    var presentationTitle: String {
        if isQuestion { return "需要回答" }
        switch method {
        case "item/commandExecution/requestApproval", "execCommandApproval":
            return payload["networkApprovalContext"] is [String: Any] ? "访问网络" : "运行命令"
        case "item/fileChange/requestApproval", "applyPatchApproval": return "修改文件"
        case Self.permissionHookMethod: return payload["type"] as? String == "read" ? "读取文件" : "运行命令"
        case "item/permissions/requestApproval":
            if let files = (payload["permissions"] as? [String: Any])?["fileSystem"] as? [String: Any] {
                let entries = (files["entries"] as? [[String: Any]] ?? []).compactMap { $0["access"] as? String }
                let read = !(files["read"] as? [String] ?? []).isEmpty || entries.contains("read")
                let write = !(files["write"] as? [String] ?? []).isEmpty || entries.contains("write")
                if read && write { return "读取和写入文件" }
                if write { return "写入文件" }
                if read { return "读取文件" }
                return "文件系统权限"
            }
            return "请求权限"
        case Self.noticeMethod:
            switch payload["requestKind"] as? String {
            case "command": return "运行命令"
            case "permissions": return payload["title"] as? String ?? "请求权限"
            default: return payload["title"] as? String ?? "需要处理的请求"
            }
        case Self.nativeApprovalMethod, Self.antigravityApprovalMethod:
            let title = payload["title"] as? String ?? ""
            if title.contains("命令") || title.localizedCaseInsensitiveContains("command") { return "运行命令" }
            if title.contains("查看") || title.contains("读取") || title.localizedCaseInsensitiveContains("read") { return "读取文件" }
            if title.contains("修改") || title.contains("编辑") { return "修改文件" }
            return title.isEmpty ? "需要审批" : title
        case "mcpServer/elicitation/request": return "工具请求"
        default: return "需要处理的请求"
        }
    }
    var asyncQuestionMessageIDs: [String] {
        if method == Self.nativeQuestionMethod, let id = payload["messageId"] as? String { return [id] }
        if method == Self.noticeMethod, isQuestion, let id = payload["messageId"] as? String { return [id] }
        guard method == "gptdragon/asyncQuestions", let questions = payload["questions"] as? [[String: Any]] else { return [] }
        return questions.compactMap { question in
            guard let id = question["id"] as? String,
                  let parts = (try? JSONSerialization.jsonObject(with: Data(id.utf8))) as? [Any],
                  parts.count == 3, parts[0] as? String == "request_user_input_async" else { return nil }
            return parts[1] as? String
        }
    }

    static func decode(_ row: [String: Any], thread: String, owner: String, requestThread: String? = nil) -> LiveReview? {
        guard let method = row["method"] as? String, let params = row["params"] as? [String: Any],
              let id = row["id"],
              row["completed"] as? Bool != true else { return nil }
        let reportedThread = params["threadId"] as? String ?? params["conversationId"] as? String ?? thread
        guard reportedThread == thread || reportedThread == requestThread else { return nil }
        let identity: String
        if let value = id as? String, !value.isEmpty { identity = "s:" + value }
        else if let value = id as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() { identity = "n:" + value.stringValue }
        else { return nil }
        return LiveReview(thread: thread, owner: owner, request: id, requestKey: identity, method: method, payload: params)
    }

    var kind: Kind {
        switch method {
        case Self.nativeApprovalMethod, Self.antigravityApprovalMethod:
            guard let title = payload["title"] as? String, let details = payload["details"] as? [String],
                  let allowed = payload["allowed"] as? [String] else { return .native }
            return .decision(title: title, detail: details.joined(separator: "\n"), allowed: allowed, route: "")
        case Self.permissionHookMethod:
            guard let details = payload["details"] as? [String], let type = payload["type"] as? String else { return .native }
            let title = type == "read" ? "允许读取以下位置？" : "允许运行此命令？"
            return .decision(title: title, detail: details.joined(separator: "\n"),
                             allowed: ["accept", "decline", "cancel"], route: "")
        case "item/commandExecution/requestApproval":
            let title: String
            var detail: [String] = []
            if let network = payload["networkApprovalContext"] as? [String: Any],
               let host = network["host"] as? String, !host.isEmpty {
                title = "允许网络访问？"
                detail.append(host)
                if let proto = network["protocol"] as? String { detail.append(proto) }
            } else if let command = payload["command"] as? String, !command.isEmpty {
                title = "允许运行此命令？"
                detail.append(command)
                if let cwd = payload["cwd"] as? String { detail.append(cwd) }
            } else if let reason = payload["reason"] as? String, !reason.isEmpty {
                title = "允许执行此操作？"
            } else { return .native }
            if let reason = payload["reason"] as? String { detail.append(reason) }
            if let permissions = payload["additionalPermissions"], !(permissions is NSNull) {
                guard JSONSerialization.isValidJSONObject(permissions),
                      let encoded = try? JSONSerialization.data(withJSONObject: permissions, options: [.prettyPrinted, .sortedKeys]),
                      let text = String(data: encoded, encoding: .utf8) else { return .native }
                detail.append("本次请求的额外权限\n" + text)
            }
            guard detail.joined().count <= 65_536 else { return .native }
            let supported = payload["kind"] as? String == "humanCommand"
                ? ["accept", "decline", "cancel"] : ["accept", "acceptForSession", "decline", "cancel"]
            let advertised: [String]
            if let raw = payload["availableDecisions"], !(raw is NSNull) {
                guard let choices = raw as? [Any] else { return .native }
                advertised = choices.compactMap { $0 as? String }
            } else {
                advertised = ["accept", "decline", "cancel"]
            }
            let allowed = supported.filter(advertised.contains)
            guard !allowed.isEmpty else { return .native }
            return .decision(title: title, detail: detail.joined(separator: "\n"), allowed: allowed,
                             route: "thread-follower-command-approval-decision")
        case "item/fileChange/requestApproval":
            var detail = payload["reason"] as? String ?? "请确认 Codex 对话中列出的文件修改。"
            if let root = payload["grantRoot"] as? String, !root.isEmpty {
                detail += "\n请求的写入范围\n" + root
            }
            // Show the request supplied by Codex and leave the full diff available in its chat.
            guard detail.count <= 65_536 else { return .native }
            return .decision(title: "允许修改文件？", detail: detail,
                             allowed: ["accept", "decline", "cancel"],
                             route: "thread-follower-file-approval-decision")
        case "item/permissions/requestApproval":
            guard let requested = payload["permissions"] as? [String: Any],
                  Set(requested.keys).isSubset(of: ["network", "fileSystem"]) else { return .native }
            var grants: [String: Any] = [:]
            var detail: [String] = []
            if let raw = requested["network"], !(raw is NSNull) {
                guard let network = raw as? [String: Any], Set(network.keys) == ["enabled"],
                      let enabled = network["enabled"] as? NSNumber, CFGetTypeID(enabled) == CFBooleanGetTypeID()
                else { return .native }
                if enabled.boolValue {
                    grants["network"] = ["enabled": true]
                    detail.append("网络访问")
                }
            }
            if let raw = requested["fileSystem"], !(raw is NSNull) {
                guard let files = raw as? [String: Any],
                      Set(files.keys).isSubset(of: ["read", "write", "entries", "globScanMaxDepth"]) else { return .native }
                var displayedFiles: [String] = []
                for (field, label) in [("read", "读取"), ("write", "写入")] {
                    guard let value = files[field], !(value is NSNull) else { continue }
                    guard let paths = value as? [String], paths.count <= 128,
                          paths.allSatisfy({ $0.hasPrefix("/") && $0.count <= 4096 && $0.rangeOfCharacter(from: .newlines) == nil })
                    else { return .native }
                    displayedFiles += paths.map { label + " " + $0 }
                }
                if let rawEntries = files["entries"], !(rawEntries is NSNull) {
                    guard let entries = rawEntries as? [[String: Any]], entries.count <= 128 else { return .native }
                    for entry in entries {
                        guard let access = entry["access"] as? String, ["read", "write", "deny"].contains(access),
                              let path = entry["path"] as? [String: Any], path["type"] as? String == "path",
                              let name = path["path"] as? String, name.hasPrefix("/"), name.count <= 4096,
                              name.rangeOfCharacter(from: .newlines) == nil else { return .native }
                        let label = access == "read" ? "读取" : access == "write" ? "写入" : "排除"
                        displayedFiles.append(label + " " + name)
                    }
                }
                if !displayedFiles.isEmpty {
                    grants["fileSystem"] = files
                    detail += displayedFiles
                }
            }
            if let reason = payload["reason"] as? String, !reason.isEmpty { detail.append(reason) }
            guard !grants.isEmpty, detail.joined().count <= 65_536 else { return .native }
            return .permissions(detail: detail.joined(separator: "\n"), grants: grants)
        case "item/tool/requestUserInput", "gptdragon/asyncQuestions", Self.nativeQuestionMethod, Self.antigravityQuestionMethod:
            guard let rows = payload["questions"] as? [[String: Any]], (1...20).contains(rows.count) else { return .native }
            let questions: [ReviewQuestion] = rows.compactMap { row in
                guard let id = row["id"] as? String, !id.isEmpty,
                      let question = row["question"] as? String, question.count <= 8000 else { return nil }
                let options = (row["options"] as? [[String: Any]] ?? []).compactMap { option -> ReviewQuestion.Option? in
                    guard let label = option["label"] as? String, !label.isEmpty, label.count <= 1000 else { return nil }
                    return .init(label: label, detail: option["description"] as? String ?? "")
                }
                guard options.count <= 64, options.allSatisfy({ $0.detail.count <= 4000 }),
                      options.count == (row["options"] as? [[String: Any]] ?? []).count,
                      Set(options.map(\.label)).count == options.count else { return nil }
                return ReviewQuestion(id: id, title: row["header"] as? String ?? "", text: question, options: options,
                                      allowsOther: row["isOther"] as? Bool == true || options.isEmpty,
                                      secret: row["isSecret"] as? Bool == true)
            }
            guard questions.count == rows.count, Set(questions.map(\.id)).count == questions.count else { return .native }
            return .questions(questions)
        case "mcpServer/elicitation/request":
            if let form = simpleForm { return form }
            // Computer Use's application confirmation has a known, narrowly scoped
            // schema. Other elicitations can contain forms, authentication or
            // execution-bound approvals and must remain in Codex.
            guard payload["mode"] as? String == "form",
                  let schema = payload["requestedSchema"] as? [String: Any],
                  schema["type"] as? String == "object",
                  let properties = schema["properties"] as? [String: Any], properties.isEmpty,
                  (schema["required"] as? [String] ?? []).isEmpty,
                  let meta = payload["_meta"] as? [String: Any],
                  meta["codex_approval_kind"] as? String == "mcp_tool_call",
                  meta["connector_id"] as? String == "computer-use",
                  let persist = meta["persist"] as? [String], persist.contains("session"),
                  let tool = meta["tool_name"] as? String, !tool.isEmpty, tool.count <= 120,
                  let params = meta["tool_params"] as? [String: Any], Set(params.keys) == ["app"],
                  let app = params["app"] as? String, !app.isEmpty, app.count <= 300,
                  let display = meta["tool_params_display"] as? [[String: Any]], display.count == 1,
                  display[0]["name"] as? String == "app",
                  let appName = display[0]["value"] as? String, !appName.isEmpty, appName.count <= 200,
                  let message = payload["message"] as? String, !message.isEmpty, message.count <= 600 else { return .native }
            var detail = "应用：\(appName)\n标识：\(app)\n操作：\(tool)"
            if let subtitle = meta["subtitle"] as? String, !subtitle.isEmpty {
                guard subtitle.count <= 400 else { return .native }
                detail += "\n" + subtitle
            }
            if meta["riskLevel"] as? String == "high" { detail += "\n高风险操作" }
            return .computerUse(message: message, detail: detail)
        default: return .native
        }
    }

    private var simpleForm: Kind? {
        guard ["form", "openai/form"].contains(payload["mode"] as? String ?? ""),
              let message = payload["message"] as? String, !message.isEmpty, message.count <= 8000,
              let schema = payload["requestedSchema"] as? [String: Any],
              schema["type"] as? String == "object",
              let properties = schema["properties"] as? [String: [String: Any]], properties.count <= 20,
              let required = schema["required"] as? [String] ?? (properties.isEmpty ? [] : nil),
              Set(required) == Set(properties.keys),
              Set(schema.keys).isSubset(of: ["type", "properties", "required", "title", "description", "additionalProperties"])
        else { return nil }
        // Keep Computer Use's explicitly session-scoped application confirmation on its existing route.
        if let meta = payload["_meta"] as? [String: Any],
           meta["connector_id"] as? String == "computer-use" { return nil }
        var fields = [ReviewFormField]()
        for id in required {
            guard let property = properties[id], let type = property["type"] as? String,
                  Set(property.keys).isSubset(of: ["type", "title", "description", "enum", "default"]),
                  ["string", "boolean"].contains(type) else { return nil }
            let options: [String]
            if type == "boolean" { options = ["是", "否"] }
            else if let values = property["enum"] as? [String], !values.isEmpty,
                    values.count <= 64, Set(values).count == values.count { options = values }
            else if property["enum"] == nil { options = [] }
            else { return nil }
            let title = property["title"] as? String ?? id
            let description = property["description"] as? String ?? ""
            guard id.count <= 240, title.count <= 1000, description.count <= 8000 else { return nil }
            fields.append(ReviewFormField(id: id, question: ReviewQuestion(id: id, title: title,
                text: description.isEmpty ? title : title + "\n" + description,
                options: options.map { .init(label: $0, detail: "") }, allowsOther: options.isEmpty, secret: false),
                type: type, options: options))
        }
        let source = payload["serverName"] as? String
        var detail = (source.map { $0 + "\n" } ?? "") + message
        if let meta = payload["_meta"] as? [String: Any] {
            if let name = meta["tool_name"] as? String { detail += "\n工具 " + name }
            if let params = meta["tool_params"], JSONSerialization.isValidJSONObject(params),
               let encoded = try? JSONSerialization.data(withJSONObject: params, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: encoded, encoding: .utf8) { detail += "\n" + text }
            if meta["riskLevel"] as? String == "high" { detail += "\n高风险操作" }
        }
        guard detail.count <= 65_536 else { return nil }
        return .form(message: detail, fields: fields)
    }

    func response(decision: String) -> (String, [String: Any])? {
        guard method != Self.nativeApprovalMethod else { return nil }
        switch kind {
        case let .decision(_, _, allowed, route) where allowed.contains(decision):
            return (route, ["conversationId": thread, "requestId": request, "decision": decision])
        case let .permissions(_, grants) where ["accept", "decline"].contains(decision):
            let response: [String: Any] = ["permissions": decision == "accept" ? grants : [:], "scope": "turn"]
            return ("thread-follower-permissions-request-approval-response",
                    ["conversationId": thread, "requestId": request, "response": response])
        case .computerUse where ["acceptForSession", "decline"].contains(decision):
            let accepted = decision == "acceptForSession"
            let response: [String: Any] = ["action": accepted ? "accept" : "decline",
                                           "content": accepted ? [:] : NSNull(),
                                           "_meta": accepted ? ["persist": "session"] : NSNull()]
            return ("thread-follower-submit-mcp-server-elicitation-response",
                    ["conversationId": thread, "requestId": request, "response": response])
        case .form(_, let fields) where ["accept", "decline", "cancel"].contains(decision):
            guard decision != "accept" || fields.isEmpty else { return nil }
            return elicitation(action: decision == "accept" ? "accept" : decision == "decline" ? "decline" : "cancel",
                               content: decision == "accept" ? [:] : nil)
        default:
            return nil
        }
    }

    func response(answers: [String: String]) -> (String, [String: Any])? {
        guard method != Self.nativeQuestionMethod else { return nil }
        if case let .form(_, fields) = kind {
            guard !fields.isEmpty, answers.count == fields.count else { return nil }
            var content = [String: Any]()
            for field in fields {
                guard let value = answers[field.id], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      value.utf8.count <= 4096, field.options.isEmpty || field.options.contains(value) else { return nil }
                if field.type == "boolean" { content[field.id] = value == "是" }
                else { content[field.id] = value }
            }
            return elicitation(action: "accept", content: content)
        }
        guard case let .questions(questions) = kind, answers.count == questions.count else { return nil }
        if method == "gptdragon/asyncQuestions" {
            var replies = [[String: String]]()
            for question in questions {
                guard let answer = answers[question.id], !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      answer.utf8.count <= 4096 else { return nil }
                replies.append(["questionItemId": question.id, "question": question.text, "answer": answer])
            }
            guard let data = try? JSONSerialization.data(withJSONObject: replies, options: [.sortedKeys, .withoutEscapingSlashes]),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            let messageID = UUID().uuidString
            let reply = "<send_user_message_question_reply>\n" + text + "\n</send_user_message_question_reply>"
            let restore: [String: Any] = ["id": messageID, "text": reply,
                "createdAt": Int(Date().timeIntervalSince1970 * 1000),
                "context": ["prompt": reply, "workspaceRoots": [], "addedFiles": [],
                    "fileAttachments": [], "imageAttachments": [], "commentAttachments": [], "ideContext": NSNull()]]
            return ("thread-follower-steer-turn", ["conversationId": thread,
                "clientUserMessageId": messageID,
                "input": [["type": "text", "text": reply, "text_elements": []]],
                "attachments": [], "additionalContext": [:], "toolOutput": NSNull(),
                "restoreMessage": restore])
        }
        var encoded: [String: [String: [String]]] = [:]
        for q in questions {
            guard let value = answers[q.id], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  value.utf8.count <= 4096, q.allowsOther || q.options.contains(where: { $0.label == value }) else { return nil }
            encoded[q.id] = ["answers": [value]]
        }
        return ("thread-follower-submit-user-input", ["conversationId": thread, "requestId": request,
                                                      "response": ["answers": encoded]])
    }

    func acceptsAnswers(_ answers: [String: String]) -> Bool {
        guard method == Self.nativeQuestionMethod else { return response(answers: answers) != nil }
        guard case let .questions(questions) = kind, questions.count == 1, answers.count == 1,
              let question = questions.first, let answer = answers[question.id] else { return false }
        return question.options.contains { $0.label == answer }
    }

    private func elicitation(action: String, content: [String: Any]?) -> (String, [String: Any]) {
        ("thread-follower-submit-mcp-server-elicitation-response",
         ["conversationId": thread, "requestId": request,
          "response": ["action": action, "content": content as Any? ?? NSNull(), "_meta": NSNull()]])
    }
}

// Asynchronous questions live on agent messages rather than in state.requests.
// Keep only unanswered questions from an active turn, including canonical history.
enum AsyncReviewRequests {
    struct Question {
        let messageID: String
        let id: String
        let title: String
        let options: [String]
    }

    static func pending(in state: [String: Any]) -> [[String: Any]] {
        var turns = state["turns"] as? [[String: Any]] ?? []
        if let history = (state["turnHistory"] as? [String: Any])?["history"] as? [String: Any],
           let entities = history["entitiesByKey"] as? [String: [String: Any]] {
            turns += entities.keys.sorted().compactMap { entities[$0] }
        }
        var itemsByTurn = [String: [[String: Any]]]()
        for turn in turns where turn["status"] as? String == "inProgress" {
            guard let id = turn["turnId"] as? String, let items = turn["items"] as? [[String: Any]] else { continue }
            itemsByTurn[id, default: []] += items
        }
        var requests = [[String: Any]]()
        for turnID in itemsByTurn.keys.sorted() {
            let questions: [[String: Any]] = unanswered(in: itemsByTurn[turnID] ?? []).map { question in
                ["id": question.id, "question": question.title, "isOther": true,
                 "options": question.options.map { ["label": $0, "description": ""] }]
            }
            if !questions.isEmpty {
                let identity = questions.compactMap { $0["id"] as? String }.joined(separator: "|")
                requests.append(["id": "async:" + turnID + ":" + identity, "method": "gptdragon/asyncQuestions",
                                 "params": ["turnId": turnID, "questions": questions]])
            }
        }
        return requests
    }

    static func unanswered(in items: [[String: Any]]) -> [Question] {
        let answered = answers(in: items)
        var seen = Set<String>()
        var questions = [Question]()
        for item in items where item["type"] as? String == "agentMessage" {
            guard let id = item["id"] as? String,
                  let rows = item["questions"] as? [[String: Any]] else { continue }
            for (index, row) in rows.enumerated() {
                guard let data = try? JSONSerialization.data(withJSONObject: ["request_user_input_async", id, index], options: [.withoutEscapingSlashes]),
                      let key = String(data: data, encoding: .utf8), answered[key] == nil, seen.insert(key).inserted,
                      let title = row["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                questions.append(Question(messageID: id, id: key, title: title, options: row["options"] as? [String] ?? []))
            }
        }
        return questions
    }

    static func answers(in items: [[String: Any]]) -> [String: String] {
        var answers = [String: String]()
        for item in items {
            for reply in replies(in: item) {
                if let id = reply["questionItemId"] as? String, let answer = reply["answer"] as? String {
                    answers[id] = answer
                }
            }
        }
        return answers
    }

    private static func replies(in item: [String: Any]) -> [[String: Any]] {
        let type = item["type"] as? String
        guard type == "userMessage" || (type == "steeringUserMessage" &&
            (item["status"] as? String == "accepted" || item["steerAcknowledged"] as? Bool == true)),
              let content = (item["content"] ?? item["input"]) as? [[String: Any]] else { return [] }
        let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        let opening = "<send_user_message_question_reply>"
        let closing = "</send_user_message_question_reply>"
        guard let start = text.range(of: opening, options: .backwards),
              let end = text.range(of: closing, range: start.upperBound..<text.endIndex),
              let data = String(text[start.upperBound..<end.lowerBound]).data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) else { return [] }
        return value as? [[String: Any]] ?? (value as? [String: Any]).map { [$0] } ?? []
    }

    static func changesQuestions(_ patch: [String: Any]) -> Bool {
        guard let path = patch["path"] as? [Any], let root = path.first as? String,
              ["turns", "turnHistory"].contains(root) else { return false }
        if path.contains(where: { $0 as? String == "questions" }) { return true }
        if path.last as? String == "status", (root == "turns" && path.count == 3 || root == "turnHistory" && path.count == 5) { return true }
        guard let value = patch["value"] as? [String: Any] else { return false }
        if let type = value["type"] as? String {
            if type == "agentMessage" { return value["questions"] != nil }
            if ["userMessage", "steeringUserMessage"].contains(type) { return true }
        }
        return value["items"] != nil
    }
}

// The desktop's same-user window coordination channel. A length-prefixed frame
// is decoded transiently. Only the selected conversation's pending requests survive.
protocol ReviewTransport: AnyObject {
    var received: (([String: Any]) -> Void)? { get set }
    var disconnected: (() -> Void)? { get set }
    func start(path: String, initializationID: String)
    func send(_ object: [String: Any])
    func stop()
}

final class ReviewSocket: ReviewTransport {
    private let queue = DispatchQueue(label: "local.gptdragon.review-socket", qos: .utility)
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var buffer = Data()
    // A long Codex conversation can produce a snapshot much larger than 8 MB.
    // Keep a bounded ceiling, but allow realistic desktop conversation snapshots.
    private let limit = 128 * 1024 * 1024
    var received: (([String: Any]) -> Void)?
    var disconnected: (() -> Void)?

    func start(path: String, initializationID: String) {
        queue.async { [weak self] in self?.connect(path, initializationID: initializationID) }
    }

    func send(_ object: [String: Any]) {
        queue.async { [weak self] in
            guard let self, self.fd >= 0,
                  let data = try? JSONSerialization.data(withJSONObject: object), data.count <= self.limit else { return }
            var length = UInt32(data.count).littleEndian
            var frame = withUnsafeBytes(of: &length) { Data($0) }
            frame.append(data)
            let ok = frame.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return false }
                var written = 0
                while written < raw.count {
                    let n = Darwin.send(self.fd, base.advanced(by: written), raw.count - written, 0)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { return false }
                    written += n
                }
                return true
            }
            if !ok {
                self.close()
            }
        }
    }

    func stop() { queue.async { self.close() } }

    private func connect(_ path: String, initializationID: String) {
        var address = sockaddr_un()
        let bytes = Array(path.utf8CString)
        var info = stat()
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path),
              lstat(path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK,
              info.st_mode & 0o077 == 0 else {
                  close(); return }
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { close(); return }
        var one: Int32 = 1
        var deadline = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &deadline, socklen_t(MemoryLayout.size(ofValue: deadline)))
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = UInt8(bitPattern: byte) }
        }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard status == 0, getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            close(); return }
        let descriptor = fd
        let event = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        event.setCancelHandler { Darwin.close(descriptor) }
        event.setEventHandler { [weak self] in self?.readFrame() }
        source = event
        event.resume()
        send(["type": "request", "requestId": initializationID, "sourceClientId": "initializing-client", "version": 0,
              "method": "initialize", "params": ["clientType": "gptdragon"]])
    }

    private func readFrame() {
        var chunk = [UInt8](repeating: 0, count: 16384)
        let length = chunk.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, $0.count, 0) }
        if length < 0, errno == EINTR { return }
        guard length > 0 else {
            close(); return }
        buffer.append(contentsOf: chunk.prefix(length))
        while buffer.count >= 4 {
            let n = buffer.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard n > 0, n <= limit else {
                close(); return }
            guard buffer.count >= n + 4 else { return }
            let json = buffer.subdata(in: 4 ..< n + 4)
            // Release a large snapshot's backing storage once it has been consumed.
            if n > 8 * 1024 * 1024 { buffer = Data(buffer.dropFirst(n + 4)) }
            else { buffer.removeSubrange(0 ..< n + 4) }
            guard let message = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { continue }
            // Only project types that we handle. An unrelated thread is never
            // displayed or used to send a response.
            received?(message)
        }
    }

    private func close() {
        if let source { source.cancel() }
        else if fd >= 0 { Darwin.close(fd) }
        source = nil
        fd = -1
        buffer = Data()
        disconnected?()
    }
}

final class ReviewBridge {
    private let makeTransport: () -> ReviewTransport
    private var socket: ReviewTransport?
    private var client: String?
    private var initializeID: String?
    private var streams: [String: (owner: String, revision: Int)] = [:]

    init(makeTransport: @escaping () -> ReviewTransport = { ReviewSocket() }) {
        self.makeTransport = makeTransport
    }
    private var wanted: Set<String> = []
    private var aliases: [String: String] = [:]
    private var followed: Set<String> = []
    private var byThread: [String: [LiveReview]] = [:]
    private var refreshing: Set<String> = []
    private var sent: Set<String> = []
    private var awaiting: [String: LiveReview] = [:]
    private var failedSubmissions: [String: LiveReview] = [:]
    private var generation = UUID()
    private(set) var status = "本机连接未启用"
    private(set) var successRevision = 0
    var inFlightCount: Int { awaiting.count }
    var isRefreshingRequests: Bool { !refreshing.isEmpty }
    var didChange: (() -> Void)?
    var isEnabled: Bool { socket != nil }
    var isReady: Bool { client != nil }
    var reviews: [LiveReview] {
        byThread.keys.sorted().flatMap { byThread[$0] ?? [] }.filter { !sent.contains($0.key) }
    }

    func requiresHandoff(_ review: LiveReview) -> Bool {
        failedSubmissions[review.key]?.matchesRequest(review) == true
    }

    func start(path: String) {
        guard socket == nil else { return }
        let token = UUID()
        generation = token
        status = "正在连接本机 Codex…"
        let transport = makeTransport()
        let id = UUID().uuidString
        initializeID = id
        transport.received = { [weak self] message in
            let projected = Self.project(message)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.consume(projected)
            }
        }
        transport.disconnected = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.reset(status: "本机连接不可用，可回到 Codex 处理")
            }
        }
        socket = transport
        didChange?()
        transport.start(path: path, initializationID: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.generation == token, self.client == nil else { return }
            self.reset(status: "连接超时，可回到 Codex 处理")
        }
    }

    func stop() { reset(status: "本机连接未启用") }

    private func reset(status: String) {
        generation = UUID()
        socket?.stop()
        socket = nil
        client = nil
        initializeID = nil
        streams.removeAll()
        followed.removeAll()
        byThread.removeAll()
        refreshing.removeAll()
        awaiting.removeAll()
        sent.removeAll()
        failedSubmissions.removeAll()
        self.status = status
        didChange?()
    }

    private static func project(_ message: [String: Any]) -> [String: Any] {
        guard message["method"] as? String == "thread-stream-state-changed",
              var params = message["params"] as? [String: Any],
              var change = params["change"] as? [String: Any] else { return message }
        if change["type"] as? String == "snapshot",
           let state = change["conversationState"] as? [String: Any] {
            if let requests = state["requests"] as? [[String: Any]] {
                change["conversationState"] = ["requests": requests + AsyncReviewRequests.pending(in: state)]
            } else {
                change["conversationState"] = ["requests": NSNull()]
            }
        } else if let patches = change["patches"] as? [[String: Any]] {
            change["questionsChanged"] = patches.contains(where: AsyncReviewRequests.changesQuestions)
            change["patches"] = patches.map { patch in
                guard let path = patch["path"] as? [Any], path.first as? String == "requests" else {
                    return ["op": patch["op"] ?? NSNull(), "path": patch["path"] ?? NSNull()]
                }
                return patch
            }
        }
        params["change"] = change
        var projected = message
        projected["params"] = params
        return projected
    }

    func hasCurrentReviewState(for thread: String) -> Bool {
        isReady && streams[thread] != nil && !refreshing.contains(thread) &&
            !awaiting.values.contains { $0.thread == thread }
    }

    func watch(_ threads: [String], aliases: [String: String] = [:]) {
        let next = Set(threads.prefix(16).filter { UUID(uuidString: $0) != nil })
        let nextAliases = aliases.filter { next.contains($0.key) && UUID(uuidString: $0.value) != nil }
        let changed = next.intersection(wanted).filter { self.aliases[$0] != nextAliases[$0] }
        guard wanted != next || self.aliases != nextAliases else { return }
        wanted = next
        self.aliases = nextAliases
        sync()
        for id in changed {
            byThread[id] = nil
            failedSubmissions = failedSubmissions.filter { $0.value.thread != id }
            follow(id, true)
        }
    }

    private func sync() {
        guard client != nil else { return }
        let removed = followed.subtracting(wanted)
        for id in removed {
            follow(id, false)
            byThread[id] = nil
            streams[id] = nil
            refreshing.remove(id)
            failedSubmissions = failedSubmissions.filter { $0.value.thread != id }
        }
        for id in wanted.subtracting(followed) { follow(id, true) }
        followed = wanted
        if !removed.isEmpty { didChange?() }
    }

    private func follow(_ id: String, _ following: Bool) {
        guard let client else { return }
        socket?.send(["type": "broadcast", "method": "thread-stream-following-changed", "version": 1,
                      "sourceClientId": client, "params": ["conversationId": id, "hostId": "local", "following": following]])
    }

    private func consume(_ message: [String: Any]) {
        if message["type"] as? String == "client-discovery-request",
           let id = message["requestId"] as? String {
            socket?.send(["type": "client-discovery-response", "requestId": id, "response": ["canHandle": false]])
            return
        }
        if message["type"] as? String == "response" {
            if client == nil, let initializeID, message["requestId"] as? String == initializeID,
               message["method"] as? String == "initialize",
               message["resultType"] as? String == "success",
               let id = (message["result"] as? [String: Any])?["clientId"] as? String,
               UUID(uuidString: id) != nil {
                client = id
                status = "已连接本机 Codex"
                sync()
                didChange?()
            } else if let id = message["requestId"] as? String, let pending = awaiting.removeValue(forKey: id) {
                if message["resultType"] as? String == "success", message["handledByClientId"] as? String == pending.owner {
                    status = "已提交到 Codex"
                    successRevision += 1
                } else {
                    sent.remove(pending.key)
                    failedSubmissions[pending.key] = pending
                    status = "Codex 未确认提交，请在原版核对"
                    follow(pending.thread, true)
                }
                didChange?()
            }
            return
        }
        guard client != nil, message["type"] as? String == "broadcast",
              let method = message["method"] as? String else { return }
        let params = message["params"] as? [String: Any] ?? [:]
        if method == "ipc-connection-reset" {
            reset(status: "本机连接已重置，正在等待重连")
            return
        }
        if method == "client-status-changed", params["status"] as? String == "disconnected",
           let owner = params["clientId"] as? String {
            let lost = streams.keys.filter { streams[$0]?.owner == owner }
            for id in lost {
                byThread[id] = nil
                streams[id] = nil
                refreshing.remove(id)
                follow(id, true)
            }
            if !lost.isEmpty { didChange?() }
            return
        }
        guard params["hostId"] as? String == "local",
              let id = params["conversationId"] as? String, wanted.contains(id),
              let owner = message["sourceClientId"] as? String, UUID(uuidString: owner) != nil else { return }
        if method == "thread-stream-following-status-requested", message["version"] as? Int == 1 {
            // A newly resumed Codex owner can ask existing followers to announce again.
            follow(id, true)
            return
        }
        // Both stream versions carry the pending requests in conversationState.requests.
        guard method == "thread-stream-state-changed",
              let version = message["version"] as? Int, [11, 13].contains(version),
              let change = params["change"] as? [String: Any], let revision = change["revision"] as? Int else { return }
        let stream = streams[id]
        if change["type"] as? String == "snapshot",
           let state = change["conversationState"] as? [String: Any],
           let requests = state["requests"] as? [[String: Any]] {
            guard revision >= (stream?.owner == owner ? stream?.revision ?? 0 : 0) else { return }
            streams[id] = (owner, revision)
            let old = byThread[id] ?? []
            let decoded = requests.prefix(128).compactMap { LiveReview.decode($0, thread: id, owner: owner, requestThread: aliases[id]) }
            byThread[id] = decoded
            failedSubmissions = failedSubmissions.filter { _, failed in
                failed.thread != id || decoded.contains(where: failed.matchesRequest)
            }
            let wasRefreshing = refreshing.remove(id) != nil
            let present = Set(decoded.map(\.key))
            for review in old where review.owner != owner || !present.contains(review.key) { sent.remove(review.key) }
            if old.map(\.key) != decoded.map(\.key) || !decoded.isEmpty || wasRefreshing { didChange?() }
        } else if change["type"] as? String == "patches",
                  let patches = change["patches"] as? [[String: Any]] {
            guard stream == nil || stream?.owner == owner else { return }
            let needsRefresh = stream == nil || change["baseRevision"] as? Int != stream?.revision
                || change["questionsChanged"] as? Bool == true
                || patches.contains { patch in
                    guard let path = patch["path"] as? [Any] else { return true }
                    return path.isEmpty || path.first as? String == "requests"
                }
            if needsRefresh, refreshing.insert(id).inserted {
                byThread[id] = nil
                follow(id, true)
                didChange?()
            } else if !needsRefresh {
                streams[id] = (owner, revision)
            }
        }
    }

    func submit(_ review: LiveReview, decision: String) {
        submit(review, response: review.response(decision: decision))
    }
    func submit(_ review: LiveReview, answers: [String: String]) {
        submit(review, response: review.response(answers: answers))
    }

    private func submit(_ review: LiveReview, response: (String, [String: Any])?) {
        guard !requiresHandoff(review) else { return }
        guard let client, let response,
              let current = byThread[review.thread]?.first(where: { $0.key == review.key }),
              current.matchesRequest(review),
              sent.insert(review.key).inserted else {
            status = "请求已更新，请在 Codex 核对"
            didChange?()
            return
        }
        let id = UUID().uuidString
        awaiting[id] = review
        status = "正在提交给 Codex…"
        socket?.send(["type": "request", "method": response.0, "requestId": id, "sourceClientId": client,
                      "targetClientId": review.owner, "version": 1, "timeoutMs": 5000, "params": response.1])
        didChange?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, let pending = self.awaiting.removeValue(forKey: id) else { return }
            self.sent.remove(pending.key)
            self.failedSubmissions[pending.key] = pending
            self.follow(pending.thread, true)
            self.status = "提交未获确认，请在 Codex 核对"
            self.didChange?()
        }
    }
}
