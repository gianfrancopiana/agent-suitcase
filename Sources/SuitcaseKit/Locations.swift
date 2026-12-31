import Foundation

/// The folders that the tool uses. Tests replace them with temporary folders.
public struct Locations: Sendable {
  public let home: URL
  public let applications: URL
  public let configHome: URL

  public init(home: URL, applications: URL, configHome: URL? = nil) {
    self.home = home
    self.applications = applications
    self.configHome = configHome ?? home.appending(path: ".config")
  }

  public static func current(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> Locations {
    // The XDG specification says to ignore a relative path.
    func folder(_ name: String) -> URL? {
      guard let path = environment[name], path.hasPrefix("/") else { return nil }
      return URL(filePath: path, directoryHint: .isDirectory)
    }
    return Locations(
      home: folder("HOME") ?? FileManager.default.homeDirectoryForCurrentUser,
      applications: URL(filePath: "/Applications", directoryHint: .isDirectory),
      configHome: folder("XDG_CONFIG_HOME"))
  }

  /// The app that each instance without its own copy uses.
  public func original(_ app: AgentApp) -> URL { applications.appending(path: "\(app.name).app") }
  public var userApplications: URL { home.appending(path: "Applications") }
  func launcher(_ app: AgentApp, _ label: String) -> URL {
    userApplications.appending(path: "\(app.name) \(label).app")
  }
  public var applicationSupport: URL { home.appending(path: "Library/Application Support") }
  /// The folder that the app uses without a flag.
  func defaultDesktopData(_ app: AgentApp) -> URL {
    applicationSupport.appending(path: app.desktopFolder)
  }
  /// The folder that the agent uses without a variable.
  func defaultCodeData(_ app: AgentApp) -> URL { home.appending(path: app.codeFolder) }
  /// The app copies that `suitcase add` makes.
  func appCopies(_ app: AgentApp) -> URL {
    applicationSupport.appending(path: "\(app.name) Profiles")
  }
  public var registry: URL { configHome.appending(path: "agentsuitcase/profiles.json") }
  public var backups: URL { configHome.appending(path: "agentsuitcase/backups") }

  /// Codex reads the `skills` folder in this folder, in addition to its own.
  var codexSkills: URL { home.appending(path: ".agents") }
  var skills: URL { configHome.appending(path: "agentsuitcase/skills") }

  /// A folder for the items that one command replaces.
  public func newBackup() -> URL {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
    return backups.appending(path: formatter.string(from: Date()))
  }

  /// Replaces the home folder with `~` for display.
  public func display(_ path: String) -> String {
    let root = home.path
    return path == root || path.hasPrefix(root + "/") ? "~" + path.dropFirst(root.count) : path
  }
}
