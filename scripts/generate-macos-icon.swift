#!/usr/bin/env swift

import AppKit
import Foundation

let canvasSize: CGFloat = 1024

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("\(message)\n".utf8))
  exit(1)
}

func render(_ image: CGImage, size: Int) -> CGImage {
  guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  ) else {
    fail("Could not create an RGBA drawing context")
  }

  let scale = CGFloat(size) / canvasSize
  context.scaleBy(x: scale, y: scale)
  // Match the system icon footprint even where macOS displays the ICNS as-is.
  let bounds = CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize)
    .insetBy(dx: 100, dy: 100)
  context.addPath(CGPath(roundedRect: bounds, cornerWidth: 212, cornerHeight: 212, transform: nil))
  context.clip()
  context.interpolationQuality = .high
  context.draw(image, in: bounds)
  guard let rendered = context.makeImage() else {
    fail("Could not render icon image")
  }
  return rendered
}

func pngData(for image: CGImage) -> Data {
  let representation = NSBitmapImageRep(cgImage: image)
  guard let data = representation.representation(using: .png, properties: [:]) else {
    fail("Could not encode icon PNG")
  }
  return data
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let pngURL = root.appendingPathComponent("build/icon-1024.png")
let icnsURL = root.appendingPathComponent("build/icon.icns")

guard let sourceRepresentation = NSBitmapImageRep(data: try Data(contentsOf: pngURL)),
      let sourceImage = sourceRepresentation.cgImage else {
  fail("Could not load \(pngURL.path)")
}

guard sourceImage.width == sourceImage.height else {
  fail("Icon source must be square")
}

let temporaryRoot = FileManager.default.temporaryDirectory
  .appendingPathComponent("chronodesk-icon-\(UUID().uuidString)")
let iconsetURL = temporaryRoot.appendingPathComponent("ChronoDesk.iconset")
try FileManager.default.createDirectory(
  at: iconsetURL,
  withIntermediateDirectories: true
)
defer { try? FileManager.default.removeItem(at: temporaryRoot) }

let iconsetEntries = [
  ("icon_16x16.png", 16),
  ("icon_16x16@2x.png", 32),
  ("icon_32x32.png", 32),
  ("icon_32x32@2x.png", 64),
  ("icon_128x128.png", 128),
  ("icon_128x128@2x.png", 256),
  ("icon_256x256.png", 256),
  ("icon_256x256@2x.png", 512),
  ("icon_512x512.png", 512),
  ("icon_512x512@2x.png", 1024),
]

for (name, size) in iconsetEntries {
  let icon = render(sourceImage, size: size)
  try pngData(for: icon).write(
    to: iconsetURL.appendingPathComponent(name),
    options: .atomic
  )
}

let temporaryIcnsURL = temporaryRoot.appendingPathComponent("icon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", temporaryIcnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
  fail("iconutil failed with status \(iconutil.terminationStatus)")
}

try Data(contentsOf: temporaryIcnsURL).write(to: icnsURL, options: .atomic)
print("Generated \(icnsURL.path)")
