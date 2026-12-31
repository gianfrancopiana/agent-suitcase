import SuitcaseKit
import SwiftUI

extension IconDesign {
  /// The icons that the window offers. They are the same for all apps, and there are only a few, so
  /// that the choice is easy. The command also accepts other colors and a picture.
  static let offered: [(name: String, design: IconDesign)] =
    [("Original", .original), ("Black", .dark(nil))]
    + ["blue", "green", "purple", "yellow"].compactMap { name in
      IconColor(name).map { (name.capitalized, .color($0)) }
    }
  /// The icon that the second suitcase gets first. The example in the first view has it too.
  static let second = offered.first { $0.name == "Blue" }?.design ?? .dark(nil)
}

struct IconChoices: View {
  let app: AgentApp
  /// Empty until all of them are ready.
  let samples: [NSImage]
  let selection: IconDesign?
  /// An icon that is not one of the choices.
  var current: NSImage?
  /// Why the icon cannot change. The other icons then stay visible, but are off.
  var lock: String?
  let select: (IconDesign) -> Void

  var body: some View {
    HStack(spacing: 12) {
      ForEach(Array(IconDesign.offered.enumerated()), id: \.offset) { index, offer in
        let sample = samples.indices.contains(index) ? samples[index] : nil
        key(offer.name, sample, isSelected: selection == offer.design) { select(offer.design) }
      }
      // An icon from the command, such as a picture. It is the last one, because it disappears after
      // a choice. A second click must not select the icon next to the first one.
      if selection == nil, let current, !samples.isEmpty {
        key("Now", current, isSelected: true) {}
      }
    }
    .accessibilityElement(children: .contain).accessibilityLabel("Icon for \(app.name)")
  }

  private func key(
    _ name: String, _ icon: NSImage?, isSelected: Bool, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) { AppIcon(icon: icon, side: Grid.icon) }
      .buttonStyle(LiftStyle()).disabled(lock != nil)
      .opacity(lock == nil || isSelected ? 1 : 0.3)
      .overlay {
        if isSelected {
          RoundedRectangle(cornerRadius: 10.5, style: .continuous)
            .strokeBorder(Theme.ink, lineWidth: 2).padding(-4).allowsHitTesting(false)
        }
      }
      .accessibilityLabel(name).help(lock ?? name)
      .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// Comes up a little below the pointer.
private struct LiftStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View { Lift(configuration: configuration) }

  private struct Lift: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isOver = false

    var body: some View {
      configuration.label
        .scaleEffect(configuration.isPressed ? 0.95 : isOver && isEnabled ? 1.05 : 1)
        .animation(.press, value: configuration.isPressed)
        .animation(.press, value: isOver)
        .contentShape(Rectangle())
        .onHover { isOver = $0 }
    }
  }
}
