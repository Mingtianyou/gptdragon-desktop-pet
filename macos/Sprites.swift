import AppKit
import ImageIO

// Source videos contain isolated chroma corruption at these frames.  Holding
// the closest intact neighbor keeps the original timing and avoids warping.
private let videoFrameRepairs: [String: [Int: Int]] = [
    "idle": [10:11, 60:59, 110:111, 160:161, 210:211],
    "work": [10:11, 60:59, 110:111],
    "blocked": [60:59, 110:111],
    // Three additional frames briefly jump away from their neighbors.
    "celebrate": [10:11, 60:59, 110:111, 143:142, 160:161, 178:179, 182:183, 210:209],
    "greet": [10:9, 60:59, 110:111, 160:159, 210:211],
    "hair": [10:11, 60:59, 110:111, 160:159],
    "happy": [10:9, 60:61, 110:111, 160:159, 210:211],
    "run": [10:11, 60:59, 110:111],
    "lift": [10:11, 60:61, 110:111],
    "tail": [10:9, 60:61, 110:111]
]

extension Bundle {
    func actionStripURL(_ name: String, index: Int) -> URL? {
        let file = String(format: "%03d", index)
        let subdir = "Actions/\(name)"
        return url(forResource: file, withExtension: "heic", subdirectory: subdir)
            ?? url(forResource: file, withExtension: "png", subdirectory: subdir)
    }
}

func stableVideoFrame(_ name: String, frame: Int) -> Int {
    videoFrameRepairs[name]?[frame] ?? frame
}

// Only the original, hand-drawn sprite rows are loaded.
final class SpriteRows {
    private let cache = NSCache<NSNumber, CGImage>()
    init() {
        cache.countLimit = 2
        cache.totalCostLimit = 3 * 1024 * 1024
    }
    func releaseIdle() {}

    func frame(row: Int, column: Int) -> CGImage? {
        let key = NSNumber(value: row)
        let image: CGImage
        if let cached = cache.object(forKey: key) { image = cached }
        else {
            guard let path = Bundle.main.url(forResource: "row-\(row)", withExtension: "png", subdirectory: "Rows"),
                  let source = CGImageSourceCreateWithURL(path as CFURL, nil),
                  let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { return nil }
            image = decoded
            cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        }
        return image.cropping(to: CGRect(x: column * 192, y: 0, width: 192, height: 208))
    }
}

// Four-frame transparent strips are decoded on demand. Only a small bounded
// set stays resident; the next strip is prepared away from the UI thread.
extension SpriteRows {
    static let standardActionWidth = 384
    static let flightActionWidth = 416
    private static let actionCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 88 * 1024 * 1024
        cache.countLimit = 80
        return cache
    }()
    private static let actionQueue = DispatchQueue(label: "local.codex.gptdragon.actions", qos: .userInitiated)
    private static let actionLock = NSLock()
    private static var queued: Set<String> = []
    private static var cacheGeneration: UInt64 = 0

    static func clearActionCache() {
        actionLock.withLock {
            cacheGeneration &+= 1
            actionCache.removeAllObjects()
        }
    }

    private func packHalfStride(_ decoded: CGImage, name: String, index: Int) -> CGImage? {
        let frameW = decoded.width / 4
        let height = decoded.height
        guard frameW > 0, height > 0 else { return nil }
        let outW = frameW * 2
        guard let cs = decoded.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: outW, height: height, bitsPerComponent: 8,
                                  bytesPerRow: outW * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for halfSlot in 0..<2 {
            let logical = index * 4 + halfSlot * 2
            let repaired = stableVideoFrame(name, frame: logical)
            let srcSlot = (repaired / 4 == index) ? (repaired % 4) : (halfSlot * 2)
            if let frameImg = decoded.cropping(to: CGRect(x: srcSlot * frameW, y: 0, width: frameW, height: height)) {
                ctx.draw(frameImg, in: CGRect(x: halfSlot * frameW, y: 0, width: frameW, height: height))
            }
        }
        return ctx.makeImage()
    }

    private func loadActionStrip(_ name: String, index: Int, halfStride: Bool = false, prefetchGeneration: UInt64? = nil) -> CGImage? {
        let key = (halfStride ? "\(name)#2/\(index)" : "\(name)/\(index)") as NSString
        let generation = Self.actionLock.withLock { Self.cacheGeneration }
        guard prefetchGeneration == nil || prefetchGeneration == generation else { return nil }
        if let cached = Self.actionCache.object(forKey: key) { return cached }
        guard let url = Bundle.main.actionStripURL(name, index: index),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: !halfStride] as CFDictionary) else { return nil }
        let image = halfStride ? (packHalfStride(decoded, name: name, index: index) ?? decoded) : decoded
        Self.actionLock.withLock {
            if generation == Self.cacheGeneration {
                Self.actionCache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
            }
        }
        return image
    }
    func actionFrame(_ name: String, frame: Int, halfStride: Bool = false) -> CGImage? {
        if halfStride {
            let evenFrame = (max(0, frame) / 2) * 2
            let index = evenFrame / 4
            guard let image = loadActionStrip(name, index: index, halfStride: true) else { return nil }
            let slots = image.width >= Self.standardActionWidth * 4 ? 4 : 2
            let width = image.width / slots
            guard (width == Self.standardActionWidth || width == Self.flightActionWidth),
                  image.height == 416 || (width == Self.flightActionWidth && (image.height == 448 || image.height == 544)) else { return nil }
            let slot = slots == 2 ? ((evenFrame % 4) / 2) : (evenFrame % 4)
            return image.cropping(to: CGRect(x: slot * width, y: 0, width: width, height: image.height))
        }
        let selected = stableVideoFrame(name, frame: frame)
        guard selected >= 0, let image = loadActionStrip(name, index: selected / 4) else { return nil }
        let width = image.width / 4
        guard (width == Self.standardActionWidth || width == Self.flightActionWidth),
              image.height == 416 || (width == Self.flightActionWidth && (image.height == 448 || image.height == 544)) else { return nil }
        return image.cropping(to: CGRect(x: (selected % 4) * width, y: 0, width: width, height: image.height))
    }
    func prefetchAction(_ name: String, frame: Int, halfStride: Bool = false) {
        let selected = halfStride ? (max(0, frame) / 2) * 2 : stableVideoFrame(name, frame: frame)
        guard selected >= 0 else { return }
        let index = selected / 4, key = halfStride ? "\(name)#2/\(index)" : "\(name)/\(index)"
        if Self.actionCache.object(forKey: key as NSString) != nil { return }
        let generation: UInt64? = Self.actionLock.withLock {
            Self.queued.insert(key).inserted ? Self.cacheGeneration : nil
        }
        guard let generation else { return }
        Self.actionQueue.async { [weak self] in
            _ = self?.loadActionStrip(name, index: index, halfStride: halfStride, prefetchGeneration: generation)
            _ = Self.actionLock.withLock { Self.queued.remove(key) }
        }
    }
}
