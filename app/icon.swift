// Draws the app icon from icon.svg: swift icon.swift icon.svg Assets.xcassets/AppIcon.appiconset/icon.png
// iOS rounds the corners itself, so the background fills the whole square.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let svg = try XMLDocument(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])).rootElement()!
let size = 1024.0
let ctx = CGContext(
    data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func number(_ element: XMLElement, _ name: String, or fallback: Double = 0) -> Double {
    element.attribute(forName: name)?.stringValue.flatMap(Double.init) ?? fallback
}
let side = number(svg, "width")
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: size / side, y: -size / side)
for rect in svg.elements(forName: "rect") {
    let hex = Int(rect.attribute(forName: "fill")!.stringValue!.dropFirst(), radix: 16)!
    ctx.setFillColor(
        CGColor(
            srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: number(rect, "opacity", or: 1)))
    let frame = CGRect(
        x: number(rect, "x"), y: number(rect, "y"),
        width: number(rect, "width"), height: number(rect, "height"))
    let radius = frame.width == side ? 0 : number(rect, "rx")
    ctx.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.fillPath()
}

let url = URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL
let out = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(out))
