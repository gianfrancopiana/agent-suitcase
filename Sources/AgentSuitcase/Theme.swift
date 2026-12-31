import AppKit
import SuitcaseKit
import SwiftUI

/// The colors of the window. Everything is gray, so that only an app icon or a problem has a color.
enum Theme {
  static let back = color(0xF5F5F5, 0x1A1A1A)
  static let ink = color(0x141414, 0xF2F2F2)
  static let inkSoft = color(0x636363, 0xA3A3A3)
  /// The color of a missing icon.
  static let line = color(0xDADADA, 0x353535)
  /// The card with the rows.
  static let card = color(0xFFFFFF, 0x232323)
  /// Between two rows of a card. It is only just visible.
  static let rule = color(0xEDEDED, 0x303030)
  /// The plate of the Dock.
  static let plate = color(0xE8E8E8, 0x2A2A2A)
  /// The suitcase in the Dock that the view shows.
  static let selection = color(0xFFFFFF, 0x434343)
  /// A button that is not the main one.
  static let surface = color(0xE4E4E4, 0x383838)
  static let attention = color(0xC62828, 0xFF6B6B)

  private static func color(_ light: Int, _ dark: Int) -> Color {
    let (light, dark) = (IconColor(hex: light).nsColor, IconColor(hex: dark).nsColor)
    return Color(
      nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
      })
  }
}

/// All views have the same lines, so that nothing moves when the user goes from one to another.
enum Grid {
  static let unit: CGFloat = 8
  static let margin: CGFloat = 24
  /// The title bar and the space below it.
  static let head: CGFloat = 32
  static let row: CGFloat = 52
  static let foot: CGFloat = 64
  /// The width of the names of the rows, with the space after them.
  static let label: CGFloat = 128
  /// The space in a card, to the left and right of its rows.
  static let inset: CGFloat = 16
  /// The Dock above each view.
  static let dock: CGFloat = 112
  static let icon: CGFloat = 28
  /// The height of a button.
  static let key: CGFloat = 28
  /// The text of a button in a row. All of them have the same width.
  static let action: CGFloat = 96
  static let width: CGFloat = 560
  /// The width of a name field, and of the six icons with the space between them.
  static let field: CGFloat = icon * 6 + 12 * 5
  /// The height of the title bar of macOS. It belongs to the window, but not to its content.
  static let titleBar: CGFloat = 28

  /// The window has the same size in almost all views, so that nothing jumps: the Dock and a card
  /// with four rows. It grows only for a page that needs more, so that nothing is cut off.
  static let height = head + rows + foot - titleBar
  static let rows = dock + unit + 4 * row
}

/// The font of macOS, with one size and two weights. Only names and actions are medium. The tone
/// shows what is less important. The headline of the first view is the only larger text.
extension Font {
  static let name = Font.system(size: 13, weight: .medium)
  static let text = Font.system(size: 13)
  static let headline = Font.system(size: 20, weight: .semibold)
  /// A symbol of this size looks as large as the text next to it.
  static let symbol = Font.system(size: 11, weight: .medium)
}

extension String {
  /// Without the sentences that name a command. The window has a button for each of them.
  var forWindow: String {
    components(separatedBy: "\n").map { line in
      let kept = line.components(separatedBy: ". ").filter { !$0.contains("`suitcase ") }
      let text = kept.joined(separator: ". ")
      if text.isEmpty { return line }
      return text.hasSuffix(".") || !line.hasSuffix(".") ? text : text + "."
    }.joined(separator: "\n")
  }
}

extension Text {
  /// Shows commands in quotation marks. All other characters stay as they are, because a file name
  /// can contain Markdown characters.
  init(report: String) {
    let parts = report.components(separatedBy: "`")
    guard parts.count % 2 == 1 else {
      self.init(verbatim: report)
      return
    }
    self.init(
      verbatim: parts.enumerated().map { $0 % 2 == 1 ? "“\($1)”" : $1 }.joined())
  }
}

extension View {
  func name(_ color: Color = Theme.ink) -> some View {
    font(.name).foregroundStyle(color)
  }

  func text(_ color: Color = Theme.inkSoft) -> some View {
    font(.text).foregroundStyle(color).lineSpacing(2)
  }

  /// Uses more lines for a long text, and never cuts it off.
  func wraps() -> some View { fixedSize(horizontal: false, vertical: true) }
}

extension Animation {
  /// A fast start with a soft end.
  static let settle = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.28)
  static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.14)
}

/// Three levels: the main action of a view, other actions, and actions that stay in the background.
struct KeyStyle: ButtonStyle {
  enum Kind { case main, second, warning, quiet }
  let kind: Kind

  func makeBody(configuration: Configuration) -> some View {
    Key(kind: kind, configuration: configuration)
  }

  private struct Key: View {
    let kind: Kind
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isOver = false

    private var color: Color {
      switch kind {
      case .main: isEnabled ? Theme.back : Theme.inkSoft
      case .warning: isEnabled ? Theme.attention : Theme.inkSoft
      case .second: isEnabled ? Theme.ink : Theme.inkSoft
      case .quiet: isEnabled && isOver ? Theme.ink : Theme.inkSoft
      }
    }

    var body: some View {
      configuration.label.name(color).lineLimit(1).fixedSize()
        .padding(.horizontal, kind == .quiet ? 0 : 12).frame(height: Grid.key)
        .background {
          if kind != .quiet {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(kind == .main && isEnabled ? Theme.ink : Theme.surface)
          }
        }
        .opacity(configuration.isPressed ? 0.5 : isOver && isEnabled && kind != .quiet ? 0.8 : 1)
        .animation(.press, value: configuration.isPressed)
        .animation(.press, value: isOver)
        .contentShape(Rectangle().inset(by: -4))
        .onHover { isOver = $0 }
    }
  }
}

extension ButtonStyle where Self == KeyStyle {
  static var quietKey: KeyStyle { KeyStyle(kind: .quiet) }
  static var key: KeyStyle { KeyStyle(kind: .second) }
  static var mainKey: KeyStyle { KeyStyle(kind: .main) }
  /// Only for an action that takes something away.
  static var warningKey: KeyStyle { KeyStyle(kind: .warning) }
}

/// A box with a check mark. A click on the text also works.
struct CheckStyle: ToggleStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
    let isOn = configuration.isOn && isEnabled
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(alignment: .top, spacing: Grid.unit) {
        shape.fill(isOn ? Theme.ink : Theme.card)
          .overlay { shape.strokeBorder(isOn ? Theme.ink : Theme.inkSoft, lineWidth: 1.5) }
          .overlay {
            if isOn {
              Image(systemName: "checkmark").font(.symbol)
                .foregroundStyle(Theme.back)
            }
          }
          .frame(width: 16, height: 16)
        configuration.label.font(.name)
          .foregroundStyle(isEnabled ? Theme.ink : Theme.inkSoft)
      }
      .contentShape(Rectangle().inset(by: -6))
    }
    .buttonStyle(.plain)
    .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
  }
}

/// A switch without text. The row next to it tells what it does.
struct SwitchStyle: ToggleStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let isOn = configuration.isOn
    Button {
      configuration.isOn.toggle()
    } label: {
      Capsule().fill(isOn ? Theme.ink : Theme.inkSoft)
        .overlay(alignment: isOn ? .trailing : .leading) {
          Circle().fill(Theme.back).padding(2)
        }
        .frame(width: 34, height: 20).opacity(isEnabled ? 1 : 0.6)
        .contentShape(Rectangle().inset(by: -8))
        .animation(.press, value: isOn)
    }
    .buttonStyle(.plain)
    .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
  }
}
