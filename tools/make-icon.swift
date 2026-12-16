// make-icon: draws the app icon and writes it as an .icns file.
//
//   swift tools/make-icon.swift <output.icns>
//
// The icon is drawn rather than kept as a picture: the first letter of the logotype, a "w" of
// dots five across and five down, with the amber cursor block after it, on a dark rounded
// square. Every size is drawn from scratch rather than scaled down from the largest, which
// keeps the small ones crisp.
// tools/make-app.sh runs this for each build; the pictures are packed by /usr/bin/iconutil.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

func colour(_ hex: UInt32) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1)
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// The mark, in units of one dot's pitch, with y growing downward. Each row of the letter says
// which of its five columns has a dot; a dot fills nine tenths of its pitch.
let letter: [[Int]] = [[0, 4], [0, 4], [0, 2, 4], [0, 2, 4], [1, 3]]
let dotSide: CGFloat = 0.9
// The cursor block stands a little way after the letter and is as tall as it.
let blockFrame = CGRect(x: 6.73, y: 0, width: 2.11, height: 4.96)
let markSize = CGSize(width: blockFrame.maxX, height: blockFrame.maxY)

// Proportions of the whole picture.
let margin: CGFloat = 0.1  // clear space on each side, as on other macOS icons
let cornerRadius: CGFloat = 0.225  // of the rounded square's side
let markWidth: CGFloat = 0.58  // of the picture's width

func draw(pixels: Int) -> CGImage {
    guard
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { fail("could not make a \(pixels) px drawing surface") }

    let size = CGFloat(pixels)
    // Flip so that y grows downward, as it does in the mark's own coordinates.
    context.translateBy(x: 0, y: size)
    context.scaleBy(x: 1, y: -1)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // The rounded square, near-black with a slight lift towards the bottom.
    let inset = size * margin
    let square = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = square.width * cornerRadius
    context.saveGState()
    context.addPath(
        CGPath(roundedRect: square, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    let gradient = CGGradient(
        colorsSpace: sRGB, colors: [colour(0x08090A), colour(0x15171B)] as CFArray,
        locations: [0, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: square.minY), end: CGPoint(x: 0, y: square.maxY),
        options: [])
    context.restoreGState()

    // The mark, centred.
    let scale = size * markWidth / markSize.width
    context.translateBy(x: (size - markSize.width * scale) / 2, y: (size - markSize.height * scale) / 2)
    context.scaleBy(x: scale, y: scale)
    context.setFillColor(colour(0xEDEFF2))
    for (row, columns) in letter.enumerated() {
        for column in columns {
            context.fill(CGRect(x: CGFloat(column), y: CGFloat(row), width: dotSide, height: dotSide))
        }
    }
    context.setFillColor(colour(0xFFB020))
    context.fill(blockFrame)

    guard let image = context.makeImage() else { fail("could not read back the \(pixels) px picture") }
    return image
}

func writePNG(_ image: CGImage, to url: URL) {
    guard
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("could not create \(url.path)") }
    CGImageDestinationAddImage(destination, image, nil)
    if !CGImageDestinationFinalize(destination) { fail("could not write \(url.path)") }
}

let arguments = CommandLine.arguments
guard arguments.count == 2, arguments[1].hasSuffix(".icns") else {
    fail("usage: swift tools/make-icon.swift <output.icns>")
}
let output = URL(fileURLWithPath: arguments[1])

// iconutil wants a folder named *.iconset holding each size at 1x and 2x.
let files = FileManager.default
let iconset = files.temporaryDirectory
    .appendingPathComponent("wingmirror-icon-\(ProcessInfo.processInfo.processIdentifier)")
    .appendingPathComponent("Wingmirror.iconset")
do {
    try files.createDirectory(at: iconset, withIntermediateDirectories: true)
} catch {
    fail("could not create \(iconset.path): \(error.localizedDescription)")
}
defer { try? files.removeItem(at: iconset.deletingLastPathComponent()) }

for points in [16, 32, 128, 256, 512] {
    writePNG(draw(pixels: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(
        draw(pixels: points * 2),
        to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["--convert", "icns", "--output", output.path, iconset.path]
do {
    try iconutil.run()
} catch {
    try? files.removeItem(at: iconset.deletingLastPathComponent())
    fail("could not run iconutil: \(error.localizedDescription)")
}
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 {
    try? files.removeItem(at: iconset.deletingLastPathComponent())
    fail("iconutil could not pack the icon")
}
