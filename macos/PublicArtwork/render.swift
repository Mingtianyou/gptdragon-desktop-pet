import CoreGraphics
import Foundation
import ImageIO

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let pack = output.appendingPathComponent("PerchGlow", isDirectory: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let fileManager = FileManager.default

func color(_ hex: UInt32, _ opacity: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: opacity)
}

func fill(_ ctx: CGContext, _ rect: CGRect, _ tint: CGColor) {
    ctx.setFillColor(tint)
    ctx.fillEllipse(in: rect)
}

func stroke(_ ctx: CGContext, _ points: [CGPoint], _ tint: CGColor, _ width: CGFloat) {
    guard let first = points.first else { return }
    ctx.beginPath()
    ctx.move(to: first)
    points.dropFirst().forEach { ctx.addLine(to: $0) }
    ctx.setStrokeColor(tint)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
}

func spark(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ tint: CGColor) {
    ctx.setFillColor(tint)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: x, y: y - radius))
    ctx.addQuadCurve(to: CGPoint(x: x + radius, y: y), control: CGPoint(x: x + 2, y: y - 2))
    ctx.addQuadCurve(to: CGPoint(x: x, y: y + radius), control: CGPoint(x: x + 2, y: y + 2))
    ctx.addQuadCurve(to: CGPoint(x: x - radius, y: y), control: CGPoint(x: x - 2, y: y + 2))
    ctx.addQuadCurve(to: CGPoint(x: x, y: y - radius), control: CGPoint(x: x - 2, y: y - 2))
    ctx.fillPath()
}

func draw(_ action: String, frame: Int, count: Int, icon: Bool = false) -> CGImage {
    let width = icon ? 1024 : 384
    let height = icon ? 1024 : 416
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    if icon {
        ctx.translateBy(x: -67, y: -258)
        ctx.scaleBy(x: 3.02, y: 3.02)
    }
    let time = CGFloat(frame) / CGFloat(count)
    let sweep = 2 * .pi * time
    let pulse = pow(sin(.pi * time), 2)
    let moving = action == "left" || action == "right"
    let waving = action == "greet"
    let complete = action == "complete"
    let work = action == "work"
    let singing = action == "sing"
    let blocked = action == "blocked"
    let hop: CGFloat = complete ? -30 * pulse : moving ? -8 * (1 - cos(2 * sweep)) : 0
    let lean: CGFloat = action == "left" ? -6 : action == "right" ? 6 : action == "lift" ? sin(sweep) * 7 : 0
    let shrink: CGFloat = 1 + 0.012 * (1 - cos(sweep)) - (blocked ? 0.052 * pulse : 0)
    let lift: CGFloat = action == "lift" ? -14 - 3 * cos(sweep) : 0
    ctx.translateBy(x: lean, y: hop + lift)
    ctx.translateBy(x: 192, y: 366)
    ctx.scaleBy(x: 1 - (shrink - 1) * 0.5, y: shrink)
    ctx.translateBy(x: -192, y: -366)

    let shape = CGMutablePath()
    shape.move(to: CGPoint(x: 192, y: 117))
    shape.addCurve(to: CGPoint(x: 321, y: 220), control1: CGPoint(x: 266, y: 117), control2: CGPoint(x: 308, y: 154))
    shape.addCurve(to: CGPoint(x: 289, y: 343), control1: CGPoint(x: 334, y: 281), control2: CGPoint(x: 320, y: 319))
    shape.addCurve(to: CGPoint(x: 192, y: 365), control1: CGPoint(x: 262, y: 365), control2: CGPoint(x: 225, y: 365))
    shape.addCurve(to: CGPoint(x: 95, y: 343), control1: CGPoint(x: 155, y: 365), control2: CGPoint(x: 122, y: 365))
    shape.addCurve(to: CGPoint(x: 63, y: 220), control1: CGPoint(x: 64, y: 319), control2: CGPoint(x: 50, y: 281))
    shape.addCurve(to: CGPoint(x: 192, y: 117), control1: CGPoint(x: 76, y: 154), control2: CGPoint(x: 118, y: 117))
    shape.closeSubpath()
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: rgb, colors: [color(0xfff8ee), color(0xe7dcf5), color(0xad9fcf)] as CFArray,
                              locations: [0, 0.57, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 104, y: 108), end: CGPoint(x: 287, y: 376), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    fill(ctx, CGRect(x: 96, y: 145, width: 120, height: 70), color(0xffffff, 0.20))
    ctx.restoreGState()
    ctx.addPath(shape)
    ctx.setStrokeColor(color(0x51445f))
    ctx.setLineWidth(5)
    ctx.strokePath()

    let gaze = moving ? lean * 1.55 : 0
    let blink = icon ? 0 : pow(max(0, cos((time - 0.54) * 2 * .pi)), 80)
    let eyes: CGFloat = 26 - 20 * blink - (work ? 6 : 0)
    let eyeY: CGFloat = work ? 239 : 233
    for x: CGFloat in [151 + gaze, 233 + gaze] {
        fill(ctx, CGRect(x: x - 10, y: eyeY + (26 - eyes) * 0.5, width: 20, height: eyes), color(0x362943))
        if eyes > 15 { fill(ctx, CGRect(x: x - 4, y: eyeY + 4, width: 6, height: 7), color(0xfffaf8, 0.84)) }
    }
    fill(ctx, CGRect(x: 108 + gaze, y: 266, width: 26, height: 12), color(0xcf8bb0, 0.36))
    fill(ctx, CGRect(x: 250 + gaze, y: 266, width: 26, height: 12), color(0xcf8bb0, 0.36))
    if singing || blocked {
        fill(ctx, CGRect(x: 185, y: 271, width: 14, height: 10 + 11 * abs(sin(3 * sweep))), color(0x574661))
    } else {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 182, y: 273))
        ctx.addQuadCurve(to: CGPoint(x: 202, y: 273), control: CGPoint(x: 192, y: 284))
        ctx.setStrokeColor(color(0x59476b))
        ctx.setLineCap(.round)
        ctx.setLineWidth(4.5)
        ctx.strokePath()
    }

    if work {
        let laptop = CGPath(roundedRect: CGRect(x: 134, y: 299, width: 116, height: 51), cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(laptop)
        ctx.setFillColor(color(0x675678))
        ctx.fillPath()
        stroke(ctx, [CGPoint(x: 123, y: 350), CGPoint(x: 261, y: 350)], color(0x443653), 6)
        spark(ctx, 192, 323, 5 + 3 * abs(sin(2 * sweep)), color(0xe9dcf4))
    }
    if !icon {
        if waving {
            spark(ctx, 315 + 12 * sin(2 * sweep), 160 - 9 * pulse, 14 * pulse, color(0xf3ca82, pulse))
        } else if complete {
            spark(ctx, 128, 107, 17 * pulse, color(0xf5d08c, pulse))
            spark(ctx, 257, 91, 22 * pulse, color(0xd1b7eb, pulse))
        } else if singing {
            for i in 0...1 {
                let t = (time + CGFloat(i) * 0.5).truncatingRemainder(dividingBy: 1)
                let x = 301 + CGFloat(i) * 22, y = 181 - 36 * t
                let tint = color(0x7a5da4, sin(.pi * t) * 0.90)
                fill(ctx, CGRect(x: x - 9, y: y + 8, width: 11, height: 8), tint)
                stroke(ctx, [CGPoint(x: x, y: y + 10), CGPoint(x: x, y: y - 10), CGPoint(x: x + 8, y: y - 7)], tint, 3)
            }
        }
    }
    return ctx.makeImage()!
}

