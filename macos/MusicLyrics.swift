import AppKit
import CryptoKit
import UniformTypeIdentifiers

enum LyricsSourceMode: String, CaseIterable {
    case multi
    case lrclibOnly

    private static let key = "PerchLyricsSource"

    var label: String {
        switch self {
        case .multi: return "网易云 + LRCLIB"
        case .lrclibOnly: return "仅 LRCLIB"
        }
    }

    var shortDetail: String {
        switch self {
        case .multi: return "网易云 + LRCLIB · 优先匹配同步歌词"
        case .lrclibOnly: return "仅向 LRCLIB 发送歌名、歌手和时长"
        }
    }

    static var current: LyricsSourceMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: key),
                  let mode = LyricsSourceMode(rawValue: raw) else { return .multi }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }
}

enum LyricsQueryNormalizer {
    private static let noiseBrackets = try! NSRegularExpression(
        pattern: #"\s*[\(\[（【][^)\]）】]*(?:live|remaster|feat\.?|ft\.?|ver\.?|version|edition|ost|theme|demo|acoustic|remix|instrumental|single|radio|bonus|deluxe|explicit|clean|现场|伴奏|纯音乐|电影|电视剧|主题曲|片尾曲|插曲|翻唱|原声|版)[^)\]）】]*[\)\]）】]"#,
        options: [.caseInsensitive]
    )
    private static let trailingNoise = try! NSRegularExpression(
        pattern: #"\s*[-–—]\s*(?:live|remaster(?:ed)?|single|ep|acoustic|demo|remix|radio\s*edit|instrumental|explicit|clean|deluxe|version|ver\.?|现场|伴奏).*$"#,
        options: [.caseInsensitive]
    )
    private static let featSuffix = try! NSRegularExpression(
        pattern: #"\s+(?:feat\.?|ft\.?|featuring)\s+.*$"#,
        options: [.caseInsensitive]
    )
    private static let anyBrackets = try! NSRegularExpression(
        pattern: #"\s*[\(\[（【][^)\]）】]+[\)\]）】]"#
    )

