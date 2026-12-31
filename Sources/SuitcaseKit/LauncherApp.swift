import AppKit

/// Runs when macOS opens a launcher that `suitcase add` made.
@MainActor public struct LauncherApp {
  private let plan: LaunchPlan
  private let title: String
  private let icon: URL?

  /// Returns nil if the program runs as the `suitcase` command.
  public init?(bundle: Bundle = .main) {
    guard let plan = LaunchPlan(info: bundle.infoDictionary ?? [:]) else { return nil }
    self.plan = plan
    title = bundle.infoDictionary?["CFBundleName"] as? String ?? plan.kind.name
    icon = (bundle.infoDictionary?["CFBundleIconFile"] as? String).flatMap {
      bundle.url(forResource: ($0 as NSString).deletingPathExtension, withExtension: "icns")
    }
  }

  public func run() -> Never {
    AccountVariables.clear()
    _ = NSApplication.shared
    do {
      try open()
    } catch { stop("\(error)") }
    // The app opens in a different process. Wait for the result.
    NSApp.run()
    exit(0)
  }

  private func open() throws {
    let open = try plan.kind.openApps()
    switch plan.step(open: open.map(\.command)) {
    case .show(let index): try show(open[index].app)
    case .quitFirst:
      throw LaunchPlan.isOpenElsewhere
    case .start: try start()
    }
  }

  private func show(_ app: NSRunningApplication) throws {
    if app.isHidden { app.unhide() }
    // Brings back a closed window, as a click in the Dock does. `activate` shows only open windows,
    // and still works if this event fails.
    try? app.send(kCoreEventClass, kAEReopenApplication, timeout: 2)
    NSApp.yieldActivation(to: app)
    if !app.activate(options: [.activateAllWindows]) && !app.isActive {
      throw Failure("macOS could not show the window. Select it in the Dock.")
    }
    exit(0)
  }

  private func start() throws {
    try plan.checkFolders()
    if plan.kind == .chatgpt {
      // An unreadable registry stops the launch, because it can hide a shared login.
      for place in try plan.places(from: .current()) {
        try plan.checkLogin(in: Registry.load(from: place.registry), place)
      }
    }
    guard let icon, let image = NSImage(contentsOf: icon) else {
      throw Failure("The icon of the launcher is missing.")
    }
    let app = URL(filePath: plan.app)
    try plan.copy(.live).prepare(icon: image)
    let options = NSWorkspace.OpenConfiguration()
    options.createsNewApplicationInstance = true
    options.arguments = plan.arguments
    options.environment = plan.environment
    NSWorkspace.shared.openApplication(at: app, configuration: options) { _, error in
      let message = error?.localizedDescription
      DispatchQueue.main.async {
        if let message { stop(message) }
        exit(0)
      }
    }
  }

  private func stop(_ message: String) -> Never {
    let alert = NSAlert()
    alert.messageText = "\(title) could not open"
    alert.informativeText = message
    NSApp.activate()
    alert.runModal()
    exit(1)
  }
}
