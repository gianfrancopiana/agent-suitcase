import Foundation

/// A desktop app that a suitcase can hold, with the facts that differ between the apps.
public enum AgentApp: String, Codable, CaseIterable, Sendable {
  case claude, chatgpt

  /// The name of the app, and the start of the name of each launcher and copy.
  public var name: String { self == .claude ? "Claude" : "ChatGPT" }
  /// The command line agent that uses the same folder as the app.
  public var agentName: String { self == .claude ? "Claude Code" : "Codex" }
  /// The command that starts the agent in the terminal.
  public var command: String { self == .claude ? "claude" : "codex" }
  var maker: String { self == .claude ? "Anthropic" : "OpenAI" }

  public var bundleID: String {
    self == .claude ? "com.anthropic.claudefordesktop" : "com.openai.codex"
  }
  /// The start of each bundle ID that belongs to the maker.
  var makerID: String { self == .claude ? "com.anthropic." : "com.openai." }
  var teamID: String { self == .claude ? "Q6L2SF6YDW" : "2DC432GLL2" }

  /// What is at the usual path of the app.
  public enum Presence: Sendable {
    case installed, missing
    /// Another app has the same name. OpenAI has an older ChatGPT app without Codex, and that app
    /// cannot open a second instance.
    case different
  }

  public func presence(at app: URL) -> Presence {
    if LaunchPlan.info(of: app)["CFBundleIdentifier"] as? String == bundleID { return .installed }
    return FileManager.default.fileExists(atPath: app.path) ? .different : .missing
  }

  /// The data folder that the app selects without a flag.
  var desktopFolder: String { self == .claude ? "Claude" : "Codex" }
  /// The folder that the agent selects without a variable.
  var codeFolder: String { ".\(command)" }
  /// The variable that selects a different folder for the agent.
  var codeVariable: String { self == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME" }

  /// The variables that open the app with the data of one suitcase. The app also needs `DataFlag`.
  func environment(desktopData: String, codeData: String) -> [String: String] {
    switch self {
    case .claude: [codeVariable: codeData]
    case .chatgpt:
      [
        codeVariable: codeData,
        // Without this variable, the app gives control to the instance that is already open.
        "CODEX_ELECTRON_USER_DATA_PATH": desktopData,
        // An update of the copy would start it with the default data. The launcher updates it.
        "CODEX_SPARKLE_ENABLED": "false",
      ]
    }
  }

  /// One of these items is in the data folder after the first start of the app.
  var desktopItems: [String] {
    self == .claude ? ["Local Storage", "claude_desktop_config.json"] : ["Local Storage"]
  }
  static let codexLoginFile = "auth.json"
  /// Other tools also use names such as `settings.json`. Only the agent writes these files.
  var codeItems: [String] {
    self == .claude ? [".claude.json"] : ["installation_id", Self.codexLoginFile]
  }

  func isDesktopData(_ folder: URL) -> Bool { Self.has(desktopItems, in: folder) }

  /// A suitcase that never started has empty folders.
  func isEmptyOrData(_ folder: URL) -> Bool {
    (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true
      || Self.has(folder.lastPathComponent.hasPrefix(".") ? codeItems : desktopItems, in: folder)
  }

  private static func has(_ names: [String], in folder: URL) -> Bool {
    names.contains { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
  }
}