    static func simplify(_ text: String) -> String {
        let simplified = text.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? text
        let folded = simplified.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            (CharacterSet.alphanumerics.contains(scalar) || isCJK(scalar)) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    static func compactKey(_ text: String) -> String {
        simplify(text).replacingOccurrences(of: " ", with: "")
    }

    static func stripTitleNoise(_ title: String) -> String {
        var result = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for regex in [noiseBrackets, trailingNoise, featSuffix] {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if result.isEmpty { return title.trimmingCharacters(in: .whitespacesAndNewlines) }
        return result
    }

    static func stripAllBrackets(_ title: String) -> String {
        let range = NSRange(title.startIndex..., in: title)
        let stripped = anyBrackets.stringByReplacingMatches(in: title, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : stripped
    }

    static func extractArtists(_ artist: String) -> [String] {
        var pieces: [String] = []
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let rawParts = trimmed
            .replacingOccurrences(of: " feat. ", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: " ft. ", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: " featuring ", with: ",", options: .caseInsensitive)
            .components(separatedBy: CharacterSet(charactersIn: "&/,、;×"))
        for part in rawParts {
            let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            pieces.append(clean)
            let noBracket = stripAllBrackets(clean)
            if noBracket != clean && !noBracket.isEmpty { pieces.append(noBracket) }
            if let open = clean.firstIndex(where: { $0 == "(" || $0 == "（" }),
               let close = clean[clean.index(after: open)...].firstIndex(where: { $0 == ")" || $0 == "）" }) {
                let inner = String(clean[clean.index(after: open)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty { pieces.append(inner) }
            }
        }
        var seen = Set<String>()
        return pieces.filter { seen.insert(compactKey($0)).inserted }
    }

    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isCJK)
    }

    private static func isCJK(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0xAC00...0xD7AF: return true
        default: return false
        }
    }

    static func tokenOverlap(_ a: String, _ b: String) -> Double {
        let sa = Set(simplify(a).split(separator: " ").map(String.init))
        let sb = Set(simplify(b).split(separator: " ").map(String.init))
        guard !sa.isEmpty, !sb.isEmpty else { return 0 }
        let inter = sa.intersection(sb).count
        return Double(inter) / Double(min(sa.count, sb.count))
    }

    static func artistKey(_ name: String) -> String {
        let key = compactKey(name)
        return ["周杰伦","jaychou","周杰伦jaychou","jaychou周杰伦"].contains(key) ? "周杰伦" : key
    }

    private static func variants(_ title: String) -> Set<Int> {
        let text = simplify(title)
        let markers = [#"日语|日文|日本語|日本语|\bjapanese\b|\bjpn\b"#,
                       #"翻唱|カバー|\bcover\b"#, #"伴奏|纯音乐|\binstrumental\b|\bkaraoke\b|off vocal"#,
                       #"现场|演唱会|\blive\b"#, #"混音|\bremix\b"#, #"粤语|广东话|\bcantonese\b"#,
                       #"韩语|韩文|\bkorean\b"#, #"英语版|英文版|\benglish version\b"#,
                       #"不插电|\bacoustic\b"#, #"加速版|降速版|\bsped up\b|\bslowed\b"#]
        return Set(markers.indices.filter { text.range(of: markers[$0], options: .regularExpression) != nil })
    }

    static func matchesLanguage(_ body: String, title: String, artist: String) -> Bool {
        // Han characters alone don't imply Mandarin: Japanese originals can have Kanji titles.
        guard artistKey(artist) == "周杰伦", !variants(title).contains(0) else { return true }
        let kana = body.unicodeScalars.filter { (0x3041...0x30ff).contains($0.value) }.count
        return kana < 12 || kana * 10 < body.unicodeScalars.filter(isCJK).count
    }

    static func score(candidateTitle: String, candidateArtists: [String], candidateDuration: Double?,
                      synced: Bool, targetTitle: String, targetArtist: String, targetDuration: Double) -> Int {
        let tRaw = compactKey(targetTitle)
        let tClean = compactKey(stripTitleNoise(targetTitle))
        let tBare = compactKey(stripAllBrackets(stripTitleNoise(targetTitle)))
        let cRaw = compactKey(candidateTitle)
        let cClean = compactKey(stripTitleNoise(candidateTitle))
        let cBare = compactKey(stripAllBrackets(stripTitleNoise(candidateTitle)))
        guard !tRaw.isEmpty, !cRaw.isEmpty else { return -1000 }

        guard variants(candidateTitle) == variants(targetTitle),
              cRaw == tRaw || cClean == tClean || (!tBare.isEmpty && cBare == tBare),
              let lead = extractArtists(targetArtist).first,
              let candidate = candidateArtists.first.flatMap({ extractArtists($0).first }),
              !artistKey(lead).isEmpty, artistKey(lead) == artistKey(candidate) else { return -1000 }
        let titleScore = cRaw == tRaw ? 68 : (cClean == tClean ? 60 : 50)
        let artistScore = 40

        var durationScore = 0
        if let cd = candidateDuration, cd > 0, targetDuration > 0 {
            let diff = abs(cd - targetDuration)
            if diff <= 2.5 { durationScore = 26 }
            else if diff <= 5.5 { durationScore = 18 }
            else if diff <= 10.0 { durationScore = 6 }
            else if diff <= 16.0 { durationScore = -12 }
            else { return -1000 }
        }

        return titleScore + artistScore + durationScore + (synced ? 18 : 0)
    }
}

struct PerchLyrics {
    struct Line { let time: Double; let text: String }
    let lines: [Line]
    let synced: Bool
    fileprivate let source: String
    fileprivate var provider = "embedded"
    fileprivate var rank = 0
    init?(_ source: String) {
        guard !source.isEmpty, source.utf8.count <= 524288 else { return nil }
        self.source = source
        let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#)
        var timed = [Line](), plain = [String]()
        var offset = 0.0
        for raw in source.prefix(262144).components(separatedBy: .newlines).prefix(4000) {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, s.utf8.count <= 4096 else { continue }
            // Skip NetEase JSON metadata credit lines (e.g. {"t":0,"c":[...]}).
            if s.hasPrefix("{") && s.hasSuffix("}") { continue }
            if s.lowercased().hasPrefix("[offset:"), s.hasSuffix("]"), let n = Int(s.dropFirst(8).dropLast()) {
                offset = Double(n)/1000
                continue
            }
            let matches = stamp.matches(in:s,range:NSRange(s.startIndex...,in:s))
            guard let last = matches.last, let range = Range(last.range,in:s) else {
                if !s.hasPrefix("[") { plain.append(s) }
                continue
            }
            let text = String(s[range.upperBound...]).trimmingCharacters(in:.whitespaces)
            for match in matches.prefix(12) {
                guard let a = Range(match.range(at:1),in:s), let b = Range(match.range(at:2),in:s),
                      let min = Double(s[a]), let sec = Double(s[b].replacingOccurrences(of:":",with:".")), sec < 60 else { continue }
                timed.append(Line(time:min*60+sec,text:text))
            }
        }
        synced = !timed.isEmpty
        lines = timed.isEmpty ? plain.map { Line(time:0,text:$0) } :
            timed.sorted{$0.time < $1.time}.map { Line(time:$0.time-offset,text:$0.text) }
        if !lines.contains(where:{!$0.text.isEmpty}) { return nil }
    }
    func current(_ seconds: Double) -> Int {
        guard synced else { return -1 }
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo+hi)/2
            if lines[mid].time <= seconds { lo = mid+1 } else { hi = mid }
        }
        return lo-1
    }
    static func url(_ id: String) -> URL? {
        guard !id.isEmpty, id.count <= 32, id.allSatisfy({$0.isHexDigit}) else { return nil }
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
            .appendingPathComponent(AppEdition.supportFolder+"/Lyrics/"+id+".lrc")
    }
    static func local(_ id: String) -> Self? {
        guard let file = url(id), let data = try? Data(contentsOf:file),
              let raw = String(data:data,encoding:.utf8) else {return nil}
        return Self(raw)
    }
    static func online(_ track: MusicPlayback, artist: String) async -> Self? {
        await online(track, artist: artist, sourceMode: LyricsSourceMode.current)
    }

    static func online(_ track: MusicPlayback, artist: String, sourceMode: LyricsSourceMode) async -> Self? {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let singer = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, track.duration.isFinite, (1...3600).contains(track.duration) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        SystemProxyConfig.apply(to: config)
        let session = URLSession(configuration: config, delegate: LyricsNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let preferNetEase = sourceMode == .multi &&
            (LyricsQueryNormalizer.containsCJK(title) || LyricsQueryNormalizer.containsCJK(singer))

        if sourceMode == .lrclibOnly {
            return await fetchLRCLIB(session: session, track: track, artist: singer)
        }

        async let netease = fetchNetEase(session: session, track: track, artist: singer)
        async let lrclib = fetchLRCLIB(session: session, track: track, artist: singer)
        let (n, l) = await (netease, lrclib)
        guard !Task.isCancelled else { return nil }
        guard let n, let l else { return n ?? l }
        return n.rank == l.rank ? (preferNetEase ? n : l) : (n.rank > l.rank ? n : l)
    }

    private static func fetchLRCLIB(session: URLSession, track: MusicPlayback, artist: String) async -> Self? {
        let cleanTitle = LyricsQueryNormalizer.stripTitleNoise(track.title)
        let bareTitle = LyricsQueryNormalizer.stripAllBrackets(cleanTitle)
        let primaryArtist = LyricsQueryNormalizer.extractArtists(artist).first ?? artist

        // 1. Fast exact endpoint with raw and cleaned queries.
        var getPairs: [(String, String)] = []
        if !artist.isEmpty { getPairs.append((track.title, artist)) }
        if !primaryArtist.isEmpty && (cleanTitle != track.title || primaryArtist != artist) {
            getPairs.append((cleanTitle, primaryArtist))
        }
        if LyricsQueryNormalizer.artistKey(primaryArtist) == "周杰伦" {
            let alias = LyricsQueryNormalizer.compactKey(primaryArtist) == "jaychou" ? "周杰伦" : "Jay Chou"
            getPairs.append((cleanTitle,alias))
        }
        var bestFallback: Self?
        for (qTitle, qArtist) in getPairs {
            guard !Task.isCancelled, var components = URLComponents(string: "https://lrclib.net/api/get") else { break }
            components.queryItems = [
                .init(name: "track_name", value: qTitle),
                .init(name: "artist_name", value: qArtist),
                .init(name: "duration", value: String(Int(track.duration.rounded())))
            ]
            guard let url = components.url else { continue }
            var request = URLRequest(url: url, timeoutInterval: 5.5)
            request.setValue("Perch Desktop Lyrics", forHTTPHeaderField: "User-Agent")
            guard let (bytes, response) = try? await session.data(for: request), bytes.count <= 524288,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let parsed = evaluateLRCLIBObject(obj, targetTitle: track.title, targetArtist: artist, targetDuration: track.duration) else { continue }
            if parsed.score == 152 { return parsed.lyrics }
            if parsed.score > (bestFallback?.rank ?? 0) { bestFallback = parsed.lyrics }
        }

        // 2. Fuzzy /api/search fallback with normalized scoring.
        guard !Task.isCancelled, var searchComponents = URLComponents(string: "https://lrclib.net/api/search") else {
            return bestFallback
        }
        let query = primaryArtist.isEmpty ? bareTitle : "\(bareTitle) \(primaryArtist)"
        searchComponents.queryItems = [.init(name: "q", value: query)]
        guard let searchURL = searchComponents.url else { return bestFallback }
        var request = URLRequest(url: searchURL, timeoutInterval: 6)
        request.setValue("Perch Desktop Lyrics", forHTTPHeaderField: "User-Agent")
        guard let (bytes, response) = try? await session.data(for: request), bytes.count <= 524288,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] else {
            return bestFallback
        }
        var best: (score: Int, lyrics: Self)?
        for obj in list.prefix(12) {
            guard let candidate = evaluateLRCLIBObject(obj, targetTitle: track.title, targetArtist: artist, targetDuration: track.duration) else { continue }
            if best == nil || candidate.score > best!.score { best = candidate }
        }
        if let best, best.score > (bestFallback?.rank ?? 0) { return best.lyrics }
        return bestFallback
    }

    private static func evaluateLRCLIBObject(_ obj: [String: Any], targetTitle: String, targetArtist: String,
                                             targetDuration: Double) -> (score: Int, lyrics: Self)? {
        guard let name = obj["trackName"] as? String,
              let singer = obj["artistName"] as? String else { return nil }
        let syncedRaw = obj["syncedLyrics"] as? String ?? ""
        let plainRaw = obj["plainLyrics"] as? String ?? ""
        guard obj["instrumental"] as? Bool != true,
              var parsed = Self(syncedRaw) ?? Self(plainRaw),
              LyricsQueryNormalizer.matchesLanguage(parsed.source, title: targetTitle, artist: targetArtist) else { return nil }
        let duration = obj["duration"] as? Double
        let score = LyricsQueryNormalizer.score(
            candidateTitle: name, candidateArtists: [singer], candidateDuration: duration,
            synced: parsed.synced, targetTitle: targetTitle, targetArtist: targetArtist, targetDuration: targetDuration
        )
        guard score >= 70 else { return nil }
        parsed.provider = "lrclib"
        parsed.rank = score
        return (score, parsed)
    }

    private static func fetchNetEase(session: URLSession, track: MusicPlayback, artist: String) async -> Self? {
        let cleanTitle = LyricsQueryNormalizer.stripTitleNoise(track.title)
        let bareTitle = LyricsQueryNormalizer.stripAllBrackets(cleanTitle)
        let primaryArtist = LyricsQueryNormalizer.extractArtists(artist).first ?? artist
        let simplifiedTitle = cleanTitle.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? cleanTitle
        let simplifiedArtist = primaryArtist.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? primaryArtist

        var queries: [String] = []
        let q1 = primaryArtist.isEmpty ? cleanTitle : "\(cleanTitle) \(primaryArtist)"
        queries.append(q1)
        let q2 = simplifiedArtist.isEmpty ? simplifiedTitle : "\(simplifiedTitle) \(simplifiedArtist)"
        if q2 != q1 { queries.append(q2) }
        if bareTitle != cleanTitle {
            let q3 = primaryArtist.isEmpty ? bareTitle : "\(bareTitle) \(primaryArtist)"
            if !queries.contains(q3) { queries.append(q3) }
        }

        var ranked: [(id: Int, score: Int)] = []
        var seenIDs = Set<Int>()
        for query in queries.prefix(2) {
            guard !Task.isCancelled else { return nil }
            let songs = await searchNetEaseSongs(session: session, query: query)
            for song in songs {
                guard seenIDs.insert(song.id).inserted else { continue }
                let score = LyricsQueryNormalizer.score(
                    candidateTitle: song.name, candidateArtists: song.artists, candidateDuration: song.duration,
                    synced: false, targetTitle: track.title, targetArtist: artist, targetDuration: track.duration
                )
                if score >= 68 { ranked.append((song.id, score)) }
            }
            if ranked.contains(where: { $0.score >= 100 }) { break }
        }

        ranked.sort { $0.score > $1.score }
        var plainFallback: Self?
        for candidate in ranked.prefix(2) {
            guard !Task.isCancelled else { return plainFallback }
            if var parsed = await fetchNetEaseLyric(session: session, songID: candidate.id),
               LyricsQueryNormalizer.matchesLanguage(parsed.source, title: track.title, artist: artist) {
                parsed.provider = "netease"
                parsed.rank = candidate.score + (parsed.synced ? 18 : 0)
                if parsed.synced { return (plainFallback?.rank ?? 0) > parsed.rank ? plainFallback : parsed }
                if plainFallback == nil { plainFallback = parsed }
            }
        }
        return plainFallback
    }

    private static func searchNetEaseSongs(session: URLSession, query: String) async -> [(id: Int, name: String, artists: [String], duration: Double?)] {
        guard let url = URL(string: "https://music.163.com/api/search/get/web") else { return [] }
        var form = URLComponents()
        form.queryItems = [
            .init(name: "s", value: query),
            .init(name: "type", value: "1"),
            .init(name: "offset", value: "0"),
            .init(name: "total", value: "true"),
            .init(name: "limit", value: "8")
        ]
        var request = URLRequest(url: url, timeoutInterval: 5.5)
        request.httpMethod = "POST"
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue("appver=1.5.0.75771; os=pc", forHTTPHeaderField: "Cookie")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        guard let (bytes, response) = try? await session.data(for: request), bytes.count <= 524288,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else { return [] }

        return songs.compactMap { song in
            guard let id = song["id"] as? Int, let name = song["name"] as? String else { return nil }
            let artists = (song["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let durationMs = (song["duration"] as? NSNumber)?.doubleValue
            let duration = durationMs.map { $0 / 1000.0 }
            return (id, name, artists, duration)
        }
    }

    private static func fetchNetEaseLyric(session: URLSession, songID: Int) async -> Self? {
        guard let url = URL(string: "https://music.163.com/api/song/lyric?id=\(songID)&lv=1&tv=-1") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5.5)
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue("appver=1.5.0.75771; os=pc", forHTTPHeaderField: "Cookie")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        guard let (bytes, response) = try? await session.data(for: request), bytes.count <= 524288,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let lrc = root["lrc"] as? [String: Any],
              let raw = lrc["lyric"] as? String else { return nil }
        return Self(raw)
    }
}
// Imported files remain in Application Support; only replaceable matches go in Caches.
// Memory is owned by the main thread. Disk writes are serialized off the UI thread.
final class MusicLyricsCache {
    private let directory: URL
    private let writer = DispatchQueue(label:"Perch.lyrics.cache", qos:.utility)
    private var recent: [String:PerchLyrics] = [:]
    private var order: [String] = []
    init(directory: URL = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent(AppEdition.supportFolder+"/Lyrics-v1")) {
        self.directory = directory
    }
    private func key(_ song: MusicPlayback) -> String {
        let mode = UserDefaults.standard.bool(forKey: "PerchOnlineLyrics") ? LyricsSourceMode.current.rawValue : "offline"
        let identity = mode + ":" + song.trackID + ":" + song.title
        return SHA256.hash(data:Data(identity.utf8)).map {String(format:"%02x",$0)}.joined()
    }
    private func remember(_ value: PerchLyrics, _ id: String) {
        recent[id] = value
        order.removeAll { $0 == id }
        order.append(id)
        if order.count > 24 { recent.removeValue(forKey:order.removeFirst()) }
    }
    func get(_ song: MusicPlayback, refresh: Bool = false) -> PerchLyrics? {
        let id = key(song)
        if !refresh, let hit = recent[id] { remember(hit,id); return hit }
        if let local = PerchLyrics.local(song.trackID) { remember(local,id); return local }
        guard !refresh else { return nil }
        let url = directory.appendingPathComponent(id+".lrc")
        guard let data = try? Data(contentsOf:url), let text = String(data:data,encoding:.utf8),
              var parsed = PerchLyrics(text) else { return nil }
        if text.hasPrefix("[perch-source:") {
            parsed.provider = String(text.dropFirst(14).prefix(while: { $0 != "]" }))
        } else { parsed.provider = "legacy" }
        remember(parsed,id)
        return parsed
    }
    func store(_ lyrics: PerchLyrics, for song: MusicPlayback, imported: Bool = false) {
        let id = key(song)
        remember(lyrics,id)
        guard !imported else { return }
        let folder = directory
        writer.async {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at:folder,withIntermediateDirectories:true)
                let text = "[perch-source:\(lyrics.provider)]\n" + lyrics.source
                try Data(text.utf8).write(to:folder.appendingPathComponent(id+".lrc"),options:.atomic)
                let files = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey])
                    .filter { $0.pathExtension == "lrc" && $0.lastPathComponent.count == 68 }
                guard files.count > 256 else {return}
                let dated = files.map { ($0,(try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
                for entry in dated.sorted(by:{$0.1 < $1.1}).prefix(files.count-256) {
                    try? fm.removeItem(at:entry.0)
                }
            } catch { /* Memory hits still work when the disk cache is unavailable. */ }
        }
    }
}

private final class LyricsNoRedirect: NSObject,URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,task: URLSessionTask,willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,completionHandler: @escaping (URLRequest?)->Void) { completionHandler(nil) }
}

