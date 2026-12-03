import AppKit
import ImageIO

enum PackMotion: String, CaseIterable {
    case idle, work, blocked, wait, complete, greet, lift, sing, left, right

    var title: String {
        switch self {
        case .idle: return "待机"
        case .work: return "工作"
        case .blocked: return "受阻"
        case .wait: return "等待"
        case .complete: return "完成"
        case .greet: return "打招呼"
        case .lift: return "拎起"
        case .sing: return "唱歌"
        case .left: return "向左移动"
        case .right: return "向右移动"
        }
    }

    var loops: Bool { self != .blocked && self != .complete && self != .greet }
}

struct CharacterPack: Equatable {
    struct Clip: Decodable {
        let frames: Int
        let fps: Int
    }

    struct Manifest: Decodable {
        let version: Int
        let id: String
        let name: String
        let author: String
        let license: String
        let actions: [String: Clip]
    }

    enum ImportError: LocalizedError {
        case manifest, frame(String), duplicate, tooLarge, invalidInstallation

        var errorDescription: String? {
            switch self {
            case .manifest: return "角色包清单有误。需要有效的 ID、角色名、作者、许可，以及待机动作。"
            case .frame(let name): return "无法读取 \(name)。请提供 384 × 416 的透明 PNG。"
            case .duplicate: return "已安装这个角色 ID。"
            case .tooLarge: return "单帧 PNG 不能超过 2 MiB，全部动作 PNG 与预览合计不能超过 128 MiB。"
            case .invalidInstallation: return "找不到桌宠已安装的角色包。"
            }
        }
    }

    let manifest: Manifest
    let directory: URL
    var id: String { manifest.id }
    var title: String { manifest.name }
    var previewURL: URL {
        let preview = directory.appendingPathComponent("preview.png")
        return FileManager.default.fileExists(atPath: preview.path) ? preview : frameURL(.idle, 0)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.directory == rhs.directory }

