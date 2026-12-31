import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct TerminalSessionTests {
  private let mac: TemporaryMac
  private let registry: Registry

  init() throws {
    mac = try TemporaryMac.withTwoInstances()
    registry = Adoption(found: mac.find(), registry: Registry()).registry
    try program("bin/claude")
  }

  private func program(_ path: String) throws {
    try mac.write(path, "#!/bin/sh")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: mac.path(path))
  }

  private func session(
    _ id: String, _ variables: [String: String] = [:], in registry: Registry? = nil
  ) throws -> TerminalSession {
    let registry = registry ?? self.registry
    let path = ["PATH": "/nowhere:\(mac.path("bin"))"]
    return try TerminalSession(
      registry.suitcase(id), in: registry, locations: mac.locations,
      environment: path.merging(variables) { $1 })
  }

  @Test func selectsTheFolderOfTheSuitcase() throws {
    let session = try session("personal")
    #expect(session.environment["CLAUDE_CONFIG_DIR"] == mac.path("home/.claude-personal"))
    #expect(session.program.path == mac.path("bin/claude"))
  }

  /// With the variable, Claude Code would not find the login of the default suitcase.
  @Test func setsNoFolderForTheDefaultSuitcase() throws {
    let session = try session("work", ["CLAUDE_CONFIG_DIR": mac.path("home/.claude-personal")])
    #expect(session.environment["CLAUDE_CONFIG_DIR"] == nil)
  }

  @Test func removesOnlyTheVariablesOfAnAccount() throws {
    let session = try session(
      "personal",
      [
        "ANTHROPIC_API_KEY": "x", "CLAUDE_CODE_OAUTH_TOKEN": "x", "CLAUDECODE": "1",
        "TERM": "xterm", "EDITOR": "vi",
      ])
    #expect(session.environment.keys.sorted() == ["CLAUDE_CONFIG_DIR", "EDITOR", "PATH", "TERM"])
  }

  @Test func findsAnInstallationOutsideThePath() throws {
    #expect(throws: Failure.self) { try session("personal", ["PATH": ""]) }
    // A folder is not a program.
    try mac.write("bin2/claude/file")
    try program("home/.local/bin/claude")
    let found = try session("personal", ["PATH": mac.path("bin2")])
    #expect(found.program.path == mac.path("home/.local/bin/claude"))
  }

  @Test func refusesASharedLogin() throws {
    try mac.link("home/.claude-personal/settings.json", to: "home/.claude/settings.json")
    try mac.write("home/.claude/settings.json", #"{"env": {"EDITOR": "vi"}}"#)
    _ = try session("personal")
    for name in [
      "ANTHROPIC_API_KEY", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD",
    ] {
      try mac.write("home/.claude/settings.json", #"{"env": {"\#(name)": "1"}}"#)
      #expect(throws: Failure.self) { try session("personal") }
    }
    // The key belongs to the default suitcase.
    _ = try session("work")
  }

  @Test func acceptsOnlyItsOwnFolderInTheSettings() throws {
    func select(_ path: String, in folder: String) throws {
      try mac.write(
        "home/\(folder)/settings.json", #"{"env": {"CLAUDE_CONFIG_DIR": "\#(path)"}}"#)
    }
    try select(mac.path("home/.claude-personal"), in: ".claude-personal")
    _ = try session("personal")
    for path in [mac.path("home/.claude"), "~/.claude-personal", mac.path("home/.claude-Personal")]
    {
      try select(path, in: ".claude-personal")
      #expect(throws: Failure.self) { try session("personal") }
    }
    // The variable would select a different login, even with the same folder.
    try select(mac.path("home/.claude"), in: ".claude")
    #expect(throws: Failure.self) { try session("work") }
  }

  @Test func startsTheDefaultSuitcaseBeforeItHasAFolder() throws {
    var registry = registry
    for index in registry.suitcases.indices { registry.suitcases[index].claude!.codeData = nil }
    #expect(try session("work", in: registry).environment["CLAUDE_CONFIG_DIR"] == nil)
    // Without a folder, this suitcase would use the data of the default one.
    #expect(throws: Failure.self) { try session("personal", in: registry) }
  }

  @Test func refusesAMissingFolder() throws {
    try FileManager.default.removeItem(atPath: mac.path("home/.claude-personal"))
    #expect(throws: Failure.self) { try session("personal") }
  }
}
