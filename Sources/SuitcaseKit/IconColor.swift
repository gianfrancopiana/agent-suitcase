import AppKit

/// A color for an icon: a name from the palette, or any color as a hex value.
public struct IconColor: Hashable, Sendable {
  /// Red, green, and blue in sRGB, from 0 to 1.
  let parts: SIMD3<Float>

  init(_ parts: SIMD3<Float>) {
    self.parts = parts.clamped(lowerBound: .zero, upperBound: .one)
  }

  public init(hex: Int) {
    self.init(SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) / 255)
  }

  public static let palette: [(name: String, color: IconColor)] = [
    ("blue", IconColor(hex: 0x007AFF)), ("green", IconColor(hex: 0x1FA34A)),
    ("orange", IconColor(hex: 0xFF9500)), ("pink", IconColor(hex: 0xFF2D78)),
    ("purple", IconColor(hex: 0xAF52DE)), ("red", IconColor(hex: 0xFF3B30)),
    ("teal", IconColor(hex: 0x30B0C7)), ("graphite", IconColor(hex: 0x555555)),
    ("yellow", IconColor(hex: 0xFFCC00)), ("indigo", IconColor(hex: 0x5856D6)),
  ]

  static let white = IconColor(hex: 0xFFFFFF)
  static let black = IconColor(hex: 0x1C1C1C)

  /// Reads a name from the palette, or a hex value such as `#7C3AED`, `7c3aed`, or `#73e`.
  public init?(_ text: String) {
    if let named = Self.palette.first(where: { $0.name == text.lowercased() }) {
      self = named.color
      return
    }
    var digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
    if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
    // `Int` also accepts a sign.
    guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let hex = Int(digits, radix: 16)
    else { return nil }
    self.init(hex: hex)
  }

  public var nsColor: NSColor {
    NSColor(
      srgbRed: CGFloat(parts.x), green: CGFloat(parts.y), blue: CGFloat(parts.z), alpha: 1)
  }

  var luminance: Float {
    let linear = (0..<3).map { powf(parts[$0], 2.2) }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }

  func contrast(with other: IconColor) -> Float {
    let (one, two) = (luminance + 0.05, other.luminance + 0.05)
    return max(one, two) / min(one, two)
  }

  /// A large light shape on a strong color needs only a little contrast.
  func isVisible(on background: IconColor) -> Bool { contrast(with: background) >= 1.7 }

  /// A small logo on black needs a stronger color than a full tile. Gray and white stay as they are.
  var stronger: IconColor { IconColor(parts + (parts - parts.sum() / 3) * 0.2) }

  /// Makes the color lighter until you can see it on a dark color.
  func readable(on background: IconColor) -> IconColor {
    var color = self
    while color.contrast(with: background) < 3, color.parts.min() < 0.95 {
      color = IconColor(color.parts + (1 - color.parts) * 0.1)
    }
    return color
  }
}
