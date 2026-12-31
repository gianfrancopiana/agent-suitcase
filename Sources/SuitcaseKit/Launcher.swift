import Foundation
import Security

/// Creates a launcher app, or changes its name, icon, or program.
struct Launcher {
  let url: URL
  let actions: SystemActions

  /// The reason that the tool must not change this launcher, or nil.
  var obstacle: String? {
    // A copy of a link still leads to the original. An edit or a signature can then change it.
    if FileManager.default.isLink(url) { return "it is a link" }
    do {
      let link = try FileManager.default.firstLink(in: url) { _ in true }
      if link != nil { return "it contains a link" }
    } catch { return "the tool cannot read all of it" }
    let contents = url.appending(path: "Contents")
    guard let id = LaunchPlan.info(of: url)["CFBundleIdentifier"] as? String else {
      return "it is not a complete app"
    }
    if let app = AgentApp.allCases.first(where: { id.hasPrefix($0.makerID) }) {
      return "\(app.maker) made it"
    }
    if FileManager.default.fileExists(
      atPath: contents.appending(path: "Resources/Scripts/main.scpt").path)
    {
      return "another tool manages it"
    }
    if hasDeveloperSignature { return "a developer signed it" }
    return nil
  }

  /// True if the tool made this launcher for the instance with a different build, and can update it.
  func isOld(for build: BuildID, of instance: Instance) -> Bool {
    guard Self.plan(LaunchPlan.info(of: url), for: instance) != nil else { return false }
    return BuildID(contentsOf: url.appending(path: Self.program)) != build && obstacle == nil
  }

  /// The plan of a launcher that starts the `suitcase` command for this instance.
  private static func plan(_ info: [String: Any], for instance: Instance) -> LaunchPlan? {
    guard info["CFBundleExecutable"] as? String == executable, let plan = LaunchPlan(info: info),
      plan.opens(instance)
    else { return nil }
    return plan
  }

  private static let executable = "suitcase"
  /// The place of the `suitcase` command in a launcher.
  static let program = "Contents/MacOS/\(executable)"

