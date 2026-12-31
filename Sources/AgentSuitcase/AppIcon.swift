import AppKit
import SuitcaseKit
import SwiftUI

extension NSImage {
  /// Removes the transparent edge that a macOS icon has around its shape, so that the icon fills
  /// its key. A picture without that edge stays complete.
  nonisolated func filled() -> NSImage {
    let side = 64
    guard let small = drawn(side: side, in: CGRect(x: 0, y: 0, width: side, height: side)) else {
      return self
    }
    // The part that goes away is 6 of 64 pixels wide. A shadow in it counts as transparent.
    let isClear = (0..<side).allSatisfy { a in
      (Array(0..<6) + Array(side - 6..<side)).allSatisfy { b in
        [small.colorAt(x: a, y: b), small.colorAt(x: b, y: a)].allSatisfy {
          ($0?.alphaComponent ?? 0) < 0.3
        }
      }
    }
    guard isClear else { return self }
    let (full, edge) = (400.0, 400.0 * 104 / 816)
    let frame = CGRect(x: 0, y: 0, width: full, height: full).insetBy(dx: -edge, dy: -edge)
    guard let large = drawn(side: Int(full), in: frame) else { return self }
    let image = NSImage(size: large.size)
    image.addRepresentation(large)
    return image
  }

  /// The red, green, and blue parts of 12 × 12 points of the icon, from 0 to 1. Two icons look equal
  /// if the average difference is small.
  nonisolated func colors() -> [CGFloat] {
    let side = 12
    let area = CGRect(x: 0, y: 0, width: side, height: side)
    guard let small = drawn(side: side, in: area) else { return [] }
    return (0..<side).flatMap { x in
      (0..<side).flatMap { y -> [CGFloat] in
        guard let color = small.colorAt(x: x, y: y) else { return [0, 0, 0] }
        return [color.redComponent, color.greenComponent, color.blueComponent]
      }
    }
  }

  nonisolated private func drawn(side: Int, in frame: CGRect) -> NSBitmapImageRep? {
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    draw(in: frame)
    context.flushGraphics()
    return bitmap
  }
}

/// The picture of an app icon. A thin edge shows the end of an icon that has the color of the window.
struct AppIcon: View {
  let icon: NSImage?
  let side: CGFloat
  /// How far a new app is. The icon is bright without it.
  var fill: IconFill?
  @Environment(\.accessibilityReduceMotion) private var isCalm

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: side * 0.23, style: .continuous)
    Group {
      if let icon { Image(nsImage: icon).resizable().interpolation(.high) } else { Theme.line }
    }
    .overlay {
      if let fill {
        TimelineView(.animation) { time in
          let opening = fill.opening(at: time.date)
          IconShade(part: fill.part(at: time.date), opening: isCalm ? 0 : opening)
            .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
            .opacity(fill.start(at: time.date) * (isCalm ? 1 - opening : 1))
        }
      }
    }
    .frame(width: side, height: side).clipShape(shape)
    .overlay { shape.strokeBorder(Theme.ink.opacity(0.1)) }
    .animation(.settle, value: icon == nil)
  }
}

/// How far a new app is, as iOS shows it on an icon. The tool does not know the remaining time.
/// Thus, the circle becomes slower, and it closes only when the app is ready.
struct IconFill: Equatable {
  /// The time from the full circle to the bright icon.
  static let ending = closing + 0.35
  private static let closing = 0.15

  let start: Date
  var end: Date?

  /// The clear part of the circle, from 0 to 1.
  func part(at time: Date) -> Double {
    let work = min(time, end ?? time).timeIntervalSince(start)
    let part = 0.9 * (1 - exp(-max(0, work) / 1.6))
    guard let end else { return part }
    return part + (1 - part) * Self.ramp(time.timeIntervalSince(end), Self.closing)
  }

  /// How far the full circle opened, from 0 to 1.
  func opening(at time: Date) -> Double {
    guard let end else { return 0 }
    let part = Self.ramp(
      time.timeIntervalSince(end) - Self.closing, Self.ending - Self.closing)
    return part * part * (3 - 2 * part)
  }

  /// The icon becomes dark at the start.
  func start(at time: Date) -> Double { Self.ramp(time.timeIntervalSince(start), 0.2) }

  private static func ramp(_ time: Double, _ length: Double) -> Double {
    min(1, max(0, time / length))
  }
}

/// The dark part of an icon: everything outside a circle, and the rest of the circle. It goes away
/// clockwise.
private struct IconShade: Shape {
  let part: Double
  let opening: Double

  func path(in rect: CGRect) -> Path {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    // The open circle is larger than the icon.
    let radius = rect.width * (0.32 + 0.4 * opening)
    var path = Path(rect)
    path.addEllipse(
      in: CGRect(x: center.x, y: center.y, width: 0, height: 0).insetBy(dx: -radius, dy: -radius))
    if part < 1 {
      path.move(to: center)
      path.addArc(
        center: center, radius: radius - max(1.5, rect.width * 0.05),
        startAngle: .degrees(360 * part - 90), endAngle: .degrees(270), clockwise: false)
      path.closeSubpath()
    }
    return path
  }
}

extension AppIcon {
  /// A dot means that the app is open, as in the Dock.
  func openDot(_ isOpen: Bool) -> some View {
    overlay(alignment: .bottom) {
      if isOpen { Circle().fill(Theme.ink).frame(width: 4, height: 4).offset(y: 7) }
    }
  }
}
