import Foundation

struct ChatRecord: Codable, Equatable {
    let id: UUID
    let role: String
    let content: String
    let timestamp: Date
}

enum ChatHistoryStore {
    static let maxRecords = 40
    static let maxAge: TimeInterval = 7 * 24 * 3600

    private static let keyPrefix = "PerchChatHistoryV1."

    private static func key(for characterID: String) -> String {
        keyPrefix + characterID
    }

    // Sweep only chat-history keys on launch/wake; no background polling.
    static func pruneAll(now: Date = Date(), defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(keyPrefix) {
            _ = load(for: String(key.dropFirst(keyPrefix.count)), now: now, defaults: defaults)
        }
    }

    static func load(for characterID: String, now: Date = Date(), defaults: UserDefaults = .standard) -> [ChatRecord] {
        guard let data = defaults.data(forKey: key(for: characterID)),
              let decoded = try? JSONDecoder().decode([ChatRecord].self, from: data) else { return [] }
        let pruned = prune(decoded, now: now)
        if pruned.count != decoded.count { save(pruned, for: characterID, now: now, defaults: defaults) }
        return pruned
    }

    static func prune(_ records: [ChatRecord], now: Date = Date()) -> [ChatRecord] {
        let cutoff = now.addingTimeInterval(-maxAge)
        let recent = records.filter { $0.timestamp >= cutoff }
        return Array(recent.suffix(maxRecords))
    }

    static func save(_ records: [ChatRecord], for characterID: String, now: Date = Date(), defaults: UserDefaults = .standard) {
        let trimmed = prune(records, now: now)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: key(for: characterID))
            return
        }
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: key(for: characterID))
        }
    }

    @discardableResult
    static func append(user: String, assistant: String, for characterID: String, now: Date = Date(), defaults: UserDefaults = .standard) -> [ChatRecord] {
        let rows = load(for: characterID, now: now, defaults: defaults)
        let pair = [
            ChatRecord(id: UUID(), role: "user", content: user, timestamp: now),
            ChatRecord(id: UUID(), role: "assistant", content: assistant, timestamp: now)
        ]
        save(rows + pair, for: characterID, now: now, defaults: defaults)
        return pair
    }

    static func delete(id: UUID, for characterID: String, defaults: UserDefaults = .standard) {
        let rows = load(for: characterID, defaults: defaults).filter { $0.id != id }
        save(rows, for: characterID, defaults: defaults)
    }

    static func clear(for characterID: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(for: characterID))
    }

    static func recentPairs(for characterID: String, limit: Int = 12, defaults: UserDefaults = .standard) -> [(String, String)] {
        load(for: characterID, defaults: defaults).suffix(limit).map { ($0.role, $0.content) }
    }
}

// The shared composer and head bubble remain owned by AppDelegate. This class
// handles bounded casual conversation with automatic rolling local history per character.
final class PetChat {
    var onReply: ((String) -> Void)?
    var onPartial: ((String) -> Void)?
    var onState: ((String, Bool) -> Void)?
    var onSuccess: (() -> Void)?
    var onHistoryChanged: (() -> Void)?
    private(set) var isBusy = false
    private var messages: [ChatRecord] = []
    private var stream: PetChatTransport?
    private var contextID: String?
    private var token = UUID()
    private let characterID: String
    private let backendLoader: () -> ChatBackend
    private let keyLoader: (ChatBackend, URL) throws -> String?
    private let personaLoader: () -> String
    private let streamFactory: (ChatBackend, URL) -> PetChatTransport

