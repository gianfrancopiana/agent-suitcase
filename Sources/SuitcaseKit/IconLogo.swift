import AppKit

extension IconImage {
  enum LogoStyle {
    /// Colors the tile. The logo stays as it is, if you can see it on that color.
    case color(IconColor)
    /// Makes the tile black and colors the logo. Nil is the original color of the tile.
    case dark(IconColor?)
  }

  /// The icon of an installed app. Returns nil if the app has no icon file.
  init?(of app: URL) {
    guard let name = LaunchPlan.iconFile(LaunchPlan.info(of: app)) else { return nil }
    // macOS can change the icon on the screen, for example in the dark mode. The file stays equal.
    try? self.init(contentsOf: app.appending(path: "Contents/Resources/\(name)"))
  }

  /// Draws the logo of an installed app on a new tile. The logo keeps its shape.
  /// Returns nil if the app has no icon file, or if the icon has no plain background.
  init?(logoOf app: URL, _ style: LogoStyle) {
    guard let picture = IconImage(of: app),
      let image = try? Self.restyle(picture.image, style)
    else { return nil }
    self.init(image: image)
  }

  private typealias Pixel = SIMD3<Float>

  private static func restyle(_ source: CGImage, _ style: LogoStyle) throws -> CGImage? {
    let size = 1024
    var isPlain = false
    let image = try bitmap(size) { context in
      context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
      guard let data = context.data else { return }
      let bytes = data.assumingMemoryBound(to: UInt8.self)
      let rowSize = context.bytesPerRow
      let offsets = (0..<size).flatMap { row in (0..<size).map { row * rowSize + $0 * 4 } }
      func pixel(_ offset: Int) -> Pixel {
        let color = Pixel(
          Float(bytes[offset]), Float(bytes[offset + 1]), Float(bytes[offset + 2]))
        return color / max(Float(bytes[offset + 3]), 1)
      }
      func average(_ offsets: [Int]) -> Pixel {
        offsets.reduce(Pixel()) { $0 + pixel($1) } / Float(offsets.count)
      }
      let solid = offsets.filter { bytes[$0 + 3] > 250 }

      // The most frequent color is the background.
      var counts = [Int](repeating: 0, count: 4096)
      func group(_ pixel: Pixel) -> Int {
        let step = (pixel * 15).rounded(.down)
        return Int(step.x) * 256 + Int(step.y) * 16 + Int(step.z)
      }
      for offset in solid { counts[group(pixel(offset))] += 1 }
      guard let count = counts.max(), count * 5 > solid.count,
        let most = counts.firstIndex(of: count)
      else { return }
      let background = average(solid.filter { group(pixel($0)) == most })
      func distance(_ pixel: Pixel) -> Float {
        let difference = pixel - background
        return (difference * difference).sum().squareRoot()
      }

      // The most different colors are the logo.
      let distances = solid.map { distance(pixel($0)) }.sorted()
      let limit = distances[distances.count * 97 / 100]
      let logoPixels = solid.filter { distance(pixel($0)) >= limit * 0.9 }
      guard limit > 0.2, !logoPixels.isEmpty else { return }
      let logo = IconColor(average(logoPixels))
      // The tile can have a gradient, so use the average of all its colors.
      let tile = IconColor(average(solid.filter { distance(pixel($0)) < limit * 0.18 }))
      isPlain = true

      let paint = Paint(style, tile: tile, logo: logo)
      for offset in offsets where bytes[offset + 3] > 0 {
        let old = pixel(offset)
        let alpha = Float(bytes[offset + 3])
        let share = distance(old) / limit
        let tile = paint.tile(at: Float(offset / rowSize) / Float(size), shade: old - background)
        // Between the background and the logo, mix the colors to keep a soft edge.
        // Only the shadow and the edge of the tile are not solid. They are not the logo.
        let new: Pixel
        if let logo = paint.logo, alpha > 250 {
          let part = min(1, max(0, (share - 0.18) / 0.42))
          new = tile * (1 - part) + logo * part
        } else {
          let part = min(1, max(0, (share - 0.18) / 0.72))
          new = tile * (1 - part) + old * part
        }
        let color = new.clamped(lowerBound: .zero, upperBound: .one)
        for index in 0..<3 { bytes[offset + index] = UInt8(color[index] * alpha) }
      }
    }
    return isPlain ? image : nil
  }

  private struct Paint {
    let style: LogoStyle
    /// The new color of the logo. Nil keeps the original logo.
    let logo: Pixel?

    init(_ style: LogoStyle, tile: IconColor, logo: IconColor) {
      self.style = style
      switch style {
      case .color(let color):
        // A light logo is easy to see on a strong color. A dark logo needs more contrast.
        let isLight = logo.luminance > 0.5
        let isVisible = isLight ? logo.isVisible(on: color) : logo.contrast(with: color) >= 7
        self.logo = isVisible ? nil : (isLight ? IconColor.black : .white).parts
      case .dark(let color):
        // On purpose not the exact color: the same color looks weaker in a thin logo on black.
        self.logo = (color ?? tile.stronger).readable(on: .black).parts
      }
    }

    /// `height` is 0 at the top of the icon and 1 at the bottom.
    func tile(at height: Float, shade: Pixel) -> Pixel {
      switch style {
      case .color(let color): color.parts + shade * 0.5
      case .dark: Pixel(repeating: 0.16 - 0.12 * height)
      }
    }
  }
}
