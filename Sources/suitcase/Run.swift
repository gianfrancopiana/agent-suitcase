import ArgumentParser
import SuitcaseKit

struct Run: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Run Claude Code or Codex in the terminal with a suitcase.",
    discussion: """
      Without this command, `claude` and `codex` use their default folders, unless you set \
      CLAUDE_CONFIG_DIR or CODEX_HOME. The agent gets the memory, skills, and settings of the \
      suitcase that you name. The app can stay open. If the suitcase has both agents, put \
      `claude` or `codex` after its name.

      Claude Code does not use the login of the Claude app. The first time, sign in with the \
      account of the suitcase. Each suitcase keeps its own login, except a Claude Console login \
      without an API key. All suitcases share that one. Codex uses the login of the ChatGPT app.

      The command removes the variables that start with ANTHROPIC, CLAUDE, or CODEX, because they \
      can select a different account. For Codex, it also removes those that start with OPENAI.

      EXAMPLES
        suitcase run personal
        suitcase run personal --continue
        suitcase run personal claude -p "Explain this project"
        suitcase run personal codex
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @Argument(
    parsing: .captureForPassthrough,
    help: "`claude` or `codex`, then the arguments for it.")
  var arguments: [String] = []

  func run() throws {
    let locations = Locations.current()
    let registry = try loadSuitcases(locations)
    // `protect` puts `--` before the arguments. The agent must not get it.
    var passed = arguments.dropFirst()
    let app = AgentApp.allCases.first { $0.command == passed.first }
    if app != nil { passed.removeFirst() }
    try TerminalSession(registry.suitcase(suitcase), app: app, in: registry, locations: locations)
      .start(Array(passed))
  }

  /// The parser refuses a value that starts with `---`, such as the text of a skill. After `--`, it
  /// accepts each value.
  static func protect(_ arguments: [String]) -> [String] {
    guard arguments.first == "run" else { return arguments }
    var rest = Array(arguments.dropFirst())
    // The user can also write `--` before the suitcase.
    if rest.first == "--" { rest.removeFirst() }
    guard rest.count > 1, let suitcase = rest.first, !suitcase.hasPrefix("-") else {
      return arguments
    }
    return ["run", suitcase, "--"] + rest.dropFirst()
  }
}
