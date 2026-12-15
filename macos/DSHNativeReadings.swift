import Foundation

/// Read only status fields from Harness's existing per-session logs. The same
/// reader handles native compressed logs and profiles with compression disabled.
final class DSHNativeReadings {
    static let bundleID = "com.deepseek.dsh"
    static let sessions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh/sessions")
    private static let magic = Data([0x28, 0xb5, 0x2f, 0xfd])
    private static let inputLimit = 1536 * 1024
    private static let retainedOutput = 512 * 1024
    private static let totalOutputLimit = 12 * 1024 * 1024

    private let root: URL
    private var records: [URL: Record] = [:]
    private var launchDate: Date?

    init(sessions: URL = sessions) { root = sessions }

    private struct TurnState {
        var active = false
        var completed = false
        var completedAt: Date?
        var name = ""
        var phase = CompanionTask.State.thinking
        var approvals = Set<String>()
        var questions = Set<String>()

        var status: CompanionTask.State {
            if !approvals.isEmpty { return .approval }
            if !questions.isEmpty { return .question }
            return phase
        }

        mutating func apply(_ bytes: Data) {
            if bytes.range(of: Data("\"turn/".utf8)) == nil &&
                bytes.range(of: Data("\"tool/".utf8)) == nil &&
                bytes.range(of: Data("\"step/start\"".utf8)) == nil &&
                bytes.range(of: Data("\"approval/".utf8)) == nil &&
                bytes.range(of: Data("\"question/".utf8)) == nil &&
                bytes.range(of: Data("\"session/".utf8)) == nil { return }
            guard let row = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
                  let type = row["type"] as? String else { return }
            let data = row["data"] as? [String: Any] ?? [:]
            let approval = data["approvalId"] as? String ?? data["requestId"] as? String ??
                data["id"] as? String ?? data["callId"] as? String
            let question = data["callId"] as? String ?? data["toolCallId"] as? String ??
                data["requestId"] as? String ?? data["id"] as? String
            switch type {
            case "session/title", "session/title-updated":
                if let title = data["title"] as? String, !title.isEmpty { name = String(title.prefix(160)) }
            case "turn/start":
                active = true
                completed = false
                completedAt = nil
                phase = .thinking
                approvals.removeAll()
                questions.removeAll()
            case "turn/end":
                guard active else { break }
                completed = DSHNativeReadings.isSuccessfulEnd(DSHNativeReadings.endReason(data))
                completedAt = completed ? DSHNativeReadings.endDate(row) : nil
                active = false
                approvals.removeAll()
                questions.removeAll()
            case "session/end-seed":
                active = false
                approvals.removeAll()
                questions.removeAll()
            case "step/start":
                if active { phase = .thinking }
            case "tool/call":
                guard active else { return }
                phase = .working
                let tool = data["name"] as? String ?? data["toolName"] as? String ??
                    (data["tool"] as? [String: Any])?["name"] as? String
                if ["ask_user_question", "request_user_input"].contains(tool ?? "") { questions.insert(question ?? "question") }
            case "tool/result":
                guard active else { return }
                if let question { questions.remove(question) }
                questions.remove("question")
            case "approval/asked", "approval/requested":
                if active { approvals.insert(approval ?? "approval") }
            case "approval/decided", "approval/resolved":
                if let approval { approvals.remove(approval) }
                approvals.remove("approval")
            case "question/requested":
                if active { questions.insert(question ?? "question") }
            case "question/resolved":
                if let question { questions.remove(question) }
                questions.remove("question")
            default: break
            }
        }
    }

