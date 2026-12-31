import AppKit

/// The copy of an app that one suitcase uses. The Dock shows the icon of the copy.
struct AppCopy {
  let kind: AgentApp
  let url: URL
  let original: URL
  let probe: SystemProbe

  static func version(_ app: URL) -> String? {
    LaunchPlan.info(of: app)["CFBundleVersion"] as? String
  }

  /// The version that a copy can get, or nil if the original is missing or is a different app.
  static func newestVersion(_ original: URL, _ kind: AgentApp) -> String? {
    let info = LaunchPlan.info(of: original)
    guard info["CFBundleIdentifier"] as? String == kind.bundleID else { return nil }
    return info["CFBundleVersion"] as? String
  }

  /// Explains why the tool cannot copy this app. Does not check the signature.
  static func checkOriginal(_ app: URL, _ kind: AgentApp) throws {
    guard version(app) != nil else {
      throw Failure("Install \(kind.name) at \(app.path), then try again.")
    }
    if kind == .chatgpt, kind.presence(at: app) == .different {
      throw Failure(
        "\(app.path) is not the ChatGPT app with Codex. Install that app, then try again.")
    }
  }

  /// Creates the copy, or replaces it if the original is newer. Do not call it while the copy is open.
  func prepare(icon: NSImage) throws {
    try check()
    guard let current = Self.version(url) else { return try install(icon: icon, replacing: false) }
    // Without the original, the copy still works.
    if let newest = Self.newestVersion(original, kind),
      current.compare(newest, options: .numeric) == .orderedAscending
    {
      return try install(icon: icon, replacing: true)
    }
    // An update of the copy removes the icon.
    if !FinderIcon.exists(on: url) { try FinderIcon.set(icon, of: url) }
  }

  /// Throws if `prepare` cannot make or use the copy. Changes nothing.
  func check() throws {
    guard Target(url) != .absent else {
      return try Self.checkOriginal(original, kind)
    }
    // A link can lead to an app that another suitcase uses.
    guard !FileManager.default.isLink(url), Self.version(url) != nil else {
      throw Failure("\(url.path) is not a copy of \(kind.name). Move it, then try again.")
    }
    // An update deletes the old copy, so first make sure that it is one.
    guard probe.isSigned(url, kind) else {
      throw Failure(
        "macOS cannot confirm that \(kind.maker) signed \(url.path). Move it to the Trash, then try again. The tool then makes a new copy."
      )
    }
  }

  /// Checks the new copy before it takes the place of the old one.
  private func install(icon: NSImage, replacing: Bool) throws {
    let files = FileManager.default
    let folder = url.deletingLastPathComponent()
    try files.createPrivateFolder(folder)
    let staging = folder.appending(path: ".suitcase-\(UUID().uuidString)")
    try files.createPrivateFolder(staging)
    defer { try? files.removeItem(at: staging) }
    let staged = staging.appending(path: url.lastPathComponent)
    // On one APFS disk, the copy uses almost no space.
    // `copyItem` copies a link as a link.
    try files.copyItem(at: original.resolvingSymlinksInPath(), to: staged)
    guard probe.isSigned(staged, kind) else {
      throw Failure("macOS cannot confirm that \(kind.maker) signed \(original.path).")
    }
    try FinderIcon.set(icon, of: staged)
    guard replacing else { return try files.moveItem(at: staged, to: url) }
    guard renamex_np(staged.path, url.path, UInt32(RENAME_SWAP)) == 0 else {
      throw Failure("macOS could not update \(url.path).")
    }
  }
}
