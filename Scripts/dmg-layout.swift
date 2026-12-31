// Sets how Finder shows the disk image: the picture, the size of the window, and the place of each
// icon. Finder keeps this in `.DS_Store`. This script writes that file itself, because a release
// machine cannot reliably control Finder.
//
// Usage: swift Scripts/dmg-layout.swift "/Volumes/Agent Suitcase"

import AppKit

let volume = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
let size = NSSize(width: 600, height: 380)
// The app has the name of the volume.
let icons = [
  volume.lastPathComponent + ".app": (x: 160, y: 180), "Applications": (x: 440, y: 180),
]

// MARK: The picture, with an arrow between the two icons

let picture = volume.appending(path: ".background/picture.tiff")
let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
// The colors of the site.
NSColor(srgbRed: 0.957, green: 0.965, blue: 0.953, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()
let arrow = NSBezierPath()
let middle = NSPoint(x: size.width / 2, y: size.height - 180)
arrow.move(to: NSPoint(x: middle.x - 22, y: middle.y))
arrow.line(to: NSPoint(x: middle.x + 22, y: middle.y))
arrow.move(to: NSPoint(x: middle.x + 8, y: middle.y + 14))
arrow.line(to: NSPoint(x: middle.x + 22, y: middle.y))
arrow.line(to: NSPoint(x: middle.x + 8, y: middle.y - 14))
arrow.lineWidth = 5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
NSColor(srgbRed: 0.6, green: 0.65, blue: 0.62, alpha: 1).setStroke()
arrow.stroke()
try FileManager.default.createDirectory(
  at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
try bitmap.tiffRepresentation(using: .lzw, factor: 0)!.write(to: picture)

// MARK: The records

extension Data {
  /// All numbers in the file have the big-endian order.
  mutating func add(_ numbers: Int...) {
    for number in numbers {
      Swift.withUnsafeBytes(of: UInt32(number).bigEndian) { append(contentsOf: $0) }
    }
  }
  mutating func add(_ text: String, as encoding: String.Encoding = .ascii) {
    append(text.data(using: encoding)!)
  }
  /// Adds zeros up to this length.
  mutating func fill(to length: Int) {
    precondition(count <= length, "The layout is too large for its block.")
    append(Data(count: length - count))
  }
}

func record(_ name: String, _ code: String, _ value: Data) -> Data {
  var data = Data()
  data.add(name.utf16.count)
  data.add(name, as: .utf16BigEndian)
  data.add(code + "blob")
  data.add(value.count)
  return data + value
}

func list(_ values: [String: Any]) throws -> Data {
  try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
}

let window = try list([
  "WindowBounds": "{{240, 200}, {\(Int(size.width)), \(Int(size.height) + 28)}}",
  "ShowSidebar": false, "ContainerShowSidebar": false, "ShowToolbar": false,
  "ShowStatusBar": false, "ShowPathbar": false, "ShowTabView": false,
])
let view = try list([
  "viewOptionsVersion": 1, "backgroundType": 2, "backgroundColorRed": 1.0,
  "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0, "iconSize": 128.0, "textSize": 13.0,
  "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0,
  "scrollPositionY": 0.0, "arrangeBy": "none", "labelOnBottom": true, "showIconPreview": true,
  "showItemInfo": false,
])
// Finder needs the records in this order: by name, then by code.
var records = [
  record(".", "bwsp", window), record(".", "icvp", view),
  record(".", "pBBk", try picture.bookmarkData()),
]
for (name, place) in icons.sorted(by: { $0.key < $1.key }) {
  var data = Data()
  data.add(place.x, place.y, 0xFFFF_FFFF, 0xFFFF_0000)
  records.append(record(name, "Iloc", data))
}

// MARK: The file: a small allocator with three blocks

let headOffset = 0x20
let rootOffset = 0x800
let rootSize = 0x800
let leafOffset = 0x1000
let leafSize = 0x1000

/// The low five bits of an address are the size of the block, as a power of two.
func address(_ offset: Int, _ size: Int) -> Int { offset | size.trailingZeroBitCount }

var root = Data()
root.add(3, 0)
root.add(address(rootOffset, rootSize), address(headOffset, 0x20), address(leafOffset, leafSize))
root.fill(to: 8 + 256 * 4)
root.add(1)
root.append(4)
root.add("DSDB")
root.add(1)
// The free blocks of each size.
for power in 0..<32 {
  if (6...10).contains(power) || (13...30).contains(power) {
    root.add(1, 1 << power)
  } else {
    root.add(0)
  }
}
root.fill(to: rootSize)

var leaf = Data()
leaf.add(0, records.count)
for item in records { leaf.append(item) }
leaf.fill(to: leafSize)

var file = Data()
file.add(1)
file.add("Bud1")
file.add(rootOffset, rootSize, rootOffset)
file.fill(to: 4 + headOffset)
file.add(2, 0, records.count, 1, leafSize)
file.fill(to: 4 + rootOffset)
file += root + leaf
try file.write(to: volume.appending(path: ".DS_Store"))
