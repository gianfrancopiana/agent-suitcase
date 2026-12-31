import Foundation

/// One account, or one role such as work. The ID never changes. The user can change the label.
/// A suitcase holds at least one instance, and not more than one of each app.
public struct Suitcase: Codable, Equatable, Sendable {
  public let id: String
  public var label: String
  public var claude: Instance?
  public var chatgpt: Instance?

  public init(id: String, label: String, claude: Instance? = nil, chatgpt: Instance? = nil) {
    self.id = id
    self.label = label
    self.claude = claude
    self.chatgpt = chatgpt
  }

  init(id: String, label: String, _ instance: Instance) {
    self.init(id: id, label: label)
    self[instance.kind] = instance
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    id = try values.decode(String.self, forKey: .id)
    label = try values.decode(String.self, forKey: .label)
    claude = try values.decodeIfPresent(Instance.self, forKey: .claude)
    chatgpt = try values.decodeIfPresent(Instance.self, forKey: .chatgpt)
    // The key in the file already names the app.
    chatgpt?.kind = .chatgpt
    if claude == nil && chatgpt == nil {
      throw DecodingError.dataCorruptedError(
        forKey: .claude, in: values, debugDescription: "The suitcase \(id) has no app.")
    }
  }

  public subscript(app: AgentApp) -> Instance? {
    get { app == .claude ? claude : chatgpt }
    set { if app == .claude { claude = newValue } else { chatgpt = newValue } }
  }

  public var instances: [Instance] { AgentApp.allCases.compactMap { self[$0] } }
  public var isDefault: Bool { instances.contains(where: \.isDefault) }
}

/// One desktop app with its own data, and the command line agent that uses the same data.
public struct Instance: Codable, Equatable, Sendable {
  public internal(set) var kind = AgentApp.claude
  /// The default instance uses the folders that the app selects without a launcher.
  public var isDefault: Bool
  public var app: String?
  public var launcher: String?
  public var desktopData: String
  public var codeData: String?
  /// The rule for each item, compared with the default instance. ChatGPT has no rules.
  public var sharing: [String: SharingRule]

  /// The name in Finder, Spotlight, and Raycast. The tool never renames an original app.
  public var appName: String {
    guard !isDefault, let path = launcher ?? app else { return kind.name }
    return URL(filePath: path).deletingPathExtension().lastPathComponent
  }

  /// The app that the Dock needs. The Dock shows a launcher and the app that it opens as two icons.
  /// The original app opens the correct data without its launcher, so it needs only one.
  /// Nil if there is no launcher, because the user already has the original app.
  public var dockApp: String? { launcher.map { isDefault ? app ?? $0 : $0 } }

  /// If nobody opened this app yet, so that it has no login. An app makes its data at its first
  /// start.
  public var isUnopened: Bool {
    // A new app always has the empty folder. If the folder is missing, that is a problem to show.
    guard !isDefault,
      let names = try? FileManager.default.contentsOfDirectory(atPath: desktopData)
    else { return false }
    return names.allSatisfy { $0 == ".DS_Store" }
  }

  private enum CodingKeys: String, CodingKey {
    case isDefault, app, launcher, desktopData, codeData, sharing
  }

  public init(
    _ kind: AgentApp = .claude, isDefault: Bool, app: String?, launcher: String?,
    desktopData: String, codeData: String?,
    sharing: [String: SharingRule] = [:]
  ) {
    self.kind = kind
    self.isDefault = isDefault
    self.app = app
    self.launcher = launcher
    self.desktopData = desktopData
    self.codeData = codeData
    self.sharing = sharing
  }

  /// The setup of Claude Code. Codex has a different one, which the tool does not compare.
  var setup: ClaudeSetup? {
    guard kind == .claude else { return nil }
    return codeData.map { ClaudeSetup(folder: URL(filePath: $0), isDefault: isDefault) }
  }

  /// The setup, or nil if its folder does not exist.
  var existingSetup: ClaudeSetup? {
    setup.flatMap { FileManager.default.existingFolder($0.folder) == nil ? nil : $0 }
  }

  /// The file with the login of Codex. The tool compares its path, but never reads it.
  var codexLogin: String? {
    kind == .chatgpt ? codeData.map { "\($0)/\(AgentApp.codexLoginFile)" } : nil
  }