    static func isSuccessfulEnd(_ reason: String?) -> Bool {
        guard let reason else { return true }
        return ["completed", "normal", "stop", "model_stop", "end_turn", "finished", "done", "success"]
            .contains(reason.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func endReason(_ fields: [String: Any]) -> String? {
        for name in ["reason", "stopReason", "status"] {
            guard let raw = fields[name], !(raw is NSNull) else { continue }
            if let text = raw as? String { return text }
            if let detail = raw as? [String: Any], let kind = detail["kind"] as? String { return kind }
            return "unknown"
        }
        return nil
    }

    static func endDate(_ fields: [String: Any]) -> Date? {
        guard let value = fields["time"] as? Double, value >= 1_000_000_000, value.isFinite else { return nil }
        return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
    }

    private struct Record {
        let byteCount: Int
        let modified: Date
        let state: TurnState
        let atRecordBoundary: Bool
    }

    func tasks(application: URL?, launchedAt: Date?, now: Date = Date(), includeCompletions: Bool = false) -> [CompanionTask] {
        guard let application else { records.removeAll(); launchDate = nil; return [] }
        if launchDate != launchedAt { records.removeAll(); launchDate = launchedAt }
        let fileManager = FileManager.default
        func directories(_ url: URL, limit: Int) -> [URL] {
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
            let entries = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys),
                                                                options: [.skipsHiddenFiles])) ?? []
            return entries.compactMap { entry -> (URL, Date)? in
                guard let values = try? entry.resourceValues(forKeys: keys),
                      values.isDirectory == true, values.isSymbolicLink != true else { return nil }
                return (entry, values.contentModificationDate ?? .distantPast)
            }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
        }

        var found = Set<URL>()
        for workspace in directories(root, limit: 18) {
            for session in directories(workspace, limit: 22) {
                // A session lock file is created by the Harness host. A saved
                // transcript from a previous app launch cannot trigger work.
                let lock = session.appendingPathComponent("session.lock")
                guard fileManager.fileExists(atPath: lock.path) else { continue }
                let archive = ((try? fileManager.contentsOfDirectory(at: session, includingPropertiesForKeys: nil)) ?? [])
                    .compactMap { url -> (URL, Int)? in
                        let name = url.lastPathComponent
                        guard name.range(of: #"^session(?:\.v[0-9]+)?\.jsonl(?:\.zstd)?$"#,
                                         options: .regularExpression) != nil else { return nil }
                        let version = name.split(separator: ".").dropFirst().first
                        return (url, Int(version?.dropFirst() ?? "") ?? 0)
                    }.max { $0.1 < $1.1 }?.0
                if let archive { found.insert(archive) }
            }
        }

