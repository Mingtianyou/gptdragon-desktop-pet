import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = Array(CommandLine.arguments.dropFirst())
guard let rootPath = args.first else {
    fputs("用法：compress-actions-heic <Actions目录> [质量0-100，默认88] [--allow-fallback]\n", stderr)
    exit(2)
}
let allowFallback = args.contains("--allow-fallback")
let numericArg = args.dropFirst().first { !$0.hasPrefix("--") }
let qualityPct = max(50, min(100, Int(numericArg ?? "88") ?? 88))
let quality = Double(qualityPct) / 100.0
let root = URL(fileURLWithPath: rootPath, isDirectory: true)
let fm = FileManager.default

var pngs: [URL] = []
if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
    for case let url as URL in enumerator {
        if url.pathExtension.lowercased() == "png" {
            pngs.append(url)
        }
    }
}
pngs.sort { $0.path < $1.path }

if pngs.isEmpty {
    print("HEIC 压缩跳过：Actions 目录中无待转码 PNG 条带（已为压缩素材）。")
    exit(0)
}

@Sendable func hasAlphaChannel(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: return false
    default: return true
    }
}

@Sendable func convertOne(_ pngURL: URL, quality: Double) -> Result<(orig: Int64, out: Int64, converted: Bool), Error> {
    let fm = FileManager.default
    do {
        let origSize = Int64((try fm.attributesOfItem(atPath: pngURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
        guard let src = CGImageSourceCreateWithURL(pngURL as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return .failure(NSError(domain: "HEICCompress", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取 PNG: \(pngURL.path)"]))
        }
        let heicURL = pngURL.deletingPathExtension().appendingPathExtension("heic")
        guard let dest = CGImageDestinationCreateWithURL(heicURL as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            return .failure(NSError(domain: "HEICCompress", code: 2, userInfo: [NSLocalizedDescriptionKey: "当前环境不支持 HEIC 编码"]))
        }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? fm.removeItem(at: heicURL)
            return .failure(NSError(domain: "HEICCompress", code: 3, userInfo: [NSLocalizedDescriptionKey: "HEIC 编码失败（可能缺少系统 HEVC 编码服务）: \(pngURL.lastPathComponent)"]))
        }
        guard let checkSrc = CGImageSourceCreateWithURL(heicURL as CFURL, nil),
              let checkCG = CGImageSourceCreateImageAtIndex(checkSrc, 0, nil),
              checkCG.width == cg.width,
              checkCG.height == cg.height,
              (!hasAlphaChannel(cg) || hasAlphaChannel(checkCG)) else {
            try? fm.removeItem(at: heicURL)
            return .failure(NSError(domain: "HEICCompress", code: 4, userInfo: [NSLocalizedDescriptionKey: "HEIC 校验未通过: \(pngURL.path)"]))
        }
        let heicSize = Int64((try fm.attributesOfItem(atPath: heicURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
        if heicSize > 0 && heicSize < origSize {
            try fm.removeItem(at: pngURL)
            return .success((origSize, heicSize, true))
        } else {
            try? fm.removeItem(at: heicURL)
            return .success((origSize, origSize, false))
        }
    } catch {
        return .failure(error)
    }
}

let firstRes = convertOne(pngs[0], quality: quality)
switch firstRes {
case .failure(let err):
    if allowFallback {
        fputs("HEIC 编码不可用，已回退保留 PNG：\(err.localizedDescription)\n", stderr)
        exit(0)
    }
    fputs("HEIC 压缩失败：\(err.localizedDescription)\n", stderr)
    exit(1)
case .success:
    break
}

let lock = NSLock()
var totalOrig: Int64 = 0
var totalOut: Int64 = 0
var convertedCount = 0
var firstFailure: String?

if case .success(let firstStats) = firstRes {
    totalOrig += firstStats.orig
    totalOut += firstStats.out
    if firstStats.converted { convertedCount += 1 }
}

let remaining = Array(pngs.dropFirst())
let workers = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 6))
let sem = DispatchSemaphore(value: workers)
let startTime = CFAbsoluteTimeGetCurrent()

DispatchQueue.concurrentPerform(iterations: remaining.count) { idx in
    sem.wait()
    defer { sem.signal() }
    let failedAlready = lock.withLock { firstFailure != nil }
    if failedAlready { return }
    switch convertOne(remaining[idx], quality: quality) {
    case .success(let stats):
        lock.withLock {
            totalOrig += stats.orig
            totalOut += stats.out
            if stats.converted { convertedCount += 1 }
        }
    case .failure(let err):
        lock.withLock {
            if firstFailure == nil { firstFailure = err.localizedDescription }
        }
    }
}

if let failure = firstFailure {
    fputs("HEIC 批量压缩失败：\(failure)\n", stderr)
    exit(1)
}

let elapsed = CFAbsoluteTimeGetCurrent() - startTime
let origMB = Double(totalOrig) / (1024.0 * 1024.0)
let outMB = Double(totalOut) / (1024.0 * 1024.0)
let savedPct = totalOrig > 0 ? (1.0 - Double(totalOut) / Double(totalOrig)) * 100.0 : 0
print(String(format: "HEIC q=%d 转码完成：%d/%d 张条带，%.1f MB → %.1f MB（瘦身 %.1f%%，耗时 %.1fs）",
             qualityPct, convertedCount, pngs.count, origMB, outMB, savedPct, elapsed))
