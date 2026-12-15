import Foundation
import Darwin

final class PermissionHookBridge {
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failedSubmissions = Set<String>()
    private(set) var ready = false
    private(set) var reviews: [LiveReview] = []
    private(set) var status = "等待 Hook 审批"
    var onChange: (() -> Void)?
    var onSent: (() -> Void)?

    func start() {
        guard process == nil,
              let script = Bundle.main.url(forResource: "permission_hook", withExtension: "py"),
              Bundle.main.object(forInfoDictionaryKey: "GPTDragonPermissionHookEnabled") as? Bool == true else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        task.arguments = [script.path, "serve"]
        let commands = Pipe()
        let events = Pipe()
        task.standardInput = commands
        task.standardOutput = events
        task.standardError = FileHandle.nullDevice
        process = task
        input = commands.fileHandleForWriting
        _ = fcntl(commands.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        events.fileHandleForReading.readabilityHandler = { [weak self, weak task] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                guard let self, let task, self.process === task else { return }
                self.consume(data)
            }
        }
        do {
            try task.run()
        } catch {
            events.fileHandleForReading.readabilityHandler = nil
            consume(Data())
        }
    }

    func requiresHandoff(_ review: LiveReview) -> Bool { failedSubmissions.contains(review.key) }

    func submit(_ review: LiveReview, decision: String) {
        guard reviews.contains(where: { $0.key == review.key }), !requiresHandoff(review) else { return }
        let value: String
        switch decision {
        case "accept": value = "allow"
        case "decline": value = "deny"
        case "cancel": value = "defer"
        default: return
        }
        guard let input, let data = try? JSONSerialization.data(withJSONObject: [
            "id": review.requestKey, "decision": value
        ]) else { return }
        do {
            try input.write(contentsOf: data + Data([10]))
            reviews.removeAll { $0.key == review.key }
            status = value == "defer" ? "已交回 Codex" : "正在返回选择"
        } catch {
            failedSubmissions.insert(review.key)
            status = "未获确认 · 请在 Codex 查看"
        }
        onChange?()
    }

    private func consume(_ data: Data) {
        if data.isEmpty {
            process = nil
            input = nil
            ready = false
            buffer.removeAll()
            reviews.removeAll()
            failedSubmissions.removeAll()
            onChange?()
            return
        }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            guard line.count <= 16_384,
                  let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let kind = event["event"] as? String else { continue }
            switch kind {
            case "ready":
                ready = true
                onChange?()
            case "request":
                guard let id = event["id"] as? String, UUID(uuidString: id) != nil,
                      let thread = event["thread"] as? String, UUID(uuidString: thread) != nil,
                      let type = event["kind"] as? String, ["command", "read"].contains(type),
                      let details = event["details"] as? [String], !details.isEmpty else { continue }
                reviews.append(LiveReview(thread: thread, owner: "permission-hook", request: id,
                                          requestKey: id, method: LiveReview.permissionHookMethod, payload: [
                                              "type": type, "details": details
                                          ]))
                status = "等待审批"
                onChange?()
            case "closed":
                let id = event["id"] as? String
                let before = reviews.count
                reviews.removeAll {
                    guard $0.requestKey == id else { return false }
                    failedSubmissions.remove($0.key)
                    return true
                }
                if before != reviews.count { onChange?() }
            case "sent":
                status = "已交给 Codex Hook"
                onSent?()
            default: break
            }
        }
        if buffer.count > 16_384 { buffer.removeAll() }
    }
}