  /// True if Codex would use the login of the other instance. Compares only the paths. Claude keeps
  /// its login in the Keychain, so it has no such file.
  func borrowsLogin(of other: Instance) -> Bool {
    // The same desktop folder shows the same instance, for example its record after a removal.
    guard kind == .chatgpt, other.kind == .chatgpt, desktopData != other.desktopData
    else { return false }
    let files = FileManager.default
    // If the folders are the same, the files in them are also the same.
    for path in [\Instance.codeData, \Instance.codexLogin] {
      guard let mine = self[keyPath: path], let theirs = other[keyPath: path],
        PathWalk.isSame(mine, theirs)
      else { continue }
      if files.isLink(URL(filePath: mine)) { return true }
      return !files.isLink(URL(filePath: theirs)) && !isDefault
    }
    return false
  }

  /// True if the agent did not start yet, so its default folder does not exist.
  func isUnusedDefault(_ locations: Locations) -> Bool {
    let folder = locations.defaultCodeData(kind)
    guard isDefault, codeData ?? folder.path == folder.path, Target(folder) == .absent
    else { return false }
    // Claude Code also keeps a file next to its folder. If it is there, the folder disappeared.
    return kind == .chatgpt
      || Target(ClaudeSetup(folder: folder, isDefault: true).stateFile) == .absent
  }

  /// True if the app is a copy for this instance only. The copy can be missing.
  func hasAppCopy(_ locations: Locations) -> Bool {
    !isDefault && app?.hasPrefix(locations.applicationSupport.path + "/") == true
  }

  /// The place of a launcher that does not exist, if the tool can make it again.
  func lostLauncher(_ label: String, _ locations: Locations) -> URL? {
    guard hasAppCopy(locations), codeData != nil else { return nil }
    // A broken link is still in the way of a new launcher.
    func isFree(_ place: URL) -> Bool {
      Target(place) == .absent && Target.isConfirmedMissing(place)
    }
    let usual = locations.launcher(kind, label)
    guard let launcher else { return isFree(usual) ? usual : nil }
    let old = URL(filePath: launcher)
    guard isFree(old) else { return nil }
    // A rename does not change the path of a launcher that does not exist.
    let current = old.deletingLastPathComponent().appending(path: usual.lastPathComponent)
    return isFree(current) ? current : old
  }

  /// True if the registry has a launcher that does not exist, but the app opens without it.
  var hasStaleLauncherEntry: Bool {
    guard isDefault, let app, FileManager.default.fileExists(atPath: app), let launcher
    else { return false }
    return Target.isConfirmedMissing(URL(filePath: launcher))
  }

  /// True if this command line is the app itself with the data of this instance, and not a helper.
  func isMainProcess(_ command: String) -> Bool {
    guard let app, command.hasPrefix(app + "/Contents/MacOS/") else { return false }
    return DataFlag.selects(desktopData, in: command)
      || isDefault && !DataFlag.isPresent(in: command)
  }

  /// True if Claude Code uses its default folder here, as it does without a launcher of this tool.
  /// The default instance uses the same folder. A link to it does not count, because Claude Code
  /// selects the login by the text of the path.
  public func sharesCodeData(_ locations: Locations) -> Bool {
    kind == .claude && !isDefault
      && codeData.map { URL(filePath: $0).standardizedFileURL.path }
        == locations.defaultCodeData(.claude).standardizedFileURL.path
  }

  public var dataFolders: [String] { [desktopData, codeData].compactMap(\.self) }

  /// True if this is one of the data folders, or the folder that the settings select. The folder
  /// can be missing for a time, and most Mac disks ignore the case of a name.
  func owns(_ folder: URL) -> Bool {
    (dataFolders + [setup?.configuredFolder?.path].compactMap(\.self)).contains {
      $0.lowercased() == folder.path.lowercased() || PathWalk.isSame($0, folder.path)
    }
  }

  public func items(_ rule: SharingRule) -> [String] {
    sharing.filter { $0.value == rule }.keys.sorted()
  }
}

public enum SharingRule: String, Codable, Sendable {
  /// Each entry of the default instance is linked here. This instance can have more entries.
  case shared
  /// The user wants a different version in each instance.
  case separate
  /// The instances differ, or one holds a copy. The user has not chosen a rule.
  case undecided
}