  /// A new signature would remove the identity of the developer.
  private var hasDeveloperSignature: Bool {
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
      SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        == errSecSuccess
    else { return false }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] != nil
  }

  /// Makes a new launcher. It contains the `suitcase` command and the plan for one suitcase.
  func create(icon: Data, program: URL, plan: LaunchPlan) throws {
    let files = FileManager.default
    let name = url.deletingPathExtension().lastPathComponent
    let folder = url.deletingLastPathComponent()
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    let staged = folder.appending(path: ".suitcase-\(UUID().uuidString).app")
    defer { try? files.removeItem(at: staged) }
    // A bundle ID accepts only ASCII letters, numbers, hyphens, and periods.
    let suffix = plan.id.unicodeScalars.map {
      $0.isASCII ? String($0) : "u" + String($0.value, radix: 16)
    }.joined()
    // One suitcase can have a launcher for each app.
    let prefix = "com.agentsuitcase.launcher." + (plan.kind == .claude ? "" : "chatgpt.")
    try Self.writeApp(
      at: staged, name: name, id: prefix + suffix, icon: icon, program: program,
      info: [LaunchPlan.key: plan.values], actions: actions)
    try files.moveItem(at: staged, to: url)
  }

  /// Writes and signs an app that starts the `suitcase` command. The signature comes last, so all
  /// other files must be in the app before.
  static func writeApp(
    at app: URL, name: String, id: String, icon: Data, program: URL, info: [String: Any],
    actions: SystemActions
  ) throws {
    let files = FileManager.default
    let file = app.appending(path: Self.program)
    try files.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Self.copy(program, to: file)
    let resources = app.appending(path: "Contents/Resources")
    try files.createDirectory(at: resources, withIntermediateDirectories: true)
    try icon.write(to: resources.appending(path: "Profile.icns"))
    let standard: [String: Any] = [
      "CFBundleName": name, "CFBundleDisplayName": name, "CFBundleExecutable": executable,
      "CFBundleIdentifier": id, "CFBundleIconFile": "Profile.icns", "CFBundlePackageType": "APPL",
      "CFBundleInfoDictionaryVersion": "6.0", "CFBundleShortVersionString": "1.0",
      "CFBundleVersion": "1", "LSMinimumSystemVersion": "14.0", "NSHighResolutionCapable": true,
      // This app has no icon in the Dock.
      "LSUIElement": true,
    ]
    try PropertyListSerialization.data(
      fromPropertyList: standard.merging(info) { $1 }, format: .xml, options: 0
    ).write(to: app.appending(path: "Contents/Info.plist"))
    try actions.sign(app)
  }

  /// macOS marks each file of a downloaded app, and it can refuse to open a launcher with that
  /// mark. The user already agreed to open the app, so the copy does not need the mark.
  private static func copy(_ program: URL, to file: URL) throws {
    try FileManager.default.copyItem(at: program, to: file)
    removexattr(file.path, "com.apple.quarantine", 0)
  }

  /// The parts to change. A part without a value stays as it is.
  struct Change {
    var name: String?
    var icon: Data?
    var program: Program?
  }

  struct Program {
    let command: URL
    /// The folder of the registry that has this launcher.
    let configHome: URL
    /// The launcher must open this instance.
    let instance: Instance
  }

  /// Changes a copy, then exchanges it with the original. Keeps the original as a backup.
  func edit(_ change: Change, backup: URL) throws -> URL {
    if let obstacle { throw EditError.cannotEditLauncher(url.path, reason: obstacle) }
    let files = FileManager.default
    let folder = url.deletingLastPathComponent()
    let staged = folder.appending(path: ".suitcase-\(UUID().uuidString).app")
    defer { try? files.removeItem(at: staged) }
    try files.copyItem(at: url, to: staged)

    let plist = staged.appending(path: "Contents/Info.plist")
    var format = PropertyListSerialization.PropertyListFormat.xml
    guard
      var info = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: plist), format: &format) as? [String: Any]
    else { throw EditError.cannotEditLauncher(url.path, reason: "it is not a complete app") }
    if let name = change.name {
      info["CFBundleName"] = name
      info["CFBundleDisplayName"] = name
    }
    if let icon = change.icon {
      let resources = staged.appending(path: "Contents/Resources")
      try files.createDirectory(at: resources, withIntermediateDirectories: true)
      let file = LaunchPlan.iconFile(info) ?? "Profile.icns"
      try icon.write(to: resources.appending(path: file))
      info["CFBundleIconFile"] = file
      // An icon from an asset catalog has priority over the icon file.
      info["CFBundleIconName"] = nil
    }
    if let program = change.program {
      // Another tool can replace the launcher after the check.
      guard var plan = Self.plan(info, for: program.instance) else {
        throw EditError.cannotEditLauncher(url.path, reason: "it does not open this suitcase")
      }
      let file = staged.appending(path: Self.program)
      try files.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
      try Self.copy(program.command, to: file)
      // Add the folder if the launcher does not state it.
      plan.configHome = plan.configHome ?? program.configHome.path
      info[LaunchPlan.key] = plan.values
    }
    try PropertyListSerialization.data(fromPropertyList: info, format: format, options: 0)
      .write(to: plist)
    try actions.sign(staged)
    // macOS shows the old icon until the date of the app changes. A copy keeps the old date.
    try files.setAttributes([.modificationDate: Date()], ofItemAtPath: staged.path)

    let result = change.name.map { folder.appending(path: "\($0).app") } ?? url
    try files.createPrivateFolder(backup.deletingLastPathComponent())
    try files.moveItem(at: url, to: backup)
    do {
      try files.moveItem(at: staged, to: result)
    } catch {
      try files.moveItem(at: backup, to: url)
      throw error
    }
    actions.register(result)
    return result
  }

  /// Puts the original back after a later step fails.
  func undo(_ result: URL, backup: URL) throws {
    try FileManager.default.removeItem(at: result)
    try FileManager.default.moveItem(at: backup, to: url)
    actions.register(url)
  }
}