    private static var storage: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppEdition.supportFolder, isDirectory: true)
            .appendingPathComponent("Characters", isDirectory: true)
    }

    static func bundledGlow(in bundle: Bundle = .main) -> Self? {
        guard let directory = bundle.resourceURL?.appendingPathComponent("PerchGlow", isDirectory: true),
              let pack = try? load(directory), pack.id == "perch-glow",
              imageSource(pack.frameURL(.idle, 0)) != nil else { return nil }
        return pack
    }

    static func installed() -> [Self] {
        let directories = (try? FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil,
                                                                       options: [.skipsHiddenFiles])) ?? []
        return directories.compactMap { directory in
            guard let pack = try? Self.load(directory), pack.id != "perch-glow", pack.id == directory.lastPathComponent,
                  Self.imageSource(pack.frameURL(.idle, 0)) != nil else { return nil }
            return pack
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func load(_ directory: URL) throws -> Self {
        guard isDirectory(directory) else { throw ImportError.manifest }
        let file = directory.appendingPathComponent("manifest.json")
        guard let size = try? fileSize(file), size <= 16 * 1024,
              let data = try? Data(contentsOf: file),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.version == 1,
              manifest.id.range(of: #"\A[a-z0-9][a-z0-9._-]{0,63}\z"#, options: .regularExpression) != nil,
              manifest.id != "dragon", manifest.id != "jiyingying",
              validText(manifest.name, max: 32), validText(manifest.author, max: 80),
              validText(manifest.license, max: 200),
              manifest.actions[PackMotion.idle.rawValue] != nil,
              manifest.actions.allSatisfy({ key, clip in
                  PackMotion(rawValue: key) != nil && (1...240).contains(clip.frames) && (1...30).contains(clip.fps)
              }) else { throw ImportError.manifest }
        return Self(manifest: manifest, directory: directory)
    }

    private static func validText(_ value: String, max: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            value.count <= max && value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    private static func fileSize(_ url: URL) throws -> Int {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let count = values.fileSize,
              count > 0 else { throw ImportError.frame(url.lastPathComponent) }
        return count
    }

    private static func imageSource(_ url: URL) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == "public.png", CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              props[kCGImagePropertyPixelWidth] as? Int == 384, props[kCGImagePropertyPixelHeight] as? Int == 416,
              props[kCGImagePropertyHasAlpha] as? Bool == true else { return nil }
        return source
    }

    static func install(from directory: URL, storedIn storage: URL = storage) throws -> Self {
        let source = try load(directory)
        guard source.id != "perch-glow" else { throw ImportError.duplicate }
        let fm = FileManager.default
        let destination = storage.appendingPathComponent(source.id, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else { throw ImportError.duplicate }
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)
        let staging = storage.appendingPathComponent(".import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let staged = Self(manifest: source.manifest, directory: staging)
        var size = 0
        func copyPNG(_ from: URL, to: URL, label: String) throws {
            let bytes = try fileSize(from)
            size += bytes
            guard bytes <= 2 * 1024 * 1024, size <= 128 * 1024 * 1024 else { throw ImportError.tooLarge }
            try fm.copyItem(at: from, to: to)
            guard try fileSize(to) == bytes,
                  let image = imageSource(to),
                  CGImageSourceCreateImageAtIndex(image, 0, nil) != nil else { throw ImportError.frame(label) }
        }
        try fm.copyItem(at: source.directory.appendingPathComponent("manifest.json"),
                        to: staging.appendingPathComponent("manifest.json"))
        _ = try load(staging)
        for (name, clip) in source.manifest.actions {
            guard let motion = PackMotion(rawValue: name),
                  isDirectory(source.directory.appendingPathComponent(name)) else { throw ImportError.frame(name) }
            try fm.createDirectory(at: staging.appendingPathComponent(name), withIntermediateDirectories: false)
            for frame in 0..<clip.frames {
                try copyPNG(source.frameURL(motion, frame), to: staged.frameURL(motion, frame),
                            label: "\(name)/" + String(format: "%03d.png", frame))
            }
        }
        let preview = directory.appendingPathComponent("preview.png")
        if fm.fileExists(atPath: preview.path) {
            try copyPNG(preview, to: staging.appendingPathComponent("preview.png"), label: "preview.png")
        }
        let pack = try load(staging)
        guard pack.id == source.id, pack.manifest.actions.allSatisfy({ key, clip in
            source.manifest.actions[key]?.frames == clip.frames && source.manifest.actions[key]?.fps == clip.fps
        }), pack.manifest.actions.count == source.manifest.actions.count else { throw ImportError.manifest }
        try fm.moveItem(at: staging, to: destination)
        return Self(manifest: pack.manifest, directory: destination)
    }

    func moveToTrash(storedIn storage: URL = storage) throws {
        let expected = storage.appendingPathComponent(id, isDirectory: true).standardizedFileURL
        guard directory.standardizedFileURL.path == expected.path, Self.isDirectory(directory),
              directory.resolvingSymlinksInPath().deletingLastPathComponent().path == storage.resolvingSymlinksInPath().path else {
            throw ImportError.invalidInstallation
        }
        try FileManager.default.trashItem(at: directory, resultingItemURL: nil)
        Self.queue.sync { Self.cache.removeAllObjects() }
    }

    func clip(_ motion: PackMotion) -> Clip? { manifest.actions[motion.rawValue] }

    private func frameURL(_ motion: PackMotion, _ index: Int) -> URL {
        directory.appendingPathComponent(motion.rawValue, isDirectory: true)
            .appendingPathComponent(String(format: "%03d.png", index))
    }

    private static let cache: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
    private static let queue = DispatchQueue(label: "local.codex.gptdragon.character-frames", qos: .userInitiated)
    private static let prefetch = DispatchSemaphore(value: 1)

    func frame(_ motion: PackMotion, _ index: Int) -> CGImage? {
        let url = frameURL(motion, index)
        if let image = Self.cache.object(forKey: url as NSURL) { return image }
        guard let source = Self.imageSource(url),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        Self.cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        return image
    }

    func prefetch(_ motion: PackMotion, _ index: Int) {
        guard Self.cache.object(forKey: frameURL(motion, index) as NSURL) == nil,
              Self.prefetch.wait(timeout: .now()) == .success else { return }
        Self.queue.async {
            defer { Self.prefetch.signal() }
            _ = frame(motion, index)
        }
    }
}
