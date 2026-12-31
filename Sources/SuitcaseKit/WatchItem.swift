import Foundation
import ServiceManagement

/// The background item that corrects a wrong start of an app copy, and receives `claude://` links.
///
/// macOS knows only the path of a copy, not its data flag. Thus, a copy opens with the default data
/// after a restart of the Mac, after its own update, or from an old icon in the Dock.
public struct WatchItem {
  static let label = "com.agentsuitcase.watch"
  static let bundleID = label
  public static let subject = "Watch"
  /// The user sees this name in System Settings, and in a browser before it opens a link.
  public static let name = "Agent Suitcase Links"
  /// `launchd` starts the program with these arguments.
  static let arguments = ["watch", "run"]
  private static let configVariable = "XDG_CONFIG_HOME"

  private let locations: Locations
  private let actions: SystemActions
  private let files = FileManager.default

  public init(locations: Locations, actions: SystemActions = .live) {
    self.locations = locations
    self.actions = actions
  }

  var propertyList: URL {
    locations.home.appending(path: "Library/LaunchAgents/\(Self.label).plist")
  }
  private var folder: URL { locations.configHome.appending(path: "agentsuitcase/watch") }
  /// macOS gives links only to an app.
  var app: URL { folder.appending(path: "\(Self.name).app") }
  /// A copy of the `suitcase` command. The original can move, for example with the window.
  var program: URL { app.appending(path: Launcher.program) }
  /// A command without an app around it cannot receive links, so `turnOn` removes it.
  private var oldProgram: URL { folder.appending(path: "suitcase") }

  /// True if the item is off in System Settings. Only the user can turn it on again there.
  public var isBlocked: Bool {
    files.fileExists(atPath: propertyList.path)
      && SMAppService.statusForLegacyPlist(at: propertyList) == .requiresApproval
  }

  /// Opens the list of background items in System Settings.
  public static func openSettings() { SMAppService.openSystemSettingsLoginItems() }

  public enum State: Sendable { case off, stopped, old, on }

  /// True if the item is installed, but no app copy needs it.
  public var isUnused: Bool {
    guard let registry = try? Registry.load(from: locations.registry) else { return false }
    return isUnused(in: registry)
  }

  func isUnused(in registry: Registry) -> Bool {
    files.fileExists(atPath: propertyList.path) && !Self.isNecessary(for: registry)
  }

  /// Only an app copy can start with the wrong data.
  static func isNecessary(for registry: Registry) -> Bool {
    registry.instances.contains { !$0.isDefault }
  }

  /// `build` is the build of the current `suitcase` command.
  func state(_ commands: [String], build: BuildID?) -> State {
    guard files.fileExists(atPath: propertyList.path) else { return .off }
    let command = ([program.path] + Self.arguments).joined(separator: " ")
    guard commands.contains(command) else { return .stopped }
    if let build, BuildID(contentsOf: program) != build { return .old }
    return .on
  }

  /// Installs or updates the item, and starts it.
  public func turnOn(program source: URL? = Creator.program(), dryRun: Bool = false) throws
    -> [String]
  {
    guard let source else { throw Creator.hasNoProgram }
    let changes = [
      "Write \(locations.display(app.path)).",
      "Write \(locations.display(propertyList.path)).",
      "Start the watch now and at each login.",
      "Send `claude://` links to the watch. It gives them to the correct Claude app.",
    ]
    if dryRun { return changes }
    try files.createPrivateFolder(folder)
    try installApp(program: source.resolvingSymlinksInPath())
    if files.fileExists(atPath: oldProgram.path) { try files.removeItem(at: oldProgram) }
    let info: [String: Any] = [
      "Label": Self.label, "ProgramArguments": [program.path] + Self.arguments,
      "RunAtLoad": true, "KeepAlive": true, "ProcessType": "Interactive",
      "LimitLoadToSessionType": "Aqua",
      // `launchd` does not know the variables of your shell.
      "EnvironmentVariables": [Self.configVariable: locations.configHome.path],
    ]
    try files.createDirectory(
      at: propertyList.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: propertyList, options: .atomic)
    guard actions.load(Self.label, propertyList) else {
      throw Failure(
        "macOS did not start the background item. Open System Settings > General > Login Items & Extensions, and allow \"\(Self.name)\". Then try again."
      )
    }
    return changes
  }

  /// Makes the app of the watch, then exchanges it with the old one.
  private func installApp(program: URL) throws {
    let staged = folder.appending(path: ".\(UUID().uuidString).app")
    let old = folder.appending(path: ".\(UUID().uuidString).old")
    defer { for item in [staged, old] { try? files.removeItem(at: item) } }
    let environment = [Self.configVariable: locations.configHome.path]
    let types = [["CFBundleURLName": "Claude", "CFBundleURLSchemes": [LinkReceiver.scheme]]]
    try Launcher.writeApp(
      at: staged, name: app.deletingPathExtension().lastPathComponent, id: Self.bundleID,
      // The question about a login shows this icon.
      icon: Data(PackageResources.AppIcon_icns), program: program,
      info: ["CFBundleURLTypes": types, "LSEnvironment": environment],
      actions: actions)
    // The current command can be in the old app. Thus, the old app stays until this step.
    let isUpdate = files.fileExists(atPath: app.path)
    if isUpdate { try files.moveItem(at: app, to: old) }
    do { try files.moveItem(at: staged, to: app) } catch {
      if isUpdate { try files.moveItem(at: old, to: app) }
      throw error
    }
    actions.register(app)
  }

  /// Stops the item and removes its files.
  public func turnOff(dryRun: Bool = false) throws -> [String] {
    let items = [propertyList, app, oldProgram].filter { files.fileExists(atPath: $0.path) }
    if items.isEmpty { return [] }
    let changes =
      ["Stop the watch.", "Send `claude://` links to Claude again."]
      + items.map { "Remove \(locations.display($0.path))." }
    if dryRun { return changes }
    guard actions.load(Self.label, nil) else { throw Failure("macOS did not stop the watch.") }
    actions.sendLinks(LinkReceiver.scheme, locations.original(.claude))
    for item in items { try files.removeItem(at: item) }
    return changes
  }
}

/// An app copy that runs without its data flag, and the launcher that opens it correctly.
struct WrongStart: Equatable {
  let kind: AgentApp
  let launcher: URL
  /// The name that the user sees in the Dock.
  var name: String { launcher.deletingPathExtension().lastPathComponent }

  /// An app that is open for longer can hold work, for example when the user installs the watch.
  /// After a login, the apps and the watch start at almost the same time.
  static func isRecent(_ launch: Date?, now: Date = Date()) -> Bool {
    launch.map { now.timeIntervalSince($0) < 120 } ?? false
  }

  /// Returns nil if the process is not an app copy, or if it has a data flag.
  init?(command: String, registry: Registry, locations: Locations) {
    // A flag with different data is a choice of the user. `doctor` reports it.
    guard !DataFlag.isPresent(in: command) else { return nil }
    let owners = registry.instances.filter { instance in
      guard !instance.isDefault, let app = instance.app,
        app != locations.original(instance.kind).path
      else { return false }
      let program = "\(app)/Contents/MacOS/\(instance.kind.name)"
      return command == program || command.hasPrefix(program + " ")
    }
    // Two suitcases can use one copy. Then the correct launcher is not known.
    guard owners.count == 1, let path = owners[0].launcher,
      FileManager.default.fileExists(atPath: path)
    else { return nil }
    kind = owners[0].kind
    launcher = URL(filePath: path)
  }
}
