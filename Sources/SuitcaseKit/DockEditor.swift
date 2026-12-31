import Foundation

/// The settings of the Dock. macOS has no official way to add an app, so the tool changes the same
/// list as `defaults write com.apple.dock`. The Dock reads it only when it starts.
public struct DockSettings: Sendable {
  /// The list of apps as a property list. Nil if it is not there.
  var load: @Sendable () -> Data?
  /// Returns false if macOS refuses.
  var save: @Sendable (Data) -> Bool
  /// Starts the Dock again, and waits until it had the time to read or change its list.
  var restart: @Sendable () -> Void

  private static let key = "persistent-apps"

  /// The real Dock always belongs to the account of the user. A different home folder, such as the
  /// one of a test, gets only a file.
  public static func of(_ locations: Locations) -> DockSettings {
    let account = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
    let isAccount =
      account.map { URL(filePath: $0).resolvingSymlinksInPath().path }
      == locations.home.resolvingSymlinksInPath().path
    return isAccount
      ? preferences(of: "com.apple.dock")
      : file(locations.home.appending(path: "Library/Preferences/com.apple.dock.plist"))
  }

  static func preferences(of domain: String) -> DockSettings {
    DockSettings(
      load: {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString).flatMap(data)
      },
      save: {
        // An organization can fix the Dock with a profile.
        guard !CFPreferencesAppValueIsForced(key as CFString, domain as CFString),
          let list = try? PropertyListSerialization.propertyList(from: $0, format: nil)
        else { return false }
        CFPreferencesSetAppValue(key as CFString, list as CFPropertyList, domain as CFString)
        return CFPreferencesAppSynchronize(domain as CFString)
      },
      restart: {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/killall")
        process.arguments = ["-u", NSUserName(), "Dock"]
        process.standardError = FileHandle.nullDevice
        _ = try? process.runToEnd()
        Thread.sleep(forTimeInterval: 1.5)
      })
  }

  private static func file(_ url: URL) -> DockSettings {
    DockSettings(
      load: { (NSDictionary(contentsOf: url)?[key]).flatMap(data) },
      save: {
        guard let settings = NSMutableDictionary(contentsOf: url),
          let list = try? PropertyListSerialization.propertyList(from: $0, format: nil)
        else { return false }
        settings[key] = list
        return (try? settings.write(to: url)) != nil
      }, restart: {})
  }

  private static func data(_ list: Any) -> Data? {
    try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
  }
}

/// Adds launchers to the Dock of the user, and takes the ones of a removed suitcase out of it.
public struct DockEditor {
  private let locations: Locations
  private let settings: DockSettings

  public init(locations: Locations, settings: DockSettings? = nil) {
    self.locations = locations
    self.settings = settings ?? .of(locations)
  }

  /// The paths of all apps that stay in the Dock. Nil if the tool cannot read them.
  public func paths() -> Set<String>? { tiles().map { Set($0.compactMap(Self.path)) } }

  /// Puts the launchers at the end of the apps in the Dock. A launcher takes the place of its own
  /// earlier one, which has a question mark after a new name. All other items stay as they are.
  public func add(_ launchers: [URL]) throws {
    guard var tiles = tiles() else { throw notAdded("read") }
    let known = Set(tiles.compactMap(Self.path))
    let new = launchers.filter { !known.contains(Self.path($0)) }
    if new.isEmpty { return }
    for launcher in new where !FileManager.default.fileExists(atPath: launcher.path) {
      throw Failure("\(locations.display(launcher.path)) does not exist.")
    }
    try backUp(tiles)
    for launcher in new {
      let id = LaunchPlan.info(of: launcher)["CFBundleIdentifier"] as? String
      let earlier = tiles.firstIndex { tile in
        id != nil && Self.id(tile) == id && Self.isLost(tile)
      }
      if let earlier {
        tiles[earlier] = Self.tile(launcher, id: id)
      } else {
        tiles.append(Self.tile(launcher, id: id))
      }
    }
    // The Dock can write its earlier list when it stops.
    guard try save(tiles), let paths = paths(),
      new.allSatisfy({ paths.contains(Self.path($0)) })
    else { throw notAdded("change") }
  }

