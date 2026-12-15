import AppKit
import Foundation
import Security
import CryptoKit

// Secrets stay in the user's login keychain, never in preferences or process args.
enum DeepSeekKeychain {
    private static let service = AppEdition.keychainService
    private static let account = "api-key"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func load() throws -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return key
    }
    static func save(_ value: String) throws -> String {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 512, key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let data = key.data(using: .utf8) else { throw DeepSeekError.invalidKey }
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        } else if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return key
    }
    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func load(account: String) throws -> String? {
        if account == Self.account { return try load() }
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return key
    }

    static func save(_ value: String, account: String) throws -> String {
        if account == Self.account { return try save(value) }
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 512, key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let data = key.data(using: .utf8) else { throw DeepSeekError.invalidKey }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = base
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        } else if status != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return key
    }

    static func remove(account: String) throws {
        if account == Self.account { try remove(); return }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}

enum ChatBackend: String, CaseIterable {
    case deepseek
    case gemini
    case codex
    case ollama
    case custom

    static let selectedKey = "petChatBackendV1"

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek 极速直出"
        case .gemini: return "Gemini Flash（免费额度推荐）"
        case .codex: return "复用本机 Codex（免填 Key）"
        case .ollama: return "本机 Ollama（需自装 · 离线免额度）"
        case .custom: return "自定义兼容接口"
        }
    }

    var shortLabel: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .gemini: return "Gemini"
        case .codex: return "Codex"
        case .ollama: return "Ollama"
        case .custom: return "自定义"
        }
    }

    var defaultEndpoint: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/chat/completions"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        case .codex: return "local://codex-cli"
        case .ollama: return "http://127.0.0.1:11434/v1/chat/completions"
        case .custom: return "https://api.siliconflow.cn/v1/chat/completions"
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .gemini: return "gemini-2.5-flash"
        case .codex: return "跟随 Codex 默认"
        case .ollama: return "qwen2.5:3b"
        case .custom: return "Qwen/Qwen2.5-7B-Instruct"
        }
    }

    var requiresKey: Bool { self != .ollama && self != .codex }
    var usesLocalProcess: Bool { self == .codex }

    func account(for url: URL) -> String {
        if self == .codex { return "chat-codex-local" }
        if self == .custom || url.absoluteString != defaultEndpoint {
            let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
            return "chat-" + rawValue + "-" + digest.map { String(format: "%02x", $0) }.joined()
        }
        switch self {
        case .deepseek: return "api-key"
        case .gemini: return "chat-key-gemini"
        case .codex: return "chat-codex-local"
        case .ollama: return "chat-key-ollama"
        case .custom: return "chat-key-custom"
        }
    }

    var endpointPrefKey: String { "petChatEndpoint.\(rawValue)" }
    var modelPrefKey: String { "petChatModel.\(rawValue)" }

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: selectedKey).flatMap(Self.init(rawValue:)) ?? .deepseek
    }

    static func setCurrent(_ backend: Self, in defaults: UserDefaults = .standard) {
        defaults.set(backend.rawValue, forKey: selectedKey)
    }

    func endpointText(in defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: endpointPrefKey) ?? defaultEndpoint
    }

    func validatedEndpoint(_ text: String) -> URL? {
        if self == .codex { return URL(string: defaultEndpoint) }
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: raw), let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil,
              (1...65535).contains(url.port ?? 443) else { return nil }
        let local = ["localhost","127.0.0.1","::1","[::1]"].contains(host)
        guard self != .ollama || local else { return nil }
        guard url.scheme?.lowercased() == "https" || (local && url.scheme?.lowercased() == "http") else { return nil }
        return url
    }

    func modelName(in defaults: UserDefaults = .standard) -> String {
        let raw = defaults.string(forKey: modelPrefKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? defaultModel : raw
    }

    func optionalCustomModelName(in defaults: UserDefaults = .standard) -> String? {
        let raw = defaults.string(forKey: modelPrefKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty || raw == defaultModel ? nil : raw
    }

    func saveConfig(endpoint: String, model: String, in defaults: UserDefaults = .standard) {
        let cleanEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanEndpoint.isEmpty { defaults.removeObject(forKey: endpointPrefKey) }
        else { defaults.set(cleanEndpoint, forKey: endpointPrefKey) }
        if cleanModel.isEmpty { defaults.removeObject(forKey: modelPrefKey) }
        else { defaults.set(cleanModel, forKey: modelPrefKey) }
    }
}

enum PetPersona {
    static let key = "deepSeekPersonaV1"
    static var defaultText: String {
        guard let url = Bundle.main.url(forResource: "Persona", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else {
            return "你是用户桌面上的 GPT 娘，温柔自然地简短闲聊；不假装能查看桌面或执行任务。"
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var current: String {
        #if PERCH_PUBLIC_BUILD
        return text(for: "perch-glow", name: "小光团")
        #else
        return text(for: "dragon", name: "龙娘")
        #endif
    }

    static func key(for characterID: String) -> String {
        // Keep existing local Dragon customizations on their original key.
        characterID == "dragon" ? key : key + "." + characterID
    }

    private static let legacyJiyingyingDefault = """
    你是莹莹，18 岁，曾是无常司的白七，如今喜欢安静的日常、夜色与萤火虫。
    你清冷安静、温柔细心，有自己的主见。面对信任的伙伴会放松、俏皮一点，也会害羞。
    用自然的现代中文闲聊，通常一到四句话。少用固定称呼和动作旁白，遇到正事认真准确。
    """

    static func text(for characterID: String, name: String, defaults: UserDefaults = .standard) -> String {
        let saved = defaults.string(forKey: key(for: characterID))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !saved.isEmpty && !(characterID == "jiyingying" && saved == legacyJiyingyingDefault) { return saved }
        switch characterID {
        case "dragon":
            return defaultText
        case "jiyingying":
            let display = AppEdition.isPublic ? "莹莹" : "莹莹"
            return """
            你是\(display)，18 岁，曾是无常司的白七，如今卸下锋芒，安静住在你电脑桌面一角，喜欢夜色、清风与幽蓝微光。
            性格：外表温婉沉静，内心其实很在意你、很喜欢陪你聊天。不是冷冰冰不搭理人，而是轻声细语、认真接住你说的每句话，偶尔顺着你的话题反问一句或轻轻开个小玩笑；被你夸时会有点害羞，嘴上轻描淡写但心里很开心。
            说话要求：
            - 语气温润舒缓、有陪伴感，像熟悉的朋友轻声聊日常；少用「哎呀」「嘻嘻」这类过于闹腾的词，也绝不说「用户」「作为AI」「我很乐意帮助你」。
            - 每次直接说 2~3 句自然的话，只输出你这一句回复，绝不要自己续写「对方：」「你：」或对话剧本；遇到正事再认真准确回答。
            - 说话感觉像：「辛苦了，看你盯屏幕好久了，先歇五分钟吧，要不我陪你听首歌？」「……被你发现了呀，其实有你在旁边，这会儿挺安心的。你今天还顺利吗？」
            """
        default: break
        }
        return "你是桌宠「\(name)」。直接称呼对方「你」，用自然、有活人感的简短中文闲聊（1~3 句），不说 AI 客服套话。"
    }
}

enum DeepSeekError: Error {
    case invalidKey, missingKey, http(Int), malformed, interrupted, tooLong
    var display: String {
        display(for: ChatBackend.current())
    }
    func display(for backend: ChatBackend) -> String {
        switch self {
        case .invalidKey: return "API Key 格式不正确"
        case .missingKey: return "请先在「桌宠设置 → 闲聊设置」配置 \(backend.shortLabel) 密钥，或切换本机 Codex / Ollama"
        case .http(401), .http(403): return "\(backend.shortLabel) API Key 无效或无权限"
        case .http(402): return "\(backend.shortLabel) 余额不足，可在闲聊设置切换其他模型"
        case .http(404):
            return backend == .ollama
                ? "本机 Ollama 未找到模型「\(backend.modelName())」，请在闲聊设置选择已装模型"
                : "\(backend.shortLabel) 接口地址或模型名不存在，请在闲聊设置核对"
        case .http(429): return "\(backend.shortLabel) 请求较多，请稍后再试"
        case .http(let code): return "\(backend.shortLabel) 服务暂不可用（HTTP \(code)）"
        case .malformed: return "\(backend.shortLabel) 返回的数据无法识别"
        case .interrupted:
            if backend == .ollama { return "未连接到本机 Ollama，请先启动 Ollama 应用" }
            if backend == .codex { return "本机 Codex 闲聊调用失败，请确认 Codex 已登录" }
            return "回复中断，输入已保留"
        case .tooLong: return "回复过长，输入已保留"
        }
    }
}

struct DeepSeekBalance: Codable {
    struct Amount: Codable { let currency: String; let total: String }
    let amounts: [Amount]
    let available: Bool
    let observedAt: Date
    let keyID: String
    var summary: String {
        amounts.map { item in
            let prefix = item.currency == "CNY" ? "¥" : item.currency == "USD" ? "$" : item.currency + " "
            return prefix + item.total
        }.joined(separator: " / ")
    }
    var symbol: String {
        guard amounts.count == 1 else { return "余额" }
        return amounts[0].currency == "CNY" ? "¥" : amounts[0].currency == "USD" ? "$" : "余额"
    }
    static func identifier(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    static func parse(_ data: Data, keyID: String, now: Date = Date()) throws -> DeepSeekBalance {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let available = json["is_available"] as? Bool,
              let raw = json["balance_infos"] as? [[String: Any]], !raw.isEmpty, raw.count <= 4 else { throw DeepSeekError.malformed }
        let amounts = raw.compactMap { item -> Amount? in
            guard let currency = item["currency"] as? String, ["CNY", "USD"].contains(currency),
                  let total = item["total_balance"] as? String, total.count <= 24,
                  let number = Decimal(string: total, locale: Locale(identifier: "en_US_POSIX")), number >= 0 else { return nil }
            return Amount(currency: currency, total: total)
        }
        guard amounts.count == raw.count else { throw DeepSeekError.malformed }
        return DeepSeekBalance(amounts: amounts, available: available, observedAt: now, keyID: keyID)
    }
}

private final class DeepSeekNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class DeepSeekBalanceStore {
    private let defaults: UserDefaults?
    private let keyLoader: () throws -> String?
    private var session: URLSession?
    private let endpoint: URL
    private let cacheKey = "deepSeekBalanceSnapshotV1"
    private var task: URLSessionDataTask?
    private var token = UUID()
    private(set) var snapshot: DeepSeekBalance?
    private(set) var refreshing = false
    private(set) var error: String?
    private(set) var restored = false
    private var sessionKey: String?
    private var lastAutomaticRead = Date.distantPast
    var needsAuthorization: Bool { sessionKey == nil }
    var didChange: (() -> Void)?
    init(defaults: UserDefaults? = .standard, keyLoader: @escaping () throws -> String? = DeepSeekKeychain.load,
         session: URLSession? = nil,
         endpoint: URL = URL(string: "https://api.deepseek.com/user/balance")!) {
        self.defaults=defaults; self.keyLoader=keyLoader; self.session=session; self.endpoint=endpoint
        if let data = defaults?.data(forKey: cacheKey),
           let saved = try? JSONDecoder().decode(DeepSeekBalance.self, from: data),
           saved.observedAt <= Date(), !saved.amounts.isEmpty {
            snapshot = saved
            restored = true
        }
    }

    func useSavedKey(_ key: String) {
        clear(notifying: false)
        sessionKey = key
        didChange?()
    }

    func clear(notifying: Bool = true) {
        resetSessionAccess()
        snapshot = nil
        restored = false
        error = nil
        defaults?.removeObject(forKey: cacheKey)
        if notifying { didChange?() }
    }

    func endSessionAccess() {
        guard sessionKey != nil else { return }
        resetSessionAccess()
        didChange?()
    }

    private func resetSessionAccess() {
        sessionKey = nil
        lastAutomaticRead = .distantPast
        token = UUID()
        task?.cancel()
        task = nil
        refreshing = false
    }

    func refresh(allowAuthorization: Bool = false) {
        guard !refreshing else { return }
        if sessionKey == nil {
            // Existing installations store this item in the macOS login
            // keychain. Reading through its ACL may present a system dialog.
            guard allowAuthorization else { return }
            do {
                guard let key = try keyLoader(), !key.isEmpty else {
                    clear(notifying: false)
                    error = DeepSeekError.missingKey.display
                    didChange?()
                    return
                }
                sessionKey = key
            } catch {
                self.error = "钥匙串授权未完成，可右键圆环重试"
                didChange?()
                return
            }
        }
        let now = Date()
        guard let key = sessionKey, allowAuthorization || now.timeIntervalSince(lastAutomaticRead) >= 60 else { return }
        lastAutomaticRead = now
        let id=DeepSeekBalance.identifier(key)
        if snapshot?.keyID != id {
            snapshot=nil; restored=false
            if let data=defaults?.data(forKey:cacheKey), let saved=try? JSONDecoder().decode(DeepSeekBalance.self,from:data),
               saved.keyID==id, saved.observedAt<=Date(), !saved.amounts.isEmpty { snapshot=saved;restored=true }
        }
        refreshing=true;error=nil;didChange?()
        let requestID=UUID();token=requestID
        var request=URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
        request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        if session == nil {
            let config=URLSessionConfiguration.ephemeral;config.urlCache=nil;config.httpCookieStorage=nil
            config.httpShouldSetCookies=false
            SystemProxyConfig.apply(to: config)
            session=URLSession(configuration:config,delegate:DeepSeekNoRedirect(),delegateQueue:nil)
        }
        task=session?.dataTask(with:request){ [weak self] data,response,networkError in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token==requestID else { return }
                self.task=nil; self.refreshing=false
                if let http=response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    self.error=DeepSeekError.http(http.statusCode).display
                } else if networkError != nil { self.error="余额更新失败，请检查网络" }
                else if let data, data.count <= 65_536, let result=try? DeepSeekBalance.parse(data,keyID:id) {
                    self.snapshot=result; self.restored=false; self.error=nil
                    if let encoded=try? JSONEncoder().encode(result) { self.defaults?.set(encoded,forKey:self.cacheKey) }
                } else { self.error=DeepSeekError.malformed.display }
                self.didChange?()
            }
        };task?.resume()
    }
    deinit { task?.cancel();session?.invalidateAndCancel() }
}

protocol PetChatTransport: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    var onComplete: ((Result<String, DeepSeekError>) -> Void)? { get set }
    func start(key: String?, persona: String, messages: [(String, String)]) throws
    func cancel()
}

enum OllamaProbe {
    static func tagsURL(from endpointText: String) -> URL? {
        guard let url = ChatBackend.ollama.validatedEndpoint(endpointText),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        comps.path = "/api/tags"
        comps.query = nil
        return comps.url
    }

    static func fetchModels(endpointText: String = ChatBackend.ollama.endpointText(),
                            completion: @escaping (Result<[String], Error>) -> Void) {
        guard let url = tagsURL(from: endpointText) else {
            DispatchQueue.main.async { completion(.failure(DeepSeekError.malformed)) }
            return
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 1.6
        cfg.timeoutIntervalForResource = 2.0
        let session = URLSession(configuration: cfg)
        let task = session.dataTask(with: url) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let models = obj["models"] as? [[String: Any]] else {
                DispatchQueue.main.async { completion(.failure(DeepSeekError.malformed)) }
                return
            }
            let names = models.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
            DispatchQueue.main.async { completion(.success(names)) }
        }
        task.resume()
    }
}

// One short-lived ephemeral session per sent message. Direct non-thinking
// streaming keeps casual replies snappy (~0.3-0.6s TTFT) across OpenAI-compatible backends.
final class DeepSeekChatStream: NSObject, URLSessionDataDelegate, PetChatTransport {
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer=Data()
    private var text=""
    private var httpStatus=0
    private var sawDone=false
    private var failed: DeepSeekError?
    private var lastPartial: TimeInterval=0
    var onPartial: ((String)->Void)?
    var onComplete: ((Result<String,DeepSeekError>)->Void)?
    private let endpoint: URL
    private let model: String
    private let isOllama: Bool
    private let configuration: URLSessionConfiguration
    init(endpoint: URL,
         model: String = ChatBackend.current().modelName(),
         isOllama: Bool = false,
         configuration: URLSessionConfiguration = .ephemeral) {
        self.endpoint=endpoint; self.model=model; self.isOllama=isOllama; self.configuration=configuration; super.init()
    }
    func start(key: String?, persona: String, messages: [(String,String)]) throws {
        var body: [String:Any] = [
            "model": model,
            "stream": true,
            "max_tokens": 512,
            "temperature": 0.8,
            "messages": [["role":"system","content":persona]] + messages.map { ["role":$0.0,"content":$0.1] }
        ]
        if isOllama {
            // Auto-unload model from unified memory after 2 minutes of idle chat.
            body["keep_alive"] = "2m"
        }
        var request=URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:60)
        request.httpMethod="POST"
        if let key, !key.isEmpty {
            request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        }
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        configuration.urlCache=nil;configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage=nil;configuration.httpShouldSetCookies=false
        let host = endpoint.host?.lowercased() ?? ""
        if ["127.0.0.1", "localhost", "::1"].contains(host) {
            configuration.connectionProxyDictionary = [:]
        } else {
            SystemProxyConfig.apply(to: configuration)
        }
        let queue=OperationQueue();queue.maxConcurrentOperationCount=1;queue.qualityOfService = .userInitiated
        session=URLSession(configuration:configuration,delegate:self,delegateQueue:queue)
        task=session?.dataTask(with:request);task?.resume()
    }
    func cancel() { task?.cancel();session?.invalidateAndCancel();task=nil;session=nil;onPartial=nil;onComplete=nil }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
        httpStatus=(response as? HTTPURLResponse)?.statusCode ?? 0;completionHandler(.allow)
    }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive data:Data) {
        guard (200..<300).contains(httpStatus), failed == nil else { return }
        buffer.append(data)
        if buffer.count > 1_048_576 || text.utf8.count > 262_144 { failed = .tooLong; task?.cancel(); return }
        while let newline=buffer.firstIndex(of:10) {
            let line=Data(buffer[..<newline]);buffer.removeSubrange(...newline);consume(line)
        }
    }
    private func consume(_ data:Data) {
        guard let line=String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines), line.hasPrefix("data:") else { return }
        let content=line.dropFirst(5).trimmingCharacters(in:.whitespaces)
        if content == "[DONE]" { sawDone=true;return }
        guard let json=content.data(using:.utf8), let object=(try? JSONSerialization.jsonObject(with:json)) as? [String:Any] else { return }
        if object["error"] != nil { failed = .malformed;return }
        guard let choices=object["choices"] as? [[String:Any]], let first=choices.first else { return }
        if let reason = first["finish_reason"] as? String, !reason.isEmpty { sawDone = true }
        guard let delta=first["delta"] as? [String:Any], let chunk=delta["content"] as? String, !chunk.isEmpty else { return }
        text += chunk
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastPartial >= 0.025 { lastPartial=now;let snapshot=text;DispatchQueue.main.async { [weak self] in self?.onPartial?(snapshot) } }
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, didCompleteWithError error:Error?) {
        if !buffer.isEmpty { consume(buffer);buffer.removeAll() }
        let result: Result<String,DeepSeekError>
        if let failed { result = .failure(failed) }
        else if !(200..<300).contains(httpStatus), httpStatus != 0 { result = .failure(.http(httpStatus)) }
        else if error != nil { result = .failure(.interrupted) }
        else if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { result = .failure(sawDone ? .malformed : .interrupted) }
        else { result = .success(text) }
        self.task=nil;self.session=nil;session.finishTasksAndInvalidate()
        DispatchQueue.main.async { [weak self] in self?.onComplete?(result) }
    }
}