    init(characterID: String = "dragon",
         backendLoader: @escaping () -> ChatBackend = { ChatBackend.current() },
         keyLoader: @escaping (ChatBackend, URL) throws -> String? = { try DeepSeekKeychain.load(account: $0.account(for: $1)) },
         personaLoader: @escaping () -> String = { PetPersona.current },
         streamFactory: @escaping (ChatBackend, URL) -> PetChatTransport = { backend, endpoint in
             if backend == .ollama { return LocalConversation() }
             if backend == .codex {
                 return CodexChatStream(model: backend.optionalCustomModelName())
             }
             return DeepSeekChatStream(endpoint: endpoint, model: backend.modelName(), isOllama: backend == .ollama)
         }) {
        self.characterID = characterID
        self.backendLoader = backendLoader
        self.keyLoader = keyLoader
        self.personaLoader = personaLoader
        self.streamFactory = streamFactory
        self.messages = Array(ChatHistoryStore.load(for: characterID).suffix(12))
    }

    // Merely opening the composer never starts a model or consumes API credit.
    @discardableResult func prewarm() -> Bool { true }
    func releaseIfIdle() {}

    @discardableResult func sendMessage(_ input: String) -> Bool {
        guard !isBusy else { return false }
        let text=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 8000 else { return false }
        let backend = backendLoader()
        if backend == .codex && CodexChatStream.locateBinary() == nil {
            onState?("未检测到本机 Codex，请在闲聊设置切换其他模型", false)
            return false
        }
        guard let endpoint = backend.validatedEndpoint(backend.endpointText()) else {
            onState?("闲聊接口地址无效，请检查设置",false)
            return false
        }
        let context = backend.account(for: endpoint)
        if contextID != nil && contextID != context { messages.removeAll() }
        contextID = context
        syncFromHistory()
        let key: String?
        if backend.requiresKey {
            do {
                guard let saved=try keyLoader(backend, endpoint), !saved.isEmpty else {
                    onState?(DeepSeekError.missingKey.display(for: backend),false);return false
                }
                key=saved
            } catch { onState?("无法读取钥匙串中的 API Key",false);return false }
        } else {
            key = nil
        }
        let request=streamFactory(backend, endpoint);stream=request
        let id=UUID();token=id;isBusy=true;onState?("正在想回复…",true)
        request.onPartial = { [weak self] text in
            guard let self, self.token==id, self.isBusy else { return }
            self.onPartial?(text)
        }
        request.onComplete = { [weak self] result in
            guard let self, self.token==id, self.isBusy else { return }
            self.stream=nil;self.isBusy=false;self.token=UUID()
            switch result {
            case .success(let result):
                let reply=result.trimmingCharacters(in:.whitespacesAndNewlines)
                self.syncFromHistory()
                self.messages.append(contentsOf: ChatHistoryStore.append(user: text, assistant: reply, for: self.characterID))
                if self.messages.count > 16 { self.messages.removeFirst(self.messages.count-16) }
                self.onHistoryChanged?()
                self.onState?("",false);self.onReply?(reply);self.onSuccess?()
            case .failure(let error): self.onState?(error.display(for: backend) + "，输入已保留",false)
            }
        }
        do { try request.start(key:key,persona:personaLoader(),messages:messages.map { ($0.role, $0.content) } + [("user",text)]) }
        catch { stream=nil;isBusy=false;token=UUID();onState?("闲聊启动失败，输入已保留",false);return false }
        return true
    }
    func syncFromHistory() {
        // Intersect with the pruned store, rather than reloading older records after
        // a context reset (e.g. model/privacy setting changes).
        let valid = Set(ChatHistoryStore.load(for: characterID).map(\.id))
        messages.removeAll { !valid.contains($0.id) }
    }
    func clearHistory() {
        resetContext() // Invalidate the request before removing persisted records.
        ChatHistoryStore.clear(for: characterID)
    }
    func resetContext() {
        cancel()
        messages.removeAll()
        contextID = nil
    }
    func cancel() {
        guard isBusy else { return }
        token=UUID();isBusy=false;stream?.cancel();stream=nil;onState?("已停止",false)
    }
    deinit { stream?.cancel() }
}

// A nonempty partial message is not evidence of a completed turn.
enum ChatCompletionPolicy {
    static func remoteCompleted(sawDone: Bool, text: String) -> Bool {
        sawDone && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func codexExitedSuccessfully(status: Int32, text: String) -> Bool {
        status == 0 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
