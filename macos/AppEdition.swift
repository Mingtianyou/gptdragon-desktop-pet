import Foundation

enum AppEdition {
    #if PERCH_PUBLIC_BUILD
    static let isPublic = true
    static let isCharacterPreview = Bundle.main.object(forInfoDictionaryKey: "PerchCharacterPreview") as? Bool == true
    static let supportFolder = isCharacterPreview ? "Perch Character Preview" : "Perch"
    static let keychainService = isCharacterPreview ? "local.codex.perch.preview.deepseek" : "local.codex.perch.deepseek"
    #else
    static let isPublic = false
    static let isCharacterPreview = false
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
