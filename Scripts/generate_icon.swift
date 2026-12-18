import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    fputs("usage: generate_icon.swift <output.png>\n", stderr)
    exit(2)
}

let side = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: side,
    height: side,
    bitsPerComponent: 8,
    bytesPerRow: side * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Could not create icon context")
}

func color(_ red: Int, _ green: Int, _ blue: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: colorSpace,
        components: [
            CGFloat(red) / 255,
            CGFloat(green) / 255,
            CGFloat(blue) / 255,
            alpha,
        ]
    )!
}

func capsule(_ rect: CGRect) -> CGPath {
    CGPath(
        roundedRect: rect,
        cornerWidth: rect.width / 2,
        cornerHeight: rect.width / 2,
        transform: nil
    )
}

context.clear(CGRect(x: 0, y: 0, width: side, height: side))

let backgroundRect = CGRect(x: 76, y: 76, width: 872, height: 872)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: color(0, 0, 0, 0.5))
context.addPath(
    CGPath(
        roundedRect: backgroundRect,
        cornerWidth: 205,
        cornerHeight: 205,
        transform: nil
    )
)
context.setFillColor(color(5, 6, 8))
context.fillPath()
context.restoreGState()

context.addPath(
    CGPath(
        roundedRect: backgroundRect.insetBy(dx: 4, dy: 4),
        cornerWidth: 201,
        cornerHeight: 201,
        transform: nil
    )
)
context.setStrokeColor(color(54, 57, 64))
context.setLineWidth(8)
context.strokePath()

let trackColor = color(39, 42, 49)
let codexColor = color(95, 116, 248)
let claudeColor = color(226, 127, 87)
let trackY: CGFloat = 230
let trackHeight: CGFloat = 564
let trackWidth: CGFloat = 158

let leftTrack = CGRect(x: 276, y: trackY, width: trackWidth, height: trackHeight)
let rightTrack = CGRect(x: 590, y: trackY, width: trackWidth, height: trackHeight)

for track in [leftTrack, rightTrack] {
    context.addPath(capsule(track))
    context.setFillColor(trackColor)
    context.fillPath()
}

func drawFill(track: CGRect, fraction: CGFloat, fillColor: CGColor) {
    let fillRect = CGRect(
        x: track.minX,
        y: track.minY,
        width: track.width,
        height: track.height * fraction
    )
    context.saveGState()
    context.setShadow(offset: .zero, blur: 28, color: fillColor.copy(alpha: 0.72))
    context.addPath(capsule(fillRect))
    context.setFillColor(fillColor)
    context.fillPath()
    context.restoreGState()

    let highlightRect = CGRect(
        x: fillRect.minX + 22,
        y: fillRect.maxY - 43,
        width: fillRect.width - 44,
        height: 15
    )
    context.addPath(capsule(highlightRect))
    context.setFillColor(color(255, 255, 255, 0.34))
    context.fillPath()
}

drawFill(track: leftTrack, fraction: 0.62, fillColor: codexColor)
drawFill(track: rightTrack, fraction: 0.78, fillColor: claudeColor)

guard
    let image = context.makeImage(),
    let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: arguments[1]) as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    )
else {
    fatalError("Could not create icon output")
}

CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    fatalError("Could not write icon")
}
