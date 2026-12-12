import AppKit
import CoreGraphics

struct Ring {
    let inner: CGFloat
    let outer: CGFloat
    let spans: [CGFloat]
}

let rings = [
    Ring(inner: 0.20, outer: 0.44, spans: [0.38, 0.24, 0.18, 0.12, 0.08]),
    Ring(inner: 0.46, outer: 0.66, spans: [0.22, 0.12, 0.04, 0.14, 0.10, 0.10, 0.08, 0.06, 0.06, 0.08]),
    Ring(inner: 0.68, outer: 0.84, spans: [0.13, 0.06, 0.03, 0.08, 0.05, 0.06, 0.04, 0.03, 0.07, 0.05, 0.04, 0.06, 0.05, 0.03, 0.04, 0.05, 0.04, 0.04, 0.03, 0.02]),
]

func drawIcon(in context: CGContext, size: CGFloat) {
    let scale = size / 1024
    context.scaleBy(x: scale, y: scale)

    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.35))
    context.addPath(tilePath)
    context.setFillColor(CGColor(gray: 0.1, alpha: 1))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let background = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 0.16, green: 0.18, blue: 0.24, alpha: 1),
            CGColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1),
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    let center = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 340
    let gap: CGFloat = 0.012
    let startAngle = CGFloat.pi / 2

    for (depth, ring) in rings.enumerated() {
        var cursor: CGFloat = 0
        for span in ring.spans {
            let hue = cursor + span / 2
            let brightness = 0.98 - CGFloat(depth) * 0.08
            let saturation = 0.62 - CGFloat(depth) * 0.06
            let color = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).cgColor
            let a0 = startAngle - (cursor + gap / 2) * 2 * .pi
            let a1 = startAngle - (cursor + span - gap / 2) * 2 * .pi
            let path = CGMutablePath()
            path.addArc(center: center, radius: radius * ring.outer, startAngle: a0, endAngle: a1, clockwise: true)
            path.addArc(center: center, radius: radius * ring.inner, startAngle: a1, endAngle: a0, clockwise: false)
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(color)
            context.fillPath()
            cursor += span
        }
    }

    context.addEllipse(in: CGRect(x: center.x - radius * 0.17, y: center.y - radius * 0.17, width: radius * 0.34, height: radius * 0.34))
    context.setFillColor(CGColor(gray: 0.92, alpha: 1))
    context.fillPath()
    context.restoreGState()
}

func writePNG(size: Int, to url: URL) throws {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    drawIcon(in: context, size: CGFloat(size))
    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let iconset = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try writePNG(size: points, to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try writePNG(size: points * 2, to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
