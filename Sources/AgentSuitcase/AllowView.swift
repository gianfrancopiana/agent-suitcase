import SuitcaseKit
import SwiftUI

/// Asks for the background item before macOS shows its notice about it. The item starts only after
/// the click, so that the user knows its name when the notice comes.
struct AllowView: View {
  let model: Model
  /// The next step also works without the item.
  let skip: () -> Void

  private var name: String { WatchItem.name }
  private var text: String {
    model.isWatchBlocked
      ? "Turn on \(name) in System Settings, then come back."
      : "It opens each app with the right account and sends each login to the right app."
  }

  /// True until this view goes away, also when the item is already on.
  private var isBusy: Bool { model.isChanging || model.watch == .on }

  var body: some View {
    Page(
      hint: model.isWatchBlocked
        ? nil : "macOS can show a notice about it. You do not need to do anything."
    ) {
      Row {
        VStack(alignment: .leading, spacing: 2) {
          Text(
            model.isWatchBlocked
              ? "macOS keeps it off" : "Let Agent Suitcase run in the background"
          )
          .name(model.isWatchBlocked ? Theme.attention : Theme.ink).wraps()
          Text(text).text().wraps()
        }
        .padding(.vertical, Grid.inset)
        Spacer(minLength: Grid.margin)
        // Inside the row, because the row draws its line at its top edge.
        picture.padding(.vertical, Grid.inset)
      }
    } foot: {
      if model.triedWatch, !isBusy { BackKey("Do it later", action: skip) }
      Spacer(minLength: 0)
      Button(model.isWatchBlocked ? "Open System Settings" : "Allow") {
        if model.isWatchBlocked { WatchItem.openSettings() } else { model.allowWatch() }
      }
      .buttonStyle(.mainKey).disabled(isBusy)
      .keyboardShortcut(model.error == nil ? .defaultAction : nil)
    }
  }

  /// The item with its switch, as System Settings shows it now. Nothing in the picture reacts.
  private var picture: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return HStack(spacing: Grid.unit) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 24, height: 24)
      Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink).fixedSize()
      Spacer(minLength: Grid.unit)
      Capsule().fill(model.isWatchBlocked ? Theme.line : Theme.inkSoft)
        .overlay(alignment: model.isWatchBlocked ? .leading : .trailing) {
          Circle().fill(Theme.card).padding(2)
        }
        .frame(width: 26, height: 15)
    }
    .padding(12).frame(width: 240)
    .background(Theme.back, in: shape)
    .overlay { shape.strokeBorder(Theme.line) }
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}
