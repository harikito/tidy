#!/usr/bin/env swift
// Builds the menu bar icon (the hand-drawn word "tidy") from the app logo assets/tidy.png.
//
// 1. Mask: brightness becomes alpha (white letters opaque, dark background transparent), colour black,
//    cropped to the letters with a 2 px margin. Written to assets/menubar-word-mask.png (the source of the icon).
// 2. Vector: the mask's outlines are traced with Vision (`VNDetectContoursRequest`, no extra tools), scaled so
//    the letters are `wordHeight` pt tall and written as a one-page PDF into
//    App/Resources/Assets.xcassets/MenuBarWord.imageset (template, Preserve Vector Data).
// 3. Prints the size of the word and where its baseline is, for `NotchTheme.MenuBarIcon`.
//
// Usage: swift Scripts/make-menubar-word.swift [path/to/logo.png]
import AppKit
import Vision

let wordHeight: CGFloat = 14
let margin = 2
let threshold: UInt8 = 128

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let logoURL = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : repoRoot.appendingPathComponent("assets/tidy.png")
let maskURL = repoRoot.appendingPathComponent("assets/menubar-word-mask.png")
let imageSetURL = repoRoot.appendingPathComponent("App/Resources/Assets.xcassets/MenuBarWord.imageset", isDirectory: true)

guard let source = NSImage(contentsOf: logoURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("cannot read \(logoURL.path)")
}

// MARK: - Brightness

/// 8-bit grey copy of `image`, row 0 at the top.
func greyPixels(_ image: CGImage) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height)
    pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { fatalError("no grey context") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return pixels
}

let width = source.width
let height = source.height
let grey = greyPixels(source)

// Background and letter levels: the darkest and the brightest grey in the logo.
let background = Int(grey.min() ?? 0)
let ink = Int(grey.max() ?? 255)

// Letter bounds (rows from the top).
var minX = width, maxX = -1, minY = height, maxY = -1
for y in 0..<height {
    for x in 0..<width where grey[y * width + x] >= threshold {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    }
}
guard maxX >= 0 else { fatalError("no letters above the threshold") }
let crop = CGRect(
    x: max(0, minX - margin), y: max(0, minY - margin),
    width: min(width, maxX + margin + 1) - max(0, minX - margin),
    height: min(height, maxY + margin + 1) - max(0, minY - margin)
)
let cropWidth = Int(crop.width)
let cropHeight = Int(crop.height)

// Baseline: the lowest letter pixel of "t", "i", "d" (the left part of the word, before the "y" starts).
// The "y" is the only letter below it.
let yStart = Int(Double(minX) + Double(maxX - minX) * 0.66)
var baselineRow = -1
for y in minY...maxY {
    for x in minX..<yStart where grey[y * width + x] >= threshold {
        baselineRow = max(baselineRow, y)
        break
    }
}

// MARK: - Mask

/// Black pixels whose alpha is the logo's brightness, stretched so the background is 0 and the letters 255.
func alpha(_ value: UInt8) -> UInt8 {
    let level = (Int(value) - background) * 255 / max(1, ink - background)
    return UInt8(clamping: level)
}

guard let mask = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: cropWidth, pixelsHigh: cropHeight, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: cropWidth * 4,
    bitsPerPixel: 32
), let maskData = mask.bitmapData else { fatalError("no mask bitmap") }
// Light-on-dark grey of the crop, for tracing.
var tracing = [UInt8](repeating: 0, count: cropWidth * cropHeight)
for y in 0..<cropHeight {
    for x in 0..<cropWidth {
        let value = alpha(grey[(Int(crop.minY) + y) * width + Int(crop.minX) + x])
        let offset = (y * cropWidth + x) * 4
        // Premultiplied: black stays 0 in every colour channel.
        maskData[offset] = 0; maskData[offset + 1] = 0; maskData[offset + 2] = 0; maskData[offset + 3] = value
        tracing[y * cropWidth + x] = value
    }
}
guard let maskPNG = mask.representation(using: .png, properties: [:]) else { fatalError("no mask PNG") }
try maskPNG.write(to: maskURL)

// MARK: - Vector

guard let provider = CGDataProvider(data: Data(tracing) as CFData), let tracingImage = CGImage(
    width: cropWidth, height: cropHeight, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: cropWidth,
    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
) else { fatalError("no tracing image") }

let request = VNDetectContoursRequest()
request.detectsDarkOnLight = false
request.maximumImageDimension = max(cropWidth, cropHeight)
request.contrastAdjustment = 1
try VNImageRequestHandler(cgImage: tracingImage, options: [:]).perform([request])
guard let contours = request.results?.first else { fatalError("no contours") }

// Vision's path is normalised to 0...1 with the origin at the bottom left, the same as a PDF page.
let letterHeight = CGFloat(maxY - minY + 1)
let scale = wordHeight / letterHeight
let pageSize = CGSize(width: CGFloat(cropWidth) * scale, height: CGFloat(cropHeight) * scale)
var transform = CGAffineTransform(scaleX: pageSize.width, y: pageSize.height)
guard let outline = contours.normalizedPath.copy(using: &transform) else { fatalError("no outline") }

try FileManager.default.createDirectory(at: imageSetURL, withIntermediateDirectories: true)
let pdfURL = imageSetURL.appendingPathComponent("MenuBarWord.pdf")
var mediaBox = CGRect(origin: .zero, size: pageSize)
guard let pdf = CGContext(pdfURL as CFURL, mediaBox: &mediaBox, nil) else { fatalError("no PDF context") }
pdf.beginPDFPage(nil)
pdf.addPath(outline)
pdf.setFillColor(CGColor(gray: 0, alpha: 1))
// Even-odd: the counter of "d" is a hole inside its outline.
pdf.fillPath(using: .evenOdd)
pdf.endPDFPage()
pdf.closePDF()

let contents = """
{
  "images" : [
    {
      "filename" : "MenuBarWord.pdf",
      "idiom" : "universal"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  },
  "properties" : {
    "preserves-vector-representation" : true,
    "template-rendering-intent" : "template"
  }
}

"""
try contents.write(to: imageSetURL.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

let baselineFromBottom = CGFloat(Int(crop.maxY) - 1 - baselineRow) * scale
print(String(format: "letters %d×%d px, page %.2f×%.2f pt, baseline %.2f pt from the bottom, %d contours",
             maxX - minX + 1, maxY - minY + 1, pageSize.width, pageSize.height, baselineFromBottom,
             contours.contourCount))
print("mask: \(maskURL.path)")
print("pdf:  \(pdfURL.path)")
