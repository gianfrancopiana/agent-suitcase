import Foundation

/// The variables that a shell or an agent gives to the programs that it starts.
enum AccountVariables {
  /// Tools that Claude Code starts can need the key of a different service. Thus, only Codex loses
  /// the variables of OpenAI.
  static func contains(_ name: String, for app: AgentApp) -> Bool {
    (["ANTHROPIC", "CLAUDE", "CODEX"] + (app == .chatgpt ? ["OPENAI"] : [])).contains {
      name.hasPrefix($0)
    }
  }

  /// An app that opens from here gets the variables of this program. They can hold the login or
  /// the folder of another account. `CLAUDECODE` also tells Claude that it runs in a session.
  static func clear() {
    for name in ProcessInfo.processInfo.environment.keys where contains(name, for: .chatgpt) {
      unsetenv(name)
    }
  }
}