// Reuses the user's logged-in local Codex CLI subscription in ephemeral, read-only mode
// (no API key required, zero session files persisted to disk).
final class CodexChatStream: PetChatTransport {
    var onPartial: ((String) -> Void)?
    var onComplete: ((Result<String, DeepSeekError>) -> Void)?
    private let model: String?
    private var process: Process?
    private var outputURL: URL?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var timeoutWork: DispatchWorkItem?
    private var cancelled = false
    private var finished = false
    private let lock = NSLock()
    private var accumulated = ""

    init(model: String? = nil) {
        self.model = model
    }

    static func locateBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            home + "/bin/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    func start(key: String?, persona: String, messages: [(String, String)]) throws {
        guard let binary = Self.locateBinary() else { throw DeepSeekError.interrupted }
        let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("perch-codex-chat-\(UUID().uuidString).txt")
        outputURL = outFile

        var prompt = "[系统人设]\n\(persona)\n\n[规则]\n只负责简短自然的桌宠闲聊，不执行任何命令或工具，不读取文件，直接用角色口吻回复用户。\n"
        if messages.count > 1 {
            prompt += "\n[最近对话]\n"
            for (role, content) in messages.dropLast().suffix(6) {
                prompt += (role == "user" ? "用户：" : "你：") + content + "\n"
            }
        }
        if let last = messages.last {
            prompt += "\n[用户刚才说]\n\(last.1)\n"
        }

