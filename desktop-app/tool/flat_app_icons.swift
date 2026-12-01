// Makes the flat app icons of Windows and Linux from the macOS icon's
// sources, the Q of macos/Runner/AppIcon.icon and its background fill:
// windows/runner/resources/app_icon.ico, and the PNGs of the hicolor icon
// theme in linux/packaging/icons/. Both draw app icons flat, so the Q sits on
// a plain rounded square, a sixteenth of the canvas in from each edge, without
// the glass and shadow macOS adds.
//
// From desktop-app/, after changing AppIcon.icon:
//
//   swift tool/flat_app_icons.swift
//
// test/windows_app_icon_test.dart and test/linux_app_icon_test.dart check the
// results.

import AppKit

let iconSource = "macos/Runner/AppIcon.icon"
let output = "windows/runner/resources/app_icon.ico"
// 16, 32 and 48 px at Windows' 100, 125, 150 and 200 % scaling, and 256 for
// Explorer's large views.
let sizes = [16, 20, 24, 32, 40, 48, 64, 96, 256]
// The hicolor theme's app icons, named after the GTK application ID: 48 and
// up for GNOME's launcher and dock, the small ones for menus, KDE and window
// switchers.
let linuxIcons = "linux/packaging/icons/hicolor"
let linuxIconName = "com.quantus.desktop-wallet.png"
let linuxSizes = [16, 24, 32, 48, 64, 128, 256, 512]
let marginShare = 1.0 / 16.0
let cornerShare = 0.16  // of the plate's width
let qShare = 0.6  // of the plate's width
// The Q's share of the SVG's canvas (it spans 215 to 809 of 1024).
let qShareOfSvg = 594.0 / 1024.0

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(1)
}

guard FileManager.default.fileExists(atPath: iconSource) else { fail("Run this from desktop-app/.") }

// The Icon Composer file's one layer and its background fill.
guard let json = FileManager.default.contents(atPath: "\(iconSource)/icon.json"),
  let icon = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
  let solid = (icon["fill"] as? [String: Any])?["solid"] as? String, solid.hasPrefix("srgb:"),
  let groups = icon["groups"] as? [[String: Any]], groups.count == 1,
  let layers = groups[0]["layers"] as? [[String: Any]], layers.count == 1,
  let imageName = layers[0]["image-name"] as? String
else { fail("\(iconSource)/icon.json is not one layer on an sRGB fill.") }
let channels = solid.dropFirst(5).split(separator: ",").compactMap { Double($0) }
guard channels.count == 4 else { fail("Cannot read the fill \(solid).") }
guard let q = NSImage(contentsOfFile: "\(iconSource)/Assets/\(imageName)") else {
  fail("Cannot load \(iconSource)/Assets/\(imageName).")
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let plate = CGColor(colorSpace: sRGB, components: channels.map { CGFloat($0) })!

func png(size: Int) -> Data {
  guard
    let context = CGContext(
      data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { fail("Could not make a \(size) px canvas.") }
  context.interpolationQuality = .high
  let canvas = CGRect(x: 0, y: 0, width: size, height: size)
  let plateRect = canvas.insetBy(dx: canvas.width * marginShare, dy: canvas.width * marginShare)
  let corner = plateRect.width * cornerShare
  context.setFillColor(plate)
  context.addPath(CGPath(roundedRect: plateRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
  context.fillPath()

  let svgSide = plateRect.width * qShare / qShareOfSvg
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
  q.draw(in: CGRect(x: canvas.midX - svgSide / 2, y: canvas.midY - svgSide / 2, width: svgSide, height: svgSide))
  NSGraphicsContext.restoreGraphicsState()

  guard let image = context.makeImage(),
    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  else { fail("Could not encode the \(size) px image.") }
  return data
}

// An .ico file: a header, one directory entry per image, then the images,
// each a PNG (read by Windows Vista and later at every size).
let images = sizes.map { png(size: $0) }
var ico = Data()
func append16(_ value: Int) { ico.append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)]) }
func append32(_ value: Int) { append16(value & 0xFFFF); append16(value >> 16 & 0xFFFF) }
append16(0)  // reserved
append16(1)  // an icon
append16(sizes.count)
var offset = 6 + 16 * sizes.count
for (size, image) in zip(sizes, images) {
  ico.append(UInt8(size == 256 ? 0 : size))  // width; 0 means 256
  ico.append(UInt8(size == 256 ? 0 : size))  // height
  ico.append(0)  // no palette
  ico.append(0)  // reserved
  append16(1)  // colour planes
  append16(32)  // bits per pixel
  append32(image.count)
  append32(offset)
  offset += image.count
}
images.forEach { ico.append($0) }

do {
  try ico.write(to: URL(fileURLWithPath: output))
} catch {
  fail("Could not write \(output): \(error.localizedDescription)")
}
print("Wrote \(output): \(sizes.map { "\($0)" }.joined(separator: ", ")) px.")

// The theme holds only these sizes: an old one would still be installed.
try? FileManager.default.removeItem(atPath: linuxIcons)
for size in linuxSizes {
  let directory = "\(linuxIcons)/\(size)x\(size)/apps"
  do {
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    try png(size: size).write(to: URL(fileURLWithPath: "\(directory)/\(linuxIconName)"))
  } catch {
    fail("Could not write \(directory)/\(linuxIconName): \(error.localizedDescription)")
  }
}
print("Wrote \(linuxIcons): \(linuxSizes.map { "\($0)" }.joined(separator: ", ")) px.")