func save(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

func icon(_ source: CGImage, at url: URL) throws {
    func length(_ value: Int) -> Data {
        var number = UInt32(value).bigEndian
        return withUnsafeBytes(of: &number) { Data($0) }
    }

    var records = Data()
    for (kind, size) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128),
                         ("ic08", 256), ("ic09", 512), ("ic10", 1024)] {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        records.append(Data(kind.utf8))
        records.append(length(png.length + 8))
        records.append(png as Data)
    }
    var container = Data("icns".utf8)
    container.append(length(records.count + 8))
    container.append(records)
    try container.write(to: url)
}

let clips: [(String, Int, Int)] = [
    ("idle", 36, 12), ("work", 24, 12), ("blocked", 18, 12), ("wait", 36, 12),
    ("complete", 24, 12), ("greet", 24, 12), ("lift", 24, 12), ("sing", 32, 12),
    ("left", 24, 12), ("right", 24, 12)
]
try fileManager.createDirectory(at: pack, withIntermediateDirectories: true)
var actions: [String: [String: Int]] = [:]
for (name, frames, fps) in clips {
    let directory = pack.appendingPathComponent(name, isDirectory: true)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    for frame in 0..<frames {
        try save(draw(name, frame: frame, count: frames), to: directory.appendingPathComponent(String(format: "%03d.png", frame)))
    }
    actions[name] = ["frames": frames, "fps": fps]
}
let manifest: [String: Any] = ["version": 1, "id": "perch-glow", "name": "小光团", "author": "Perch",
                               "license": "MIT", "actions": actions]
try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    .write(to: pack.appendingPathComponent("manifest.json"))
try save(draw("idle", frame: 0, count: 36), to: pack.appendingPathComponent("preview.png"))
try icon(draw("idle", frame: 0, count: 36, icon: true), at: output.appendingPathComponent("AppIcon.icns"))
