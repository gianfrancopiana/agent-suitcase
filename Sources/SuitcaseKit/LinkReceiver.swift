import AppKit

/// Gives each `claude://` link to the correct app.
///
/// All copies of Claude have the same bundle ID, so macOS can give the link of a login to the wrong
/// one. That app refuses the login, because it did not start it.
@MainActor final class LinkReceiver: NSObject, NSApplicationDelegate {
  nonisolated static let scheme = "claude"

  private let locations: Locations
  private var pending: URL?
  private var messages: [(title: String, text: String, isCurrent: () -> Bool)] = []
  /// True while a dialog is open.
  private(set) var isBusy = false

  init(locations: Locations) { self.locations = locations }

  func application(_ application: NSApplication, open urls: [URL]) {
    guard let link = urls.last(where: { $0.scheme?.lowercased() == Self.scheme }) else { return }
    // The user can click again in the browser while the question is open. Then the new link counts.
    pending = link
    // The event from the browser must not wait for the answer.
    afterThisEvent { $0.deliver() }
  }

  /// A dialog must not start from the main queue. The queue would stop, and the watch with it.
  private func afterThisEvent(_ action: @escaping @MainActor (LinkReceiver) -> Void) {
    RunLoop.main.perform { MainActor.assumeIsolated { action(self) } }
  }

  /// Shows a message after the open dialog, if it is still current then.
  func report(_ title: String, _ text: String, if isCurrent: @escaping () -> Bool = { true }) {
    messages.append((title, text, isCurrent))
    afterThisEvent { $0.showMessages() }
  }

  private func showMessages() {
    while !isBusy, !messages.isEmpty {
      let message = messages.removeFirst()
      if message.isCurrent() { show(message.title, message.text) }
    }
  }

  // MARK: - Owner of the links

  /// Makes this program the owner of the links. Each start of Claude changes the owner to Claude.
  func takeLinks() {
    let app = Bundle.main.bundleURL
    let owner = URL(string: "\(Self.scheme)://").flatMap {
      NSWorkspace.shared.urlForApplication(toOpen: $0)
    }
    guard owner?.resolvingSymlinksInPath().path != app.resolvingSymlinksInPath().path, isNecessary
    else { return }
    NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: Self.scheme)
  }

  /// With one Claude app, macOS cannot select the wrong one.
  private var isNecessary: Bool {
    // An unreadable registry says nothing about the number of apps.
    guard let registry = try? Registry.load(from: locations.registry) else { return true }
    return registry.instances.filter { $0.kind == .claude }.count > 1
  }

  // MARK: - Delivery

  private struct Target {
    let app: NSRunningApplication
    let name: String
  }

  private func deliver() {
    guard !isBusy else { return }
    defer { pending = nil }
    do {
      while pending != nil {
        let targets = try openApps()
        if targets.isEmpty { return openDefault() }
        guard let app = targets.count > 1 ? ask(targets) : targets[0].app else { return }
        // The app can quit while the question is open. Then the list is different.
        if app.hasEnded { continue }
        guard let link = pending else { return }
        NSApp.yieldActivation(to: app)
        try app.send(kInternetEventClass, kAEGetURL, link: link, timeout: 5)
        app.activate(options: [.activateAllWindows])
        return
      }
    } catch { report(Self.linkError, "\(error)") }
  }

  private func openApps() throws -> [Target] {
    // The registry gives only the names. A link must also arrive without them.
    let registry = (try? Registry.load(from: locations.registry)) ?? Registry()
    return try AgentApp.claude.openApps().map { app, command in
      let name = app.bundleURL?.deletingPathExtension().lastPathComponent
      return Target(
        app: app, name: Self.label(of: command, in: registry) ?? name ?? AgentApp.claude.name)
    }
  }

  /// The label of the suitcase that this Claude process shows, or nil if it has none.
  nonisolated static func label(of command: String, in registry: Registry) -> String? {
    registry.suitcases.first { suitcase in
      guard let instance = suitcase.claude else { return false }
      return DataFlag.selects(instance.desktopData, in: command) || instance.isMainProcess(command)
    }?.label
  }

  nonisolated static func isLogin(_ link: URL) -> Bool { link.host()?.lowercased() == "login" }

  private func openDefault() {
    guard let link = pending else { return }
    NSWorkspace.shared.open(
      [link], withApplicationAt: locations.original(.claude), configuration: .init()
    ) { _, error in
      guard let message = error?.localizedDescription else { return }
      Task { @MainActor in self.report(Self.linkError, message) }
    }
  }

  // MARK: - Dialogs

  private func ask(_ targets: [Target]) -> NSRunningApplication? {
    let alert = NSAlert()
    let isLogin = pending.map(Self.isLogin) ?? false
    alert.messageText =
      isLogin ? "Which Claude app gets this login?" : "Which Claude app opens this link?"
    if isLogin { alert.informativeText = "Select the app in which you started the login." }
    for target in targets { alert.addButton(withTitle: target.name) }
    alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
    // A wrong key must not select an app.
    alert.buttons[0].keyEquivalent = ""
    let index = run(alert).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    return targets.indices.contains(index) ? targets[index].app : nil
  }

  private static let linkError = "The link could not open"

  private func show(_ title: String, _ text: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    _ = run(alert)
  }

  private func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
    isBusy = true
    defer {
      isBusy = false
      // A link or a message can arrive while the dialog is open.
      afterThisEvent {
        $0.deliver()
        $0.showMessages()
      }
    }
    // The watch is in the background, so another app can cover its dialog.
    alert.window.level = .floating
    NSApp.activate()
    return alert.runModal()
  }
}