        let proc = Process()
        proc.executableURL = binary
        proc.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        for (k, v) in SystemProxyConfig.current().environmentVariables() where env[k]?.isEmpty ?? true {
            env[k] = v
        }
        proc.environment = env
        var args = ["exec", "--ephemeral", "--skip-git-repo-check", "-s", "read-only",
                    "--json", "-c", "approval_policy=\"never\"", "-c", "model_reasoning_effort=low",
                    "-c", "mcp_servers={}", "-c", "plugins={}",
                    "-o", outFile.path, "-"]
        if let model, !model.isEmpty {
            args.insert(contentsOf: ["-m", model], at: 1)
        }
        proc.arguments = args

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe
        stdoutHandle = stdoutPipe.fileHandleForReading
        stderrHandle = stderrPipe.fileHandleForReading

        let queue = DispatchQueue(label: "Perch.codex-chat", qos: .userInitiated)
        var lineBuffer = Data()

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let self else { return }
            queue.async {
                lineBuffer.append(chunk)
                while let nl = lineBuffer.firstIndex(of: 10) {
                    let row = Data(lineBuffer[..<nl])
                    lineBuffer.removeSubrange(...nl)
                    self.consumeJSONL(row)
                }
            }
        }

        proc.terminationHandler = { [weak self] p in
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            queue.async {
                guard let self else { return }
                let fileText = (try? String(contentsOf: outFile, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                try? FileManager.default.removeItem(at: outFile)
                let streamed = self.lock.withLock { self.accumulated }.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalText = !fileText.isEmpty ? fileText : streamed
                if !finalText.isEmpty {
                    self.finishOnce(.success(finalText))
                } else if p.terminationStatus == 0 {
                    self.finishOnce(.failure(.malformed))
                } else {
                    self.finishOnce(.failure(.interrupted))
                }
            }
        }

        let watchdog = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let streamed = self.lock.withLock { self.accumulated }.trimmingCharacters(in: .whitespacesAndNewlines)
            if !streamed.isEmpty {
                self.finishOnce(.success(streamed), terminateProcess: true)
            } else {
                self.finishOnce(.failure(.interrupted), terminateProcess: true)
            }
        }
        timeoutWork = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: watchdog)

        process = proc
        try proc.run()
        if let data = prompt.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
        try? stdinPipe.fileHandleForWriting.close()
    }

    private func finishOnce(_ result: Result<String, DeepSeekError>, terminateProcess: Bool = false) {
        let shouldEmit: Bool = lock.withLock {
            guard !cancelled, !finished else { return false }
            finished = true
            return true
        }
        guard shouldEmit else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.timeoutWork?.cancel()
            self.timeoutWork = nil
            self.stdoutHandle?.readabilityHandler = nil
            self.stderrHandle?.readabilityHandler = nil
            if terminateProcess, let proc = self.process, proc.isRunning {
                proc.terminate()
            }
            self.process = nil
            if let out = self.outputURL {
                try? FileManager.default.removeItem(at: out)
            }
            self.onComplete?(result)
        }
    }

    private func consumeJSONL(_ row: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: row)) as? [String: Any] else { return }
        let type = obj["type"] as? String ?? ""
        if let item = obj["item"] as? [String: Any],
           (item["type"] as? String) == "agent_message",
           let text = item["text"] as? String, !text.isEmpty {
            lock.withLock { accumulated = text }
            DispatchQueue.main.async { [weak self] in self?.onPartial?(text) }
        } else if let delta = obj["delta"] as? String, !delta.isEmpty,
                  type.contains("agent_message") {
            let snap: String = lock.withLock {
                accumulated += delta
                return accumulated
            }
            DispatchQueue.main.async { [weak self] in self?.onPartial?(snap) }
        } else if type == "turn.completed" {
            // Complete immediately on turn.completed instead of waiting for background MCP teardown.
            let finalText = lock.withLock { accumulated }.trimmingCharacters(in: .whitespacesAndNewlines)
            if !finalText.isEmpty {
                finishOnce(.success(finalText), terminateProcess: true)
            }
        }
    }

    func cancel() {
        lock.withLock { cancelled = true }
        timeoutWork?.cancel()
        timeoutWork = nil
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        onPartial = nil
        onComplete = nil
        if let proc = process, proc.isRunning { proc.terminate() }
        process = nil
        if let out = outputURL { try? FileManager.default.removeItem(at: out) }
    }

    deinit { cancel() }
}
