import Foundation

public struct Finding: Encodable, Equatable, Sendable {
  public enum Level: String, Encodable, Sendable {
    /// Something does not work, or does not follow a rule.
    case problem
    /// The user must choose a rule.
    case decision
    /// Useful to know. No action is necessary now.
    case notice
  }

  /// The subjects of the findings about the parts of a suitcase.
  public static let launcher = "Launcher"
  public static let launcherProgram = "Launcher program"
  /// The advice for a finding that `refresh` repairs.
  static let refreshAdvice = "Run `suitcase refresh`."
  static let appSubject = "App"
  static let desktopData = "Desktop data"
  static let codeData = "Code data"

  /// True if `refresh` can repair the missing launcher.
  public var isLostLauncher: Bool {
    subject == Self.launcher && advice == Self.refreshAdvice
  }

  public let level: Level
  /// The app that has the finding. Nil if it is not about one app.
  public internal(set) var app: AgentApp?
  public let subject: String
  public let message: String
  /// The subject with the name of the app, if the app is not Claude.
  public var title: String {
    app == .chatgpt ? "ChatGPT \(subject.prefix(1).lowercased() + subject.dropFirst())" : subject
  }
  /// What the user can do.
  public let advice: String?
  /// The changes that `doctor --fix` can make.
  public let repairs: [Repair]
  /// The differences that only the user can correct.
  public let manual: [String]

  init(
    _ level: Level, _ subject: String, _ message: String, advice: String? = nil,
    repairs: [Repair] = [], manual: [String] = []
  ) {
    self.level = level
    self.subject = subject
    self.message = message
    self.advice = advice
    self.repairs = repairs
    self.manual = manual
  }
}

public struct Diagnosis: Encodable, Equatable, Sendable {
  public let id: String
  public let label: String
  public struct AppState: Encodable, Equatable, Sendable {
    public let app: AgentApp
    public let isOpen: Bool
    /// A program that runs from the app copy while the app is closed. It blocks a removal.
    public let helper: String?

    init(app: AgentApp, isOpen: Bool, helper: String? = nil) {
      self.app = app
      self.isOpen = isOpen
      self.helper = helper
    }
  }

  public let apps: [AppState]
  /// True if at least one app is open.
  public let isOpen: Bool
  public let findings: [Finding]

  init(id: String, label: String, apps: [AppState], findings: [Finding]) {
    self.id = id
    self.label = label
    self.apps = apps
    isOpen = apps.contains(where: \.isOpen)
    self.findings = findings
  }

  /// For example, `["open"]`, or `["Claude open", "ChatGPT closed"]`.
  public var states: [String] {
    let isOnlyClaude = apps.map(\.app) == [.claude]
    return apps.map { state in
      let text =
        state.isOpen ? "open" : "closed" + (state.helper.map { " (\($0) runs)" } ?? "")
      return isOnlyClaude ? text : "\(state.app.name) \(text)"
    }
  }

  public var repairs: [Repair] { findings.flatMap(\.repairs) }

  /// For example, `["1 problem", "2 decisions"]`. The list is empty for a healthy suitcase.
  public var counts: [String] {
    [Finding.Level.problem, .decision].compactMap { level in
      let count = count(level)
      return count == 0 ? nil : "\(count) \(level.rawValue)\(count == 1 ? "" : "s")"
    }
  }

  public func count(_ level: Finding.Level) -> Int { findings.filter { $0.level == level }.count }
}
