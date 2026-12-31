import AppKit
import UniformTypeIdentifiers

/// The icon that the user chooses for a suitcase.
public enum IconDesign: Equatable, Sendable {
  /// The icon that the app has without this tool.
  case original
  case picture(IconImage)
  /// The logo of the app on this color. Without a usable logo, the first letter of the label.
  case color(IconColor)
  /// The logo in this color on a black tile. Nil gives the logo the original color of the tile.
  case dark(IconColor?)

  /// The icon if the user chooses none. Each number gives a different color.
  static func standard(_ number: Int) -> IconDesign {
    // Orange looks like the original Claude app.
    let colors = IconColor.palette.filter { $0.name != "orange" }
    return .color(colors[number % colors.count].color)
  }

  /// `original` is the app that has the logo. The tool never changes it.
  func image(label: String, app: AgentApp, original: URL) throws -> IconImage {
    switch self {
    case .original:
      try IconImage(of: original) ?? IconImage(letterOf: label, on: .white, .black)
    case .picture(let image): image
    case .color(let color):
      try IconImage(logoOf: original, .color(color))
        ?? (app == .chatgpt && color.isVisible(on: .white)
          ? IconImage(letterOf: label, on: .white, color)
          : IconImage(letterOf: label, on: color, .white))
    case .dark(let color):
      try IconImage(logoOf: original, .dark(color))
        ?? IconImage(letterOf: label, on: .black, (color ?? .white).readable(on: .black))
    }
  }

  /// The icon that an app in a suitcase gets.
  public func preview(label: String, app: AgentApp, locations: Locations) -> NSImage? {
    try? image(label: label, app: app, original: locations.original(app)).nsImage
  }
}

/// Makes an app icon from a picture, from the logo of an app, or from a letter.
public struct IconImage: Equatable, @unchecked Sendable {
  let image: CGImage

  init(image: CGImage) { self.image = image }

  /// Keeps an icon as it is.
  init(_ icon: NSImage) throws { image = try Self.draw { icon.draw(in: $0) } }

  /// A picture without transparent parts, for example a photo, gets the shape of a macOS icon.
  public init(contentsOf file: URL) throws {
    guard let picture = NSImage(contentsOf: file), picture.isValid, picture.size.width > 0 else {
      throw EditError.notAnImage(file.path)
    }
    func fill(_ area: CGRect, _ choose: (CGFloat, CGFloat) -> CGFloat) {
      // Keep the proportions of the picture.
      let scale = choose(area.width / picture.size.width, area.height / picture.size.height)
      let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
      picture.draw(
        in: CGRect(
          x: area.midX - size.width / 2, y: area.midY - size.height / 2,
          width: size.width, height: size.height))
    }
    // This changes the proportions, so that all edges of the picture are in the check.
    let whole = try Self.draw { picture.draw(in: $0) }
    image =
      try Self.isOpaque(whole)
      ? Self.draw { canvas in
        Self.tile(in: canvas).addClip()
        fill(Self.tileArea(in: canvas), max)
      }
      : Self.draw { fill($0, min) }
  }

  init(letterOf label: String, on background: IconColor, _ color: IconColor) throws {
    let foreground =
      color.isVisible(on: background) ? color : background.luminance > 0.5 ? .black : .white
    image = try Self.draw { canvas in
      let light = background.nsColor.blended(withFraction: 0.25, of: .white)
      NSGradient(starting: background.nsColor, ending: light ?? background.nsColor)?
        .draw(in: Self.tile(in: canvas), angle: 90)
      let letter = NSAttributedString(
        string: label.prefix(1).uppercased(),
        attributes: [
          .font: NSFont.systemFont(ofSize: 520, weight: .semibold),
          .foregroundColor: foreground.nsColor,
        ])
      let size = letter.size()
      letter.draw(at: CGPoint(x: canvas.midX - size.width / 2, y: canvas.midY - size.height / 2))
    }
  }

  /// macOS icons leave an empty margin of about 10 percent.
  private static func tileArea(in canvas: CGRect) -> CGRect { canvas.insetBy(dx: 100, dy: 100) }

  private static func tile(in canvas: CGRect) -> NSBezierPath {
    NSBezierPath(roundedRect: tileArea(in: canvas), xRadius: 185, yRadius: 185)
  }

  private static func isOpaque(_ image: CGImage) throws -> Bool {
    var isOpaque = false
    _ = try bitmap(image.width) { context in
      let size = context.width
      context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
      guard let data = context.data else { return }
      let bytes = data.assumingMemoryBound(to: UInt8.self)
      isOpaque = (0..<size).allSatisfy { row in
        (0..<size).allSatisfy { bytes[row * context.bytesPerRow + $0 * 4 + 3] == 255 }
      }
    }
    return isOpaque
  }

  /// The icon for a Finder item or a window.
  var nsImage: NSImage { NSImage(cgImage: image, size: CGSize(width: 512, height: 512)) }

  /// The icon with one picture for each size of an icon file. With one large picture only, macOS
  /// writes a fault report each time that it makes the file.
  func finderImage() throws -> NSImage {
    let icon = NSImage(size: CGSize(width: 512, height: 512))
    for points in [16, 32, 128, 256, 512] {
      for scale in [1, 2] {
        let picture = NSBitmapImageRep(cgImage: try Self.resize(image, to: points * scale))
        picture.size = CGSize(width: points, height: points)
        icon.addRepresentation(picture)
      }
    }
    return icon
  }

  func icns() throws -> Data {
    let sizes = [16, 32, 128, 256, 512, 1024]
    let data = NSMutableData()
    guard
      let file = CGImageDestinationCreateWithData(
        data, UTType.icns.identifier as CFString, sizes.count, nil)
    else { throw EditError.cannotMakeIcon }
    for size in sizes {
      CGImageDestinationAddImage(file, try Self.resize(image, to: size), nil)
    }
    guard CGImageDestinationFinalize(file) else { throw EditError.cannotMakeIcon }
    return data as Data
  }

  private static func resize(_ image: CGImage, to size: Int) throws -> CGImage {
    try bitmap(size) { $0.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size)) }
  }

  private static func draw(_ body: (CGRect) -> Void) throws -> CGImage {
    try bitmap(1024) { context in
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
      body(CGRect(x: 0, y: 0, width: 1024, height: 1024))
      NSGraphicsContext.restoreGraphicsState()
    }
  }

  static func bitmap(_ size: Int, _ body: (CGContext) -> Void) throws -> CGImage {
    guard
      let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw EditError.cannotMakeIcon }
    context.interpolationQuality = .high
    body(context)
    guard let image = context.makeImage() else { throw EditError.cannotMakeIcon }
    return image
  }
}
