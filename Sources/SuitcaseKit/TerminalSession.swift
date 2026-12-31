import Foundation

/// Runs Claude Code or Codex in the terminal with the folder of one suitcase.
public struct TerminalSession {
  let program: URL
  let environment: [String: String]

  /// Without `app`, uses the only app in the suitcase.
  public init(
    _ suitcase: Suitcase, app: AgentApp? = nil, in registry: Registry, locations: Locations,
    probe: SystemProbe = .live,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws {
    let instances = try suitcase.instances(app)
    guard let instance = instances.first, instances.count == 1 else {
      throw Failure(
        "\(suitcase.label) has Claude Code and Codex. Add `claude` or `codex` after the suitcase.")
    }
    let kind = instance.kind
    let standard = locations.defaultCodeData(kind).path
    if let path = instance.codeData,
      FileManager.default.existingFolder(URL(filePath: path)) == nil,
      !instance.isUnusedDefault(locations)
    {
      // The agent would create a missing folder. That would hide a disconnected disk.
      throw Failure("\(path) does not exist. Run `suitcase doctor`.")
    }
    // A default instance without a registered folder uses the standard one.
    guard let path = instance.codeData ?? (instance.isDefault ? standard : nil) else {
      throw Failure("\(suitcase.label) has no folder for \(kind.agentName). Run `suitcase doctor`.")
    }
    if instance.sharesCodeData(locations) {
      throw Failure(
        "\(suitcase.label) uses the default folder of Claude Code. In the terminal, that folder also has the login of the default account. To use it, run `claude`."
      )
    }
    let folder = URL(filePath: path)
    // Nil for the standard folder. Claude Code uses a different login and state file if the
    // variable is set, even to that folder.
    let usesStandard = instance.isDefault && PathWalk.isSame(folder.path, standard)
    let variable = usesStandard ? nil : folder.path
    if kind == .claude {
      let setup = ClaudeSetup(folder: folder, isDefault: instance.isDefault)
      // The name of the Keychain entry comes from the exact text of the path.
      if let configured = setup.configuredPath, configured != variable {
        throw Failure(
          "The settings of \(suitcase.label) select the folder \(configured). Remove `CLAUDE_CONFIG_DIR` from its `settings.json`."
        )
      }
      if !instance.isDefault { try Self.refuseSharedLogin(suitcase, setup, in: registry) }
    }
    try registry.refuseBorrowedLogin(instance, of: suitcase, locations)
    let search = environment["PATH"] ?? ""
    guard let program = Self.program(instance, locations, probe, path: search) else {
      throw Failure(
        "The tool cannot find the `\(kind.command)` command. Install \(kind.agentName), then try again."
      )
    }
    self.program = program

    // These variables can select a different account or folder.
    var environment = environment.filter { !AccountVariables.contains($0.key, for: kind) }
    environment[kind.codeVariable] = variable
    self.environment = environment
  }

  /// Stops if another suitcase uses the same `settings.json` and the file selects an account.
  /// Claude Code can use such a key without a question. The default suitcase owns its file.
  private static func refuseSharedLogin(
    _ suitcase: Suitcase, _ setup: ClaudeSetup, in registry: Registry
  ) throws {
    let file = setup.settingsFile
    let names = ClaudeSetup.accountSettings(in: file)
    guard !names.isEmpty,
      let owner = registry.suitcases.first(where: {
        $0.id != suitcase.id
          && $0.claude?.setup.map { PathWalk.isSame($0.settingsFile.path, file.path) } == true
      })
    else { return }
    throw Failure(
      "\(suitcase.label) and \(owner.label) share a `settings.json` that contains \(ClaudeSetup.accountSettingKinds): \(names.joined(separator: ", ")). Run `suitcase doctor`."
    )
  }

  /// Finds the command as the shell does, then in the places that the installers use.
  private static func program(
    _ instance: Instance, _ locations: Locations, _ probe: SystemProbe, path: String
  ) -> URL? {
    let app = instance.kind
    func find(in folders: [URL]) -> URL? {
      folders.map { $0.appending(path: app.command) }.first {
        FileManager.default.isExecutableFile(atPath: $0.path)
          && FileManager.default.existingFolder($0) == nil
      }
    }
    let folders = path.split(separator: ":").map { URL(filePath: String($0)) }
    if let program = find(in: folders) { return program }
    if app == .claude {
      return find(in: [".local/bin", ".claude/local"].map { locations.home.appending(path: $0) })
    }
    // The ChatGPT app contains Codex.
    let apps =
      [locations.original(app)] + [instance.app].compactMap(\.self).map { URL(filePath: $0) }
    return apps.lazy.filter { probe.isSigned($0, app) }
      .compactMap { find(in: [$0.appending(path: "Contents/Resources/codex-cli/bin")]) }.first
  }

  /// Replaces this process with the agent, so that keys, signals, and the exit code stay correct.
  public func start(_ arguments: [String]) throws -> Never {
    let values = environment.map { "\($0.key)=\($0.value)" }
    var argv = ([program.path] + arguments).map { strdup($0) } + [nil]
    var envp = values.map { strdup($0) } + [nil]
    execve(program.path, &argv, &envp)
    // The call returns only if it fails.
    throw Failure("macOS could not start \(program.path): \(String(cString: strerror(errno))).")
  }
}
