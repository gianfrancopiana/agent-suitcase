import Foundation

/// One part of the Claude Code setup that two instances can share or keep separate.
public enum SetupItem: Hashable, Sendable {
  case folder(String)
  case file(String)
  case plugins
  case mcpServers

  public static let all: [SetupItem] =
    ["CLAUDE.md", "settings.json", "keybindings.json"].map(file)
    + ["skills", "commands", "agents", "hooks", "output-styles", "rules"].map(folder)
    + [.plugins, .mcpServers]

  public static func named(_ name: String) -> SetupItem? {
    all.first { $0.name.lowercased() == name.lowercased() }
  }

  public var name: String {
    switch self {
    case .folder(let name), .file(let name): name
    case .plugins: "plugins"
    case .mcpServers: "mcp-servers"
    }
  }

  /// Claude stores plugins and MCP servers with other state. A link cannot share them.
  public var canLink: Bool {
    switch self {
    case .folder, .file: true
    case .plugins, .mcpServers: false
    }
  }
}

/// The Claude Code files of one instance. It only reads.
struct ClaudeSetup: Sendable {
  /// Claude manages this folder separately for each account.
  static let managedByClaude: Set<String> = ["synced"]

  let folder: URL
  /// The default instance keeps this file in the home folder, next to `.claude`.
  let stateFile: URL

  init(folder: URL, isDefault: Bool) {
    self.folder = folder
    stateFile = (isDefault ? folder.deletingLastPathComponent() : folder)
      .appending(path: ".claude.json")
  }

  var settingsFile: URL { folder.appending(path: "settings.json") }
  private var pluginsFile: URL { folder.appending(path: "plugins/installed_plugins.json") }

  var account: String? {
    (Self.json(stateFile)?["oauthAccount"] as? [String: Any])?["accountUuid"] as? String
  }

