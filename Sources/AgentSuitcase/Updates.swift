import Sparkle
import SwiftUI

/// Finds and installs new releases. Only a release knows where to look, so a build that you make
/// yourself does not replace itself.
@MainActor
final class Updates: ObservableObject {
  @Published private(set) var canCheck = false
  @Published private(set) var isAutomatic = false
  private let controller: SPUStandardUpdaterController?

  init() {
    guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else {
      controller = nil
      return
    }
    let controller = SPUStandardUpdaterController(updaterDelegate: nil, userDriverDelegate: nil)
    self.controller = controller
    controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$isAutomatic)
  }

  var isAvailable: Bool { controller != nil }

  func check() { controller?.updater.checkForUpdates() }

  func setAutomatic(_ isOn: Bool) { controller?.updater.automaticallyChecksForUpdates = isOn }
}

/// The items in the app menu. The menu shows a change only if a view observes it.
struct UpdateItems: View {
  @ObservedObject var updates: Updates

  var body: some View {
    Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
    Toggle(
      "Check for Updates Automatically",
      isOn: Binding { updates.isAutomatic } set: { updates.setAutomatic($0) })
  }
}
