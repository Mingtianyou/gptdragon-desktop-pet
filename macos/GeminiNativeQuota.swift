/*
Portions derived from OpenNotch (https://github.com/rasitakyol/opennotch).
MIT License

Copyright (c) 2026 Raşit Akyol

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
import CFNetwork
import Foundation

#if !PERCH_PUBLIC_BUILD
import CoreFoundation
import CryptoKit
import LocalAuthentication
import Security
#endif

// When macOS has both an explicit local proxy and WPAD/PAC enabled, URLSession's
// default ephemeral config can stall resolving wpad.dat until timeout (-1001).
// Passing the active explicit proxy directly skips WPAD while staying dynamic.
struct SystemProxyConfig: Equatable {
    let httpsHost: String?
    let httpsPort: Int?
    let httpHost: String?
    let httpPort: Int?
    let socksHost: String?
    let socksPort: Int?

    var dictionary: [AnyHashable: Any]? {
        var dict: [AnyHashable: Any] = [:]
        if let host = httpsHost, let port = httpsPort {
            dict[kCFNetworkProxiesHTTPSEnable] = 1
            dict[kCFNetworkProxiesHTTPSProxy] = host
            dict[kCFNetworkProxiesHTTPSPort] = port
        }
        if let host = httpHost, let port = httpPort {
            dict[kCFNetworkProxiesHTTPEnable] = 1
            dict[kCFNetworkProxiesHTTPProxy] = host
            dict[kCFNetworkProxiesHTTPPort] = port
        }
        if dict.isEmpty, let host = socksHost, let port = socksPort {
            dict[kCFNetworkProxiesSOCKSEnable] = 1
            dict[kCFNetworkProxiesSOCKSProxy] = host
            dict[kCFNetworkProxiesSOCKSPort] = port
        }
        return dict.isEmpty ? nil : dict
    }

    static func current() -> SystemProxyConfig {
        guard let sys = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return SystemProxyConfig(httpsHost: nil, httpsPort: nil, httpHost: nil, httpPort: nil, socksHost: nil, socksPort: nil)
        }
        func pair(_ enable: CFString, _ hostKey: CFString, _ portKey: CFString) -> (String?, Int?) {
            guard (sys[enable as String] as? NSNumber)?.intValue == 1,
                  let host = sys[hostKey as String] as? String, !host.isEmpty,
                  let port = (sys[portKey as String] as? NSNumber)?.intValue, port > 0 else { return (nil, nil) }
            return (host, port)
        }
        let https = pair(kCFNetworkProxiesHTTPSEnable, kCFNetworkProxiesHTTPSProxy, kCFNetworkProxiesHTTPSPort)
        let http = pair(kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPProxy, kCFNetworkProxiesHTTPPort)
        let socks = pair(kCFNetworkProxiesSOCKSEnable, kCFNetworkProxiesSOCKSProxy, kCFNetworkProxiesSOCKSPort)
        return SystemProxyConfig(httpsHost: https.0, httpsPort: https.1,
                                 httpHost: http.0, httpPort: http.1,
                                 socksHost: socks.0, socksPort: socks.1)
    }

    static func apply(to configuration: URLSessionConfiguration) {
        if let dict = current().dictionary {
            configuration.connectionProxyDictionary = dict
        }
    }

    func environmentVariables() -> [String: String] {
        var env: [String: String] = [:]
        if let host = httpsHost, let port = httpsPort {
            let value = "http://\(host):\(port)"
            env["HTTPS_PROXY"] = value
            env["https_proxy"] = value
        }
        if let host = httpHost, let port = httpPort {
            let value = "http://\(host):\(port)"
            env["HTTP_PROXY"] = value
            env["http_proxy"] = value
        }
        if let host = socksHost, let port = socksPort {
            let value = "socks5h://\(host):\(port)"
            env["ALL_PROXY"] = value
            env["all_proxy"] = value
        }
        if !env.isEmpty {
            env["NO_PROXY"] = "127.0.0.1,localhost,::1"
            env["no_proxy"] = "127.0.0.1,localhost,::1"
        }
        return env
    }
}

actor GeminiNativeQuotaReader {
    enum Failure: Error {
        case http(Int, Bool), keychain(Int32), unsupportedKey
        case authorizationRequired, notSignedIn, unavailable, loginExpired, accessDenied, usageUnsupported
    }

    static func nextRefresh(after lastAttempt: Date, quota: AssistantQuota?, active: Bool, failing: Bool) -> Date {
        let interval: TimeInterval = failing || active ? 60 : 180
        let deadline = lastAttempt.addingTimeInterval(interval)
        guard !failing, let reset = quota?.windows.compactMap(\.reset).filter({ $0 > lastAttempt }).min() else { return deadline }
        return min(deadline, reset.addingTimeInterval(2))
    }

#if !PERCH_PUBLIC_BUILD
    private static let usageURL = URL(string: "https://robinfrontend-pa.googleapis.com/$rpc/assistant.mobile.robin.RobinService/GetUsageInfo?$alt=json")!
    private static let tokenURL = URL(string: "https://www.googleapis.com/oauth2/v4/token")!
    // Identity of the installed Gemini client, as used by OpenNotch's provider.
    private static let clientID = "839509190550-l232s7lupkp6f57818eshd7u4sl4920h.apps.googleusercontent.com"
    private static let encodedClientSecret: [UInt8] = [
        0x1d, 0x15, 0x19, 0x09, 0x0a, 0x02, 0x77, 0x39, 0x3e, 0x3f, 0x38, 0x6a,
        0x1d, 0x19, 0x31, 0x0e, 0x17, 0x16, 0x03, 0x1c, 0x0e, 0x1f, 0x32, 0x11,
        0x1b, 0x69, 0x6b, 0x2a, 0x32, 0x1c, 0x19, 0x18, 0x08, 0x29, 0x34,
    ]
    private static let encryptedHeader: [UInt8] = [0x2e, 0xba, 0xfe, 0xca, 0x2e, 0xba, 0xfe, 0xca]

    private struct AccessToken {
        let credential: SHA256.Digest
        let value: String
        let expiresAt: Date
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private var cachedProxy: SystemProxyConfig?
    private var cachedSession: URLSession?

    private func currentSession() -> URLSession {
        let proxy = SystemProxyConfig.current()
        if let cachedSession, cachedProxy == proxy { return cachedSession }
        cachedSession?.finishTasksAndInvalidate()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        if let dict = proxy.dictionary { config.connectionProxyDictionary = dict }
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        cachedProxy = proxy
        cachedSession = session
        return session
    }
    struct KeyRing {
        struct Entry {
            let id: UInt64
            let version: UInt64?
            let key: Data
        }
        let entries: [Entry]

        func key(id: UInt64, version: UInt64?) -> Data? {
            if let version, let exact = entries.first(where: { $0.id == id && $0.version == version }) {
                return exact.key
            }
            let byID = entries.filter { $0.id == id }
            if let latest = byID.max(by: { ($0.version ?? 0) < ($1.version ?? 0) }) {
                return latest.key
            }
            return entries.first(where: { $0.id == 1 })?.key
        }
    }

    private var credentialsKeys: KeyRing?
    private var accessToken: AccessToken?

    func clear() {
        credentialsKeys = nil
        accessToken = nil
    }

    func connect() async throws {
        _ = try await credential(authorize: true)
    }

    private func credential(authorize: Bool) async throws -> String {
        let candidates = try Self.credentialFiles()
        let keys: KeyRing
        if let credentialsKeys, !authorize { keys = credentialsKeys }
        else {
            keys = try await Task.detached(priority: .utility) { try Self.readKeys(authorize: authorize) }.value
            try Task.checkCancellation()
            credentialsKeys = keys
        }
        do { return try Self.readCredential(keys: keys, candidates: candidates) }
        catch {
            // A replaced login or Safe Storage key can invalidate the memory cache.
            clear()
            throw error
        }
    }

    func read(authorize: Bool) async throws -> AssistantQuota {
        let refreshToken = try await credential(authorize: authorize)
        let fingerprint = SHA256.hash(data: Data(refreshToken.utf8))
        let cached = accessToken.flatMap { $0.credential == fingerprint && $0.expiresAt.timeIntervalSinceNow > 60 ? $0.value : nil }
        let current: String
        if let cached { current = cached }
        else { current = try await exchange(refreshToken, fingerprint: fingerprint) }
        do {
            return try await fetchUsage(accessToken: current)
        } catch Failure.loginExpired where cached != nil {
            accessToken = nil
            return try await fetchUsage(accessToken: exchange(refreshToken, fingerprint: fingerprint))
        }
    }

    private static func readKeys(authorize: Bool) throws -> KeyRing {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Gemini Safe Storage",
            kSecAttrAccount as String: "Gemini Keys",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        // Suppress background keychain prompts using a non-interactive LAContext.
        if !authorize {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data, let keys = parseKeyRing(data) else { throw Failure.unsupportedKey }
            return keys
        case errSecItemNotFound: throw Failure.notSignedIn
        case errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled: throw Failure.authorizationRequired
        case let code: throw Failure.keychain(code)
        }
    }

    private static var dataRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.google.GeminiMacOS", isDirectory: true)
    }

    private static func readFile(_ url: URL) -> Data? {
        guard url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
              let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              properties.isRegularFile == true,
              let size = properties.fileSize, (1...262_144).contains(size) else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func credentialFiles() throws -> [URL] {
        let data = dataRoot.appendingPathComponent("Data", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil,
                                                                     options: [.skipsHiddenFiles])) ?? []
        let paths = entries.filter { $0.lastPathComponent.range(of: #"^user[0-9]+$"#, options: .regularExpression) != nil }
            .map { $0.appendingPathComponent("auth") }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !paths.isEmpty else { throw Failure.notSignedIn }
        return paths
    }

    private static func readCredential(keys: KeyRing, candidates: [URL]) throws -> String {
        let url: URL?
        if candidates.count == 1 { url = candidates.first }
        else {
            let configuration = dataRoot.appendingPathComponent("account_config")
            let bytes = readFile(configuration).map { (try? decrypt($0, keys: keys)) ?? $0 }
            let alias = bytes.flatMap { stringField(4, in: $0) }
            url = candidates.first { $0.deletingLastPathComponent().lastPathComponent == alias }
        }
        guard let url, let encrypted = readFile(url), let raw = try? decrypt(encrypted, keys: keys),
              let login = stringField(4, in: raw), !login.isEmpty else { throw Failure.loginExpired }
        return login
    }

    private func exchange(_ refreshToken: String, fingerprint: SHA256.Digest) async throws -> String {
        var request = URLRequest(url: Self.tokenURL)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let fields = [
            "client_id": Self.clientID,
            "client_secret": String(bytes: Self.encodedClientSecret.map { $0 ^ 0x5a }, encoding: .utf8) ?? "",
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = Data(fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&").utf8)
        let response = try await send(request, exchangingToken: true)
        guard let token = response["access_token"] as? String, !token.isEmpty else { throw Failure.loginExpired }
        let duration = min(max(Self.number(response["expires_in"]) ?? 3600, 60), 7200)
        accessToken = AccessToken(credential: fingerprint, value: token, expiresAt: Date().addingTimeInterval(duration))
        return token
    }

    private func fetchUsage(accessToken: String) async throws -> AssistantQuota {
        var request = URLRequest(url: Self.usageURL)
        request.httpBody = Data()
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let json = try await send(request, exchangingToken: false)
        guard let quota = Self.parse(json) else { throw Failure.usageUnsupported }
        return quota
    }

    private func send(_ original: URLRequest, exchangingToken: Bool) async throws -> [String: Any] {
        var request = original
        request.httpMethod = "POST"
        let (data, response) = try await currentSession().data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
        if (exchangingToken && [400, 401, 403].contains(http.statusCode)) || http.statusCode == 401 {
            throw Failure.loginExpired
        }
        if http.statusCode == 403 { throw Failure.accessDenied }
        guard http.statusCode == 200 else { throw Failure.http(http.statusCode, exchangingToken) }
        guard data.count < 524_288,
              let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unavailable }
        return result
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue.isFinite { return number.doubleValue }
        if let text = value as? String, let number = Double(text), number.isFinite { return number }
        return nil
    }

    static func parse(_ response: [String: Any], now: Date = Date()) -> AssistantQuota? {
        let entries = response["usage"] as? [[String: Any]] ?? []
        let periods = [("GXU_FIVE_HOURLY", "5 小时", 300), ("GXU_WEEKLY", "每周", 10_080)]
        let formatter = ISO8601DateFormatter()
        let windows: [AssistantQuota.Window] = periods.compactMap { type, title, minutes in
            guard let item = entries.first(where: { ($0["budgetPoolType"] as? String) == type }),
                  let window = item["gxu"] as? [String: Any] else { return nil }
            let unlimited = window["unlimited"] as? Bool == true
            // Google's protobuf JSON sometimes omits scalar fields with a default value of zero.
            let ratio = window["pctUsed"] == nil ? 0 : number(window["pctUsed"])
            guard let ratio, (0...1).contains(ratio) else { return nil }
            let reset: Date? = (window["windowRefreshesAt"] as? String).flatMap { timestamp in
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = formatter.date(from: timestamp) { return date }
                formatter.formatOptions = [.withInternetDateTime]
                return formatter.date(from: timestamp)
            }
            return .init(group: nil, title: title, minutes: minutes,
                         remaining: 100 - Int((ratio * 100).rounded()), reset: reset, unlimited: unlimited)
        }
        return windows.isEmpty ? nil : AssistantQuota(observed: now, windows: windows)
    }

    // The local credential envelope is derived from OpenNotch's MIT-licensed Gemini provider,
    // updated for Gemini macOS KeyData (field 1: key_id, 2: version, 3: creation_time, 4: payload).
    static func parseKeyRing(_ data: Data) -> KeyRing? {
        func extract(from raw: Data) -> [KeyRing.Entry] {
            var entries: [KeyRing.Entry] = []
            var message = ProtobufFields(raw)
            while let field = message.next() {
                guard field.id == 2, let bytes = field.bytes else { continue }
                var entry = ProtobufFields(bytes)
                var id: UInt64?
                var version: UInt64?
                var payload: Data?
                var legacyKey: Data?
                while let value = entry.next() {
                    switch value.id {
                    case 1: id = value.number
                    case 2:
                        if let number = value.number { version = number }
                        else if let bytes = value.bytes, bytes.count == 32 { legacyKey = bytes }
                    case 4:
                        if let bytes = value.bytes, bytes.count == 32 { payload = bytes }
                    default: break
                    }
                }
                if let id, let key = payload ?? legacyKey {
                    entries.append(.init(id: id, version: version, key: key))
                }
            }
            return entries
        }
        var entries = extract(from: data)
        if entries.isEmpty, let decoded = Data(base64Encoded: data, options: [.ignoreUnknownCharacters]) {
            entries = extract(from: decoded)
        }
        guard entries.contains(where: { $0.id == 1 }) else { return nil }
        return KeyRing(entries: entries)
    }

    private static func stringField(_ id: UInt64, in bytes: Data) -> String? {
        var message = ProtobufFields(bytes)
        while let field = message.next() {
            if field.id == id, let data = field.bytes { return String(data: data, encoding: .utf8) }
        }
        return nil
    }

    static func decrypt(_ data: Data, keys: KeyRing) throws -> Data {
        guard data.count >= 28, data.prefix(8).elementsEqual(encryptedHeader) else { throw Failure.unavailable }
        let size = data[8..<12].reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= data.count - 28 else { throw Failure.unavailable }
        let bodyStart = 12 + size
        var preamble = ProtobufFields(Data(data[12..<bodyStart]))
        var keyID: UInt64 = 1
        var keyVersion: UInt64?
        var nonceBytes: Data?
        while let field = preamble.next() {
            switch field.id {
            case 1: if let number = field.number { keyID = number }
            case 2: if let number = field.number { keyVersion = number }
            case 4: if let bytes = field.bytes, bytes.count == 12 { nonceBytes = bytes }
            default: break
            }
        }
        guard let nonceBytes, let key = keys.key(id: keyID, version: keyVersion) else { throw Failure.unavailable }
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let sealed = try AES.GCM.SealedBox(nonce: nonce, ciphertext: data[bodyStart..<(data.count - 16)],
                                          tag: data.suffix(16))
        let symmetricKey = SymmetricKey(data: key)
        if let plain = try? AES.GCM.open(sealed, using: symmetricKey) { return plain }
        if let plain = try? AES.GCM.open(sealed, using: symmetricKey, authenticating: data[12..<bodyStart]) { return plain }
        return try AES.GCM.open(sealed, using: symmetricKey, authenticating: data[0..<bodyStart])
    }

#else
    func clear() {}
    func connect() async throws { throw Failure.unavailable }
    func read(authorize: Bool) async throws -> AssistantQuota { throw Failure.unavailable }
#endif
}

struct ProtobufFields {
    let bytes: Data
    var offset = 0

    init(_ bytes: Data) { self.bytes = bytes }

    mutating func next() -> (id: UInt64, number: UInt64?, bytes: Data?)? {
        guard let tag = varint() else { return nil }
        switch tag & 7 {
        case 0:
            guard let number = varint() else { return nil }
            return (tag >> 3, number, nil)
        case 1, 5:
            let size = tag & 7 == 1 ? 8 : 4
            guard size <= bytes.count - offset else { return nil }
            offset += size
            return (tag >> 3, nil, nil)
        case 2:
            guard let raw = varint(), raw <= UInt64(bytes.count - offset) else { return nil }
            let end = offset + Int(raw)
            let value = bytes.subdata(in: offset..<end)
            offset = end
            return (tag >> 3, nil, value)
        default: return nil
        }
    }

    private mutating func varint() -> UInt64? {
        var result: UInt64 = 0
        for shift in stride(from: 0, to: 64, by: 7) where offset < bytes.count {
            let byte = bytes[offset]
            offset += 1
            if shift == 63 && byte > 1 { return nil }
            result |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return result }
        }
        return nil
    }
}