  /// The items that a suitcase can have in the Dock. Read them before the removal of the suitcase.
  public struct Items: Sendable {
    fileprivate let paths: Set<String>
    /// They also find a launcher that had a different name when the user added it.
    fileprivate let ids: Set<String>

    public init(_ suitcase: Suitcase) {
      let launchers = suitcase.instances.compactMap(\.launcher).map { URL(filePath: $0) }
      let copies = suitcase.instances.filter { !$0.isDefault }.compactMap(\.app)
      paths = Set((launchers + copies.map { URL(filePath: $0) }).map(DockEditor.path))
      ids = Set(launchers.compactMap { LaunchPlan.info(of: $0)["CFBundleIdentifier"] as? String })
    }
  }

  /// Takes these items out of the Dock, but only the ones whose app does not exist anymore. Without
  /// such an item, the Dock does not start again.
  public func remove(_ items: Items) throws {
    let failure = Failure("The suitcase is removed. Drag its old icons out of the Dock.")
    // The user can have no list of apps at all.
    guard let tiles = tiles() else { return }
    let isOld = { (tile: [String: Any]) in
      Self.isLost(tile)
        && (Self.path(tile).map(items.paths.contains) == true
          || Self.id(tile).map(items.ids.contains) == true)
    }
    if !tiles.contains(where: isOld) { return }
    do { try backUp(tiles) } catch { throw failure }
    guard try save(tiles.filter { !isOld($0) }), self.tiles()?.contains(where: isOld) == false
    else { throw failure }
  }

  private func save(_ tiles: [[String: Any]]) throws -> Bool {
    let data = try PropertyListSerialization.data(
      fromPropertyList: tiles, format: .binary, options: 0)
    guard settings.save(data) else { return false }
    settings.restart()
    return true
  }

  private func notAdded(_ action: String) -> Failure {
    Failure(
      "The tool cannot \(action) the Dock. Drag the app from "
        + "\(locations.display(locations.userApplications.path)) to the Dock.")
  }

  private func backUp(_ tiles: [[String: Any]]) throws {
    let folder = locations.newBackup()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let data = try PropertyListSerialization.data(
      fromPropertyList: ["persistent-apps": tiles], format: .xml, options: 0)
    try data.write(to: folder.appending(path: "com.apple.dock.plist"))
  }

  private func tiles() -> [[String: Any]]? {
    settings.load().flatMap {
      try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [[String: Any]]
    }
  }

  /// The Dock adds the other values itself.
  private static func tile(_ app: URL, id: String?) -> [String: Any] {
    var data: [String: Any] = [
      "file-data": [
        "_CFURLString": URL(filePath: app.path, directoryHint: .isDirectory).absoluteString,
        // The string is a URL and not a path.
        "_CFURLStringType": 15,
      ] as [String: Any],
      "file-label": app.deletingPathExtension().lastPathComponent,
      "file-type": 41,
    ]
    // It finds this launcher again after a new name.
    data["bundle-identifier"] = id
    return ["tile-type": "file-tile", "tile-data": data]
  }

  private static func id(_ tile: [String: Any]) -> String? {
    (tile["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
  }

  /// The Dock shows a question mark for it.
  private static func isLost(_ tile: [String: Any]) -> Bool {
    path(tile).map { !FileManager.default.fileExists(atPath: $0) } ?? false
  }

  private static func path(_ tile: [String: Any]) -> String? {
    let data = (tile["tile-data"] as? [String: Any])?["file-data"] as? [String: Any]
    guard let text = data?["_CFURLString"] as? String else { return nil }
    return text.hasPrefix("/") ? path(URL(filePath: text)) : URL(string: text).map(path)
  }

  fileprivate static func path(_ url: URL) -> String { url.standardizedFileURL.path }
}