enum LyricPalette {
    // Refined cool-charcoal graphite for daytime Liquid Glass readability without harsh #000000 ink.
    static let dayGraphite = NSColor(srgbRed: 0x1E / 255.0, green: 0x22 / 255.0, blue: 0x2B / 255.0, alpha: 1.0)

    static func primaryColor(dark: Bool) -> NSColor {
        dark ? NSColor.white.withAlphaComponent(0.98) : dayGraphite.withAlphaComponent(0.90)
    }

    static func compactColor(dark: Bool) -> NSColor {
        dark ? NSColor.white.withAlphaComponent(0.96) : dayGraphite.withAlphaComponent(0.90)
    }

    static func secondaryColor(dark: Bool, alpha: CGFloat) -> NSColor {
        (dark ? NSColor.white : dayGraphite).withAlphaComponent(alpha)
    }

    static func dayHalo(strong: Bool) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: strong ? 0.62 : 0.34)
        shadow.shadowBlurRadius = strong ? 1.8 : 1.2
        shadow.shadowOffset = .zero
        return shadow
    }
}

final class LyricsLines: NSView {
    override var allowsVibrancy: Bool { false }
    var lyrics: PerchLyrics? { didSet { motion?.invalidate(); highlighted = -1; followAt = 0; center = 0; needsDisplay = true } }
    var message = "正在读取歌词…" { didSet {needsDisplay = true} }
    var accentColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    var progress: CGFloat = 0 { didSet { if abs(oldValue - progress) >= 0.004 { needsDisplay = true } } }
    private var center: CGFloat = 0
    private var highlighted = -1
    private var followAt: TimeInterval = 0
    private var dragY: CGFloat = 0
    private var dragCenter: CGFloat = 0
    private var dragMoved = false
    private var motion: Timer?
    private let fadeMask = CAGradientLayer()
    private var now: TimeInterval {ProcessInfo.processInfo.systemUptime}
    var dragging = false
    var released: (() -> Void)?
    var onEmptyClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        fadeMask.locations = [0.0, 0.17, 0.83, 1.0]
        fadeMask.startPoint = CGPoint(x: 0.5, y: 0)
        fadeMask.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.mask = fadeMask
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = bounds
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {true}
    override func mouseDown(with event: NSEvent) {
        dragging = true; dragMoved = false; motion?.invalidate(); dragY = event.locationInWindow.y; dragCenter = center
    }
    override func mouseDragged(with event: NSEvent) {
        if abs(event.locationInWindow.y - dragY) >= 4 { dragMoved = true }
        browse(dragCenter+(event.locationInWindow.y-dragY)/20)
    }
    override func mouseUp(with event: NSEvent) {
        let clicked = !dragMoved
        dragging = false
        browse(center.rounded())
        released?()
        if clicked && lyrics == nil { onEmptyClick?() }
    }
    override func scrollWheel(with event: NSEvent) {
        browse(center-event.scrollingDeltaY/(event.hasPreciseScrollingDeltas ? 20 : 1))
    }
    private func browse(_ value: CGFloat) {
        motion?.invalidate()
        center = min(CGFloat(max(0,(lyrics?.lines.count ?? 0)-1)),max(0,value))
        followAt = now+4
        needsDisplay = true
    }
    func update(index: Int, reduced: Bool) {
        if highlighted != index {highlighted = index; needsDisplay = true}
        guard !dragging, now >= followAt, lyrics?.synced == true else { return }
        let to = CGFloat(max(0,index))
        if motion?.isValid == true || to == center {return}
        let start = now, from = center
        if reduced || isHidden || abs(from-to)>4 {center = to; needsDisplay = true;return}
        let t = Timer(timeInterval:1/45,repeats:true) { [weak self] timer in
            guard let self else {timer.invalidate();return}
            let p = (self.now-start)/0.24
            self.center = GlassMotion.mix(from,to,GlassMotion.ease(p))
            self.needsDisplay = true
            if p>=1 {timer.invalidate()}
        }
        motion=t
        RunLoop.main.add(t,forMode:.common)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect:NSRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center; style.lineBreakMode = .byTruncatingTail
        let rows = lyrics?.lines ?? [.init(time:0,text:message)]
        let dark = AppAppearanceMode.isDark
        let strongHalo: NSShadow? = dark ? nil : LyricPalette.dayHalo(strong: true)
        let softHalo: NSShadow? = dark ? nil : LyricPalette.dayHalo(strong: false)
        let midY = bounds.midY + 2
        for i in min(rows.count,max(0,Int(center)-2))..<max(0,min(rows.count,Int(center)+3)) {
            let delta = CGFloat(i)-center
            let highlight = i == highlighted && lyrics?.synced == true
            let isMessage = lyrics == nil
            let font = NSFont.systemFont(ofSize:highlight ? 13 : 11.2,weight:highlight ? .semibold : .regular)
            let distance = abs(delta)
            let neighborAlpha = dark ? max(0.24, 0.58 - distance * 0.16) : max(0.28, 0.54 - distance * 0.14)
            let textColor: NSColor
            if highlight {
                textColor = LyricPalette.primaryColor(dark: dark)
            } else if isMessage {
                textColor = LyricPalette.secondaryColor(dark: dark, alpha: dark ? 0.80 : 0.76)
            } else {
                textColor = LyricPalette.secondaryColor(dark: dark, alpha: neighborAlpha)
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: style,
                .foregroundColor: textColor,
            ]
            if let halo = highlight ? strongHalo : softHalo {
                attrs[.shadow] = halo
            }
            (rows[i].text as NSString).draw(in:NSRect(x:6,y:midY-8.5-delta*20,width:max(0,bounds.width-12),height:18),
                withAttributes:attrs)
        }
        // Subtle 2pt track progress hairline at the bottom of the lyrics pane.
        let trackRect = NSRect(x: 10, y: 1.5, width: max(0, bounds.width - 20), height: 2)
        if trackRect.width > 8 {
            LyricPalette.secondaryColor(dark: dark, alpha: dark ? 0.14 : 0.12).setFill()
            NSBezierPath(roundedRect: trackRect, xRadius: 1, yRadius: 1).fill()
            let filledW = trackRect.width * min(1, max(0, progress))
            if filledW > 1 {
                accentColor.withAlphaComponent(dark ? 0.75 : 0.80).setFill()
                NSBezierPath(roundedRect: NSRect(x: trackRect.minX, y: trackRect.minY, width: filledW, height: 2),
                             xRadius: 1, yRadius: 1).fill()
            }
        }
    }
}