        records = records.filter { found.contains($0.key) }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let candidates = found.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let size = values.fileSize, size > 0,
                  let modified = values.contentModificationDate,
                  modified >= (launchedAt?.addingTimeInterval(-3) ?? .distantPast),
                  now.timeIntervalSince(modified) < 1800 || records[url]?.state.active == true else { return nil }
            return (url, size, modified)
        }.sorted { $0.2 > $1.2 }.prefix(12)

        let bundledNode = application.appendingPathComponent("Contents/Resources/runtime/primary-runtime/dependencies/node/bin/node")
        var tasks: [CompanionTask] = []
        for (url, size, modified) in candidates {
            let previous = records[url]
            if previous?.byteCount != size || previous?.modified != modified {
                if let latest = read(url, size: size, modified: modified, previous: previous, node: bundledNode) { records[url] = latest }
            }
            guard let current = records[url], current.state.active || (includeCompletions && current.state.completed) else { continue }
            let name = current.state.name.isEmpty ? "DeepSeek Harness 任务" : current.state.name
            tasks.append(CompanionTask(agent: .dsh, key: url.deletingLastPathComponent().lastPathComponent,
                                       title: name, state: current.state.completed ? .completed : current.state.status,
                                       application: application, completedAt: current.state.completedAt))
        }
        return tasks
    }

    private func read(_ url: URL, size: Int, modified: Date, previous: Record?, node: URL) -> Record? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let compressed = url.pathExtension == "zstd"
        func readBytes(from offset: Int) -> Data? {
            do {
                try handle.seek(toOffset: UInt64(offset))
                return try handle.read(upToCount: size - offset)
            } catch { return nil }
        }
        let start = max(0, size - Self.inputLimit)
        var continued = false
        var payload: Data?
        if let previous, previous.atRecordBoundary, previous.byteCount >= start, previous.byteCount < size,
           let appended = readBytes(from: previous.byteCount) {
            payload = compressed ? Self.decompress(appended, node: node) : appended
            continued = payload != nil
        }
        if payload == nil, let full = readBytes(from: start) {
            // Compressed sessions consist of independently framed zstd records.
            // A cold scan of a long session starts on an actual frame boundary.
            if compressed {
                if start == 0 { payload = Self.decompress(full, node: node) }
                else {
                    var cursor = full.startIndex
                    for _ in 0..<8 {
                        guard let marker = full.range(of: Self.magic, in: cursor..<full.endIndex) else { break }
                        if let decoded = Self.decompress(full.suffix(from: marker.lowerBound), node: node) { payload = decoded; break }
                        cursor = marker.upperBound
                    }
                }
            } else { payload = full }
        }
        guard let payload, let newline = payload.lastIndex(of: 10) else { return nil }
        var state = continued ? previous?.state ?? TurnState() : TurnState()
        let split = payload.prefix(upTo: newline).split(separator: 10)
        let stable = split.dropFirst(!continued && (start > 0 || payload.count >= Self.retainedOutput) ? 1 : 0)
        for row in stable where row.count <= 131_072 { state.apply(Data(row)) }
        return Record(byteCount: size, modified: modified, state: state, atRecordBoundary: payload.last == 10)
    }

    /// Use Harness's bundled Node executable so the same Zstandard decoder
    /// works on Mac versions where the system archive library lacks Zstandard.
    private static func decompress(_ input: Data, node: URL) -> Data? {
        guard input.starts(with: magic), FileManager.default.isExecutableFile(atPath: node.path) else { return nil }
        let program = """
        const fs = require('node:fs');
        const zlib = require('node:zlib');
        const bytes = fs.readFileSync(0);
        const chunks = [];
        let total = 0;
        for (let offset = 0; offset < bytes.length;) {
          const start = offset;
          if (offset + 5 > bytes.length || bytes.readUInt32LE(offset) !== 0xfd2fb528) process.exit(2);
          offset += 4;
          const descriptor = bytes[offset++];
          const singleSegment = !!(descriptor & 32);
          const checksum = !!(descriptor & 4);
          if (descriptor & 8) process.exit(2);
          offset += (singleSegment ? 0 : 1) + [0, 1, 2, 4][descriptor & 3];
          offset += [singleSegment ? 1 : 0, 2, 4, 8][descriptor >> 6];
          let lastBlock = false;
          while (!lastBlock) {
            if (offset + 3 > bytes.length) process.exit(2);
            const header = bytes.readUIntLE(offset, 3);
            offset += 3;
            lastBlock = !!(header & 1);
            const type = (header >> 1) & 3;
            if (type === 3) process.exit(2);
            offset += type === 1 ? 1 : header >> 3;
          }
          if (checksum) offset += 4;
          if (offset > bytes.length || total >= \(totalOutputLimit)) process.exit(2);
          // The Node API stops at the first frame of a concatenated stream.
          const part = zlib.zstdDecompressSync(bytes.subarray(start, offset),
            { maxOutputLength: \(totalOutputLimit) - total });
          total += part.length;
          chunks.push(part);
        }
        process.stdout.write(Buffer.concat(chunks, total).subarray(-\(retainedOutput)));
        """
        let task = Process()
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        task.executableURL = node
        task.arguments = ["-e", program]
        task.environment = ["PATH": "/usr/bin:/bin"]
        task.standardInput = inputPipe
        task.standardOutput = outputPipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try inputPipe.fileHandleForWriting.write(contentsOf: input)
            try inputPipe.fileHandleForWriting.close()
        } catch {
            try? inputPipe.fileHandleForWriting.close()
        }
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? data : nil
    }
}
