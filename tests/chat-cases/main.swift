import Foundation

// Minimal transport/configuration doubles let us exercise the real PetChat and
// ChatHistoryStore without AppKit, network, keychain or a model process.
enum ChatBackend {
    case ollama, codex
    static func current() -> Self { .ollama }
    var requiresKey: Bool { false }
    func endpointText() -> String { "http://localhost:11434" }
    func validatedEndpoint(_ text: String) -> URL? { URL(string: text) }
    func account(for url: URL) -> String { url.absoluteString }
    func optionalCustomModelName() -> String? { nil }
    func modelName() -> String { "test" }
}
enum DeepSeekError: Error {
    case missingKey, interrupted
    func display(for backend: ChatBackend) -> String { "interrupted" }
}
enum DeepSeekKeychain { static func load(account: String) throws -> String? { nil } }
enum PetPersona { static let current = "test" }
protocol PetChatTransport: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    var onComplete: ((Result<String, DeepSeekError>) -> Void)? { get set }
    func start(key: String?, persona: String, messages: [(String, String)]) throws
    func cancel()
}
class FakeTransport: PetChatTransport {
    var onPartial: ((String) -> Void)?
    var onComplete: ((Result<String, DeepSeekError>) -> Void)?
    var sent: [(String, String)] = []
    var cancelled = false
    func start(key: String?, persona: String, messages: [(String, String)]) throws { sent = messages }
    func cancel() { cancelled = true }
}
final class LocalConversation: FakeTransport {}
final class CodexChatStream: FakeTransport {
    init(model: String?) {}
    static func locateBinary() -> URL? { nil }
}
final class DeepSeekChatStream: FakeTransport {
    init(endpoint: URL, model: String, isOllama: Bool) {}
}

let owner = "regression-" + UUID().uuidString
defer { ChatHistoryStore.clear(for: owner) }
let old = Date().addingTimeInterval(-ChatHistoryStore.maxAge - 1)
let saved = ChatHistoryStore.append(user: "old", assistant: "expired", for: owner, now: old)
precondition(ChatHistoryStore.load(for: owner, now: old) == saved)
ChatHistoryStore.pruneAll()
precondition(ChatHistoryStore.load(for: owner).isEmpty)
ChatHistoryStore.append(user: "recent", assistant: "reply", for: owner)
var transport = FakeTransport()
let controller = PetChat(characterID: owner, backendLoader: { .ollama }, streamFactory: { _, _ in transport })
precondition(controller.sendMessage("pending"))
precondition(transport.sent.map { $0.1 } == ["recent", "reply", "pending"])
let staleCompletion = transport.onComplete
controller.clearHistory()
precondition(transport.cancelled && !controller.isBusy)
staleCompletion?(.success("must not return"))
precondition(ChatHistoryStore.load(for: owner).isEmpty)
transport = FakeTransport()
precondition(controller.sendMessage("new"))
precondition(transport.sent.map { $0.1 } == ["new"])
transport.onComplete?(.success("answer"))
let records = ChatHistoryStore.load(for: owner)
precondition(records.count == 2)
ChatHistoryStore.delete(id: records[0].id, for: owner)
transport = FakeTransport()
precondition(controller.sendMessage("next"))
precondition(transport.sent.map { $0.1 } == ["answer", "next"])
transport.onComplete?(.failure(.interrupted))
precondition(ChatHistoryStore.load(for: owner).count == 1)
controller.resetContext()
transport = FakeTransport()
precondition(controller.sendMessage("fresh"))
precondition(transport.sent.map { $0.1 } == ["fresh"])
controller.cancel()

// Simulate a long-running process with context whose persisted IDs were pruned.
ChatHistoryStore.clear(for: owner)
let expiring = ChatHistoryStore.append(user: "expiring", assistant: "soon", for: owner)
let longLived = PetChat(characterID: owner, backendLoader: { .ollama }, streamFactory: { _, _ in transport })
_ = ChatHistoryStore.load(for: owner, now: expiring[0].timestamp.addingTimeInterval(ChatHistoryStore.maxAge + 1))
transport = FakeTransport()
precondition(longLived.sendMessage("later"))
precondition(transport.sent.map { $0.1 } == ["later"])
longLived.cancel()

precondition(ChatCompletionPolicy.remoteCompleted(sawDone: true, text: "complete"))
precondition(!ChatCompletionPolicy.remoteCompleted(sawDone: false, text: "partial"))
precondition(!ChatCompletionPolicy.remoteCompleted(sawDone: true, text: " "))
precondition(ChatCompletionPolicy.codexExitedSuccessfully(status: 0, text: "complete"))
precondition(!ChatCompletionPolicy.codexExitedSuccessfully(status: 1, text: "partial"))
precondition(!ChatCompletionPolicy.codexExitedSuccessfully(status: 0, text: ""))
print("Passed chat retention, context reset, stale callback, deletion and completion policy cases.")
