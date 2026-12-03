import Foundation

enum AppEdition {
    #if PERCH_PUBLIC_BUILD
    static let isPublic = true
    static let supportFolder = "Perch"
    static let keychainService = "local.codex.perch.deepseek"
    #else
    static let isPublic = false
    static let supportFolder = "GPTDragon"
    static let keychainService = "local.codex.gptdragon.deepseek"
    #endif

    static var supportURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "PerchSupportURL") as? String,
              let parts = URLComponents(string: value), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443 else { return nil }
        return parts.url
    }
}
