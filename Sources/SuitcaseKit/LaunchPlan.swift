import Foundation

/// What one launcher opens. The launcher keeps it in its `Info.plist`, so that it works from
/// Finder, where the variables of your shell do not exist.
struct LaunchPlan: Equatable {
  static let key = "AgentSuitcase"

  /// The ID in the registry. `adopt` uses it to build a lost registry again.
  let id: String
  var kind = AgentApp.claude
  let original: String
  let app: String
  let desktopData: String
  let codeData: String
  /// The `configHome` of `Locations` when the tool made the launcher. Finder does not know
  /// `XDG_CONFIG_HOME` from your shell.
  /// If a launcher does not state it, `refresh` adds it.
  var configHome: String?

  /// Reads the file, because `Bundle` keeps the old content after an app changes.
  static func info(of app: URL) -> [String: Any] {
    NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) as? [String: Any] ?? [:]
  }

  /// The name of the icon file. The property list can omit the extension.
  static func iconFile(_ info: [String: Any]) -> String? {
    guard let name = info["CFBundleIconFile"] as? String else { return nil }
    return URL(filePath: name.hasSuffix(".icns") ? name : "\(name).icns").lastPathComponent
  }

  /// False if the launcher opens a different suitcase, for example after the user restored an old one.
  func opens(_ instance: Instance) -> Bool {
    kind == instance.kind && PathWalk.isSame(desktopData, instance.desktopData)
      && instance.codeData.map { PathWalk.isSame(codeData, $0) } == true
  }

  var values: [String: String] {
    var values = [
      "id": id, "kind": kind.rawValue, "original": original, "app": app,
      "desktopData": desktopData, "codeData": codeData,
    ]
    values["configHome"] = configHome
    return values
  }

  var arguments: [String] { [DataFlag.name + desktopData] }
  var environment: [String: String] { environment(in: .current()) }

  func environment(in locations: Locations) -> [String: String] {
    var values = kind.environment(desktopData: desktopData, codeData: codeData)
    // With the variable, Claude Code uses a different login and state file, even for this folder.
    if instance.sharesCodeData(locations) { values[kind.codeVariable] = nil }
    return values
  }

  private var instance: Instance {
    Instance(
      kind, isDefault: false, app: app, launcher: nil, desktopData: desktopData, codeData: codeData)
  }

  func copy(_ probe: SystemProbe) -> AppCopy {
    AppCopy(kind: kind, url: URL(filePath: app), original: URL(filePath: original), probe: probe)
  }

  /// Throws if a new start is not possible. The launcher and `suitcase open` make the same checks.
  func checkFolders() throws {
    // A missing folder is possibly on another disk. A new empty one would hide that.
    for path in [desktopData, codeData]
    where FileManager.default.existingFolder(URL(filePath: path)) == nil {
      throw Failure("\(path) does not exist. Open Agent Suitcase, or run `suitcase doctor`.")
    }
  }

  /// The places with a registry that can show a shared login: the stored one, and the one that the
  /// window uses. The user can move the registry later, so the stored one can be missing.
  func places(from current: Locations) throws -> [Locations] {
    guard let configHome else { return [current] }
    let stored = Locations(
      home: current.home, applications: current.applications,
      configHome: URL(filePath: configHome, directoryHint: .isDirectory))
    if PathWalk.isSame(stored.registry.path, current.registry.path)
      || Target.isConfirmedMissing(stored.registry)
    {
      return [current]
    }
    // The registry is possibly on another disk, or macOS denies access. It could show a shared
    // login, so the launch stops.
    if !FileManager.default.fileExists(atPath: stored.registry.path) {
      throw Failure(
        "The launcher cannot read \(stored.registry.path). If it is on another disk, connect the disk."
      )
    }
    return Target.isConfirmedMissing(current.registry) ? [stored] : [stored, current]
  }

  /// The user can open the launcher directly, so it makes the same check as `suitcase open`.
  func checkLogin(in registry: Registry, _ locations: Locations) throws {
    // `adopt` can give the suitcase a new ID, so the folder identifies it.
    let suitcase =
      registry.suitcases.first { $0[kind]?.desktopData == desktopData }
      ?? Suitcase(id: id, label: id)
    try registry.refuseBorrowedLogin(instance, of: suitcase, locations)
  }

  static let isOpenElsewhere = Failure(
    "The app is open with the data of another suitcase. Quit it, then try again.")

  enum Step: Equatable {
    /// The suitcase is open. Show the process with this position in the list.
    case show(Int)
    /// The app copy is open with other data.
    case quitFirst
    case start
  }

  /// Chooses the step from the command line of each open app of this kind.
  func step(open commands: [String]) -> Step {
    if let index = commands.firstIndex(where: { DataFlag.selects(desktopData, in: $0) }) {
      return .show(index)
    }
    return commands.contains { $0.hasPrefix(app + "/Contents/MacOS/") } ? .quitFirst : .start
  }
}

extension LaunchPlan {
  /// Returns nil if the program does not run as a launcher.
  init?(info: [String: Any]) {
    guard let values = info[Self.key] as? [String: String],
      let id = values["id"], let original = values["original"], let app = values["app"],
      let desktopData = values["desktopData"], let codeData = values["codeData"]
    else { return nil }
    // A launcher that does not name its app opens Claude.
    let name = values["kind"] ?? AgentApp.claude.rawValue
    guard let kind = AgentApp(rawValue: name) else { return nil }
    self.init(
      id: id, kind: kind, original: original, app: app, desktopData: desktopData,
      codeData: codeData, configHome: values["configHome"])
  }
}