  /// Claude Code writes one file for each session. The file name is the process ID.
  /// Throws if the tool cannot read the list, because a session can then be open.
  func hasOpenSession() throws -> Bool {
    let sessions = folder.appending(path: "sessions")
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: sessions.path)
    } catch CocoaError.fileReadNoSuchFile {
      return false
    }
    return names.contains {
      guard let id = pid_t(($0 as NSString).deletingPathExtension), id > 0,
        kill(id, 0) == 0 || errno == EPERM
      else { return false }
      return !Self.isReused(id, for: sessions.appending(path: $0))
    }
  }

  /// True if the process started after the last change of the session file. Then the session
  /// stopped without removing its file, and macOS gave the ID to a different process.
  private static func isReused(_ id: pid_t, for file: URL) -> Bool {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, id]
    guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0,
      let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
      let changed = attributes[.modificationDate] as? Date
    else { return false }
    let start = TimeInterval(info.kp_proc.p_un.__p_starttime.tv_sec)
    // macOS can correct the clock, so a small difference proves nothing.
    return start > changed.timeIntervalSince1970 + 60
  }

  /// The folder with all projects, the folder of each project and of its memory, and the memory
  /// folder from the settings.
  var chatFolders: Set<PathWalk.Identity> {
    let items = chatItems { FileManager.default.existingFolder($0) != nil }
    return Set(items.compactMap { PathWalk($0).end })
  }

  private func chatItems(where isProject: (URL) -> Bool = { _ in true }) -> [URL] {
    let all = folder.appending(path: "projects")
    let projects = FileManager.default.visibleContents(of: all).filter(isProject)
    return [all] + projects + projects.flatMap(Self.memoryItems) + [memoryFolder].compactMap(\.self)
  }

  /// The memory folder of a project, and each file in it. One file can also be a link.
  private static func memoryItems(of project: URL) -> [URL] {
    let memory = project.appending(path: "memory")
    return [memory] + FileManager.default.visibleContents(of: memory)
  }

  /// The chat and memory folders that a link puts outside the folder of this setup.
  var externalChats: [String] {
    let root = PathWalk(folder)
    let places = chatItems().map { PathWalk($0) }.filter { $0.end != nil }.map(\.realPath)
    let outside = Set(places.filter { !PathWalk(URL(filePath: $0)).passes(through: root) })
    // Leave out an item if its folder is already in the list.
    return outside.filter { path in !outside.contains { path.hasPrefix($0 + "/") } }.sorted()
  }

  /// The Claude Code folder that the settings select in place of this one.
  var configuredFolder: URL? {
    configuredPath.map { URL(filePath: ($0 as NSString).expandingTildeInPath) }
  }

  /// The same folder as the user wrote it. Claude Code does not replace `~`.
  var configuredPath: String? {
    let settings = Self.json(settingsFile)
    return (settings?["env"] as? [String: Any])?["CLAUDE_CONFIG_DIR"] as? String
  }

  /// The memory folder that the user selected in the settings.
  var memoryFolder: URL? {
    let settings = Self.json(settingsFile)
    return (settings?[Self.memorySetting] as? String).map {
      URL(filePath: ($0 as NSString).expandingTildeInPath)
    }
  }

  private static let memorySetting = "autoMemoryDirectory"

  /// What `accountSettings` finds, for a message.
  static let accountSettingKinds = "a login, a provider, a secret, or a memory folder"

  /// The names of the settings that select one of these. Never returns a value.
  static func accountSettings(in file: URL) -> [String] {
    guard file.lastPathComponent == "settings.json", let settings = json(file) else { return [] }
    // Claude Code and its providers have many such settings, and they add new ones.
    // The end of the name shows the purpose. `MAX_THINKING_TOKENS`, for example, is not a secret.
    let endings = [
      "KEY", "KEY_ID", "TOKEN", "SECRET", "PASSWORD", "PROFILE", "CREDENTIALS", "HEADERS",
      "AUTHORIZATION", "COOKIE", "CONFIG_DIR", "HELPER", "AUTHREFRESH", "CREDENTIALEXPORT",
      memorySetting.uppercased(),
      // These select a provider, which has its own login.
      "BASE_URL", "USE_BEDROCK", "USE_VERTEX", "USE_FOUNDRY", "USE_MANTLE", "USE_ANTHROPIC_AWS",
      "USE_ANTHROPIC_GOOGLE_CLOUD",
    ]
    func names(in value: Any, path: [String]) -> [String] {
      if let list = value as? [Any] { return list.flatMap { names(in: $0, path: path) } }
      return (value as? [String: Any] ?? [:]).flatMap { name, value -> [String] in
        let path = path + [name]
        let words = name.uppercased().split(separator: "_").map(String.init)
        return endings.contains { name.uppercased().hasSuffix($0) } || words.contains("TOKEN")
          ? [path.joined(separator: ".")] : names(in: value, path: path)
      }
    }
    return Set(names(in: settings, path: [])).sorted()
  }

  /// The links to chats or memory that lead nowhere. The disk is possibly not connected.
  var brokenChatLinks: [URL] { chatItems().filter { Target($0).isBroken } }

  /// The file in which Claude stores the plugins or the MCP servers.
  func stateFile(of item: SetupItem) -> URL? {
    switch item {
    case .plugins: pluginsFile
    case .mcpServers: stateFile
    case .file, .folder: nil
    }
  }

  var damagedFiles: [URL] {
    let settings = ["settings.json", "keybindings.json"].map { folder.appending(path: $0) }
    // `Doctor` reports a broken link to a settings file with the other shared items.
    let files =
      [stateFile, pluginsFile].filter { Target($0) != .absent }
      + settings.filter { FileManager.default.fileExists(atPath: $0.path) }
    return files.filter { Self.json($0) == nil }
  }

  /// An unreadable folder must not look like an empty folder.
  func canRead(_ item: SetupItem) -> Bool {
    guard case .folder(let name) = item else { return true }
    let path = folder.appending(path: name)
    return Target(path) == .absent
      || (try? FileManager.default.contentsOfDirectory(atPath: path.path)) != nil
  }

  /// Finds an entry as the disk does. Most Mac disks ignore the case of a name.
  func path(of name: String, in item: SetupItem) -> URL? {
    guard case .folder(let folderName) = item else { return paths(of: item)[name] }
    let path = folder.appending(path: "\(folderName)/\(name)")
    return Target(path) == .absent ? nil : path
  }

  /// The names of the entries that are broken links.
  func brokenNames(of item: SetupItem) -> [String] {
    paths(of: item).filter { Target($0.value).isBroken }.keys.sorted()
  }

  /// The paths of an item, by name. A single file has one path.
  func paths(of item: SetupItem) -> [String: URL] {
    switch item {
    case .file(let name):
      let file = folder.appending(path: name)
      return Target(file) == .absent ? [:] : [name: file]
    case .folder(let name):
      let entries = FileManager.default.visibleContents(of: folder.appending(path: name))
        .filter { !Self.managedByClaude.contains($0.lastPathComponent) }
      return Dictionary(uniqueKeysWithValues: entries.map { ($0.lastPathComponent, $0) })
    case .plugins, .mcpServers:
      return [:]
    }
  }

  /// The names of the plugins or MCP servers.
  func names(of item: SetupItem) -> Set<String> {
    func keys(_ value: Any?) -> [String] { (value as? [String: Any] ?? [:]).keys.sorted() }
    switch item {
    case .plugins: return Set(keys(Self.json(pluginsFile)?["plugins"]))
    case .mcpServers:
      let state = Self.json(stateFile)
      let projects = state?["projects"] as? [String: [String: Any]] ?? [:]
      // `claude mcp add` stores a server for one project, unless the user selects another scope.
      let local = projects.flatMap { path, project in
        keys(project["mcpServers"]).map {
          "\($0) (in \((path as NSString).abbreviatingWithTildeInPath))"
        }
      }
      return Set(keys(state?["mcpServers"]) + local)
    case .file, .folder: return []
    }
  }

  static func json(_ file: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
}

/// The result of following a path to its end.
enum Target: Equatable {
  case absent
  /// Holds the path of the link itself. Thus, two broken links are never equal.
  case broken(String)
  case file(String)

  init(_ url: URL) {
    let files = FileManager.default
    if files.fileExists(atPath: url.path) {
      self = .file(url.resolvingSymlinksInPath().path)
    } else if files.isLink(url) {
      self = .broken(url.path)
    } else {
      self = .absent
    }
  }

  var isBroken: Bool { if case .broken = self { true } else { false } }

  /// False if a disk is possibly not connected, or if macOS denies access. The file can still exist.
  static func isConfirmedMissing(_ link: URL) -> Bool {
    let walk = PathWalk(link)
    return walk.error == ENOENT && !walk.visited.contains { $0.hasPrefix("/Volumes/") }
  }
}
