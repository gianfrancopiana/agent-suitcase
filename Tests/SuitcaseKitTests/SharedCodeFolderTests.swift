import AppKit
import Testing

@testable import SuitcaseKit

/// A Mac with the launchers of another tool. The Work app has its own desktop data, but its Claude Code
/// uses the default folder.
@Suite struct SharedCodeFolderTests {
  private let mac: TemporaryMac
  private let support = "home/Library/Application Support"
  private let copy =
    "home/Library/Application Support/Claude Profile Launchers/Claude Work.app"

  init() throws {
    mac = try TemporaryMac()
    let claude = AgentApp.claude.bundleID
    try mac.app("Applications/Claude.app", id: claude, version: "2.0")
    try mac.app(copy, id: claude, version: "1.0")
    for (name, id) in [("Personal", "original"), ("Work", "second")] {
      try mac.app(
        "home/Applications/Claude \(name).app", id: "local.claudeprofiles.\(id)",
        program: "--user-data-dir=")
    }
    try mac.desktopData("Claude")
    try mac.desktopData("Claude-Work")
    try mac.write("home/.claude/CLAUDE.md", "rules")
    try mac.write("program/suitcase", "--user-data-dir=")
    for id in ["one", "two", "three"] { try conversation(id, in: ".claude") }
  }

  /// Adds a conversation to the list of the Work app, and its messages to a folder.
  private func conversation(_ id: String, in folder: String?) throws {
    try mac.write(
      "\(support)/Claude-Work/claude-code-sessions/a/b/local_\(id).json",
      #"{"cliSessionId": "\#(id)"}"#)
    if let folder { try mac.write("home/\(folder)/projects/-app/\(id).jsonl", "{}") }
  }

  private func probe(_ commands: [String] = []) -> SystemProbe {
    SystemProbe(commandLines: { commands }, isSigned: { _, _ in true })
  }
  private var actions: SystemActions {
    let trash = mac.root.appending(path: "trash")
    return SystemActions(
      discard: { item in
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let result = trash.appending(path: UUID().uuidString)
        try FileManager.default.moveItem(at: item, to: result)
        return result
      }, open: { _, _ in true }, sign: { _ in }, register: { _ in }, load: { _, _ in true })
  }
  private func editor(_ commands: [String] = []) -> Editor {
    Editor(locations: mac.locations, probe: probe(commands), actions: actions)
  }
  private var creator: Creator {
    Creator(
      locations: mac.locations, program: mac.root.appending(path: "program/suitcase"),
      probe: probe(), actions: actions)
  }
  private func registry() throws -> Registry { try Registry.load(from: mac.locations.registry) }
  private func adopt() throws {
    try Adoption(found: mac.find(), registry: registry()).save(to: mac.locations.registry)
  }
  private func diagnosis(_ id: String, _ commands: [String] = []) throws -> Diagnosis {
    try #require(
      try Doctor(registry: registry(), locations: mac.locations, probe: probe(commands)).examine()
        .first { $0.id == id })
  }
  private func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: mac.path(path))
  }

  // MARK: - Adopt

  @Test func adoptFindsTheLauncherAndTheDefaultFolder() throws {
    try adopt()
    let work = try registry().suitcase("work")
    #expect(work.claude?.launcher == mac.path("home/Applications/Claude Work.app"))
    #expect(work.claude?.app == mac.path(copy))
    #expect(work.claude?.codeData == mac.path("home/.claude"))
    #expect(work.claude?.sharing.isEmpty == true)
    // The launcher of the original app would be a second icon in the Dock.
    let personal = try registry().suitcase("personal")
    #expect(personal.isDefault)
    #expect(personal.claude?.dockApp == mac.path("Applications/Claude.app"))
    #expect(work.claude?.dockApp == work.claude?.launcher)
    #expect(try diagnosis("work").counts == [] && diagnosis("personal").counts == [])
    #expect(try diagnosis("work").findings.contains { $0.message.hasPrefix("Personal uses the same") })
  }

  @Test func conversationsHavePriorityOverTheNameOfAFolder() throws {
    try mac.write("home/.claude-work/.claude.json", "{}")
    #expect(mac.find().last?.instance.codeData == mac.path("home/.claude"))
    for id in ["four", "five", "six", "seven"] { try conversation(id, in: ".claude-work") }
    #expect(mac.find().last?.instance.codeData == mac.path("home/.claude-work"))
  }

  @Test func doesNotGuessIfTheLauncherSelectsAFolder() throws {
    try FileManager.default.removeItem(atPath: mac.path("home/.claude/projects"))
    #expect(mac.find().last?.instance.codeData == mac.path("home/.claude"))
    try mac.app(
      "home/Applications/Claude Work.app", id: "local.claudeprofiles.second",
      program: "--user-data-dir= CLAUDE_CONFIG_DIR=")
    #expect(mac.find().last?.instance.codeData == nil)
  }

  /// Version 0.1.1 saved no launcher and no folder for such an app.
  @Test func completesTheRegistryOfAnEarlierVersion() throws {
    try adopt()
    let complete = try registry()
    try Registry.update(mac.locations.registry) {
      $0.suitcases[1].claude?.launcher = nil
      $0.suitcases[1].claude?.codeData = nil
    }
    let upkeep = Upkeep(
      locations: mac.locations, program: mac.root.appending(path: "program/suitcase"),
      probe: probe(), actions: actions)
    let originals = upkeep.originals(try registry())
    #expect(upkeep.due([], watch: .on, originals: originals) == [.paths])
    try upkeep.perform(.paths)
    #expect(try registry() == complete)
  }

  // MARK: - Remove and add

  @Test func keepsTheConversationsAfterRemoveAndAdd() throws {
    try adopt()
    _ = try editor().remove("work", deleteData: false)
    let preview = try creator.add("Work", shared: ["CLAUDE.md"], reuseData: true, dryRun: true)
    #expect(preview.changes.contains { $0.contains("conversations of Work are there") })
    #expect(!preview.changes.contains { $0.contains(".claude-work") })

    let result = try creator.add("Work", shared: ["CLAUDE.md"], reuseData: true)
    #expect(result.warnings.isEmpty)
    let work = try #require(result.suitcase.claude)
    #expect(work.codeData == mac.path("home/.claude") && work.sharing.isEmpty)
    #expect(!exists("home/.claude-work"))
    #expect(try diagnosis("work").counts == [])

    // With the variable, Claude Code would use a different login.
    let launcher = mac.root.appending(path: "home/Applications/Claude Work.app")
    let plan = try #require(LaunchPlan(info: LaunchPlan.info(of: launcher)))
    #expect(plan.environment(in: mac.locations).isEmpty && plan.opens(work))
    // The launcher is sufficient to find the suitcase again.
    #expect(plan.isUsual(.claude, in: mac.locations))
    #expect(throws: Failure.self) {
      try TerminalSession(
        result.suitcase, in: registry(), locations: mac.locations, probe: probe(), environment: [:])
    }
  }

  @Test func findsTheConversationsWithoutARecord() throws {
    try adopt()
    _ = try editor().remove("work", deleteData: false)
    try Registry.update(mac.locations.registry) { $0.removed = nil }
    let work = try creator.add("Work", reuseData: true).suitcase
    #expect(work.claude?.codeData == mac.path("home/.claude"))
  }

  /// The state after `add --reuse-data` of version 0.1.1.
  @Test func reportsAndRepairsLostConversations() throws {
    try adopt()
    try mac.write("home/.claude-work/.claude.json", "{}")
    try conversation("four", in: ".claude-work")
    try conversation("deleted", in: nil)
    try Registry.update(mac.locations.registry) {
      $0.suitcases[1].claude?.codeData = mac.path("home/.claude-work")
    }
    let finding = try #require(
      try diagnosis("work").findings.first { $0.subject == "Conversations" })
    #expect(finding.level == .problem && finding.message.contains("3 conversations"))

    _ = try editor().remove("work", deleteData: false)
    let result = try creator.add("Work", reuseData: true)
    #expect(result.changes.contains { $0.hasPrefix("Leave 1 conversation in ~/.claude-work") })
    #expect(result.suitcase.claude?.codeData == mac.path("home/.claude"))
    let rest = try #require(try diagnosis("work").findings.first { $0.subject == "Conversations" })
    #expect(rest.level == .notice && rest.message.contains("1 conversation,"))
  }

  @Test func neverDeletesTheDefaultFolder() throws {
    try adopt()
    let changes = try editor().remove("work", deleteData: true)
    #expect(changes.contains { $0.hasPrefix("Keep ~/.claude, because") })
    #expect(exists("home/.claude/projects/-app/one.jsonl"))
    #expect(!exists("\(support)/Claude-Work"))
  }

  @Test func namesWhatStopsANewSuitcaseWithTheSameName() throws {
    try adopt()
    try Registry.update(mac.locations.registry) { $0.suitcases[1].claude?.launcher = nil }
    let changes = try editor().remove("work", deleteData: false, dryRun: true)
    #expect(
      changes.contains(
        "Leave ~/Applications/Claude Work.app. To add Work again, move it first."))
  }

  @Test func showsThatTheWatchStops() throws {
    try adopt()
    let watch = WatchItem(locations: mac.locations, actions: actions)
    #expect(!(try editor().remove("work", deleteData: false, dryRun: true)).contains { $0.contains("watch") })
    try mac.write("home/Library/LaunchAgents/com.agentsuitcase.watch.plist")
    #expect(!watch.isUnused)
    #expect(try editor().remove("work", deleteData: false).contains { $0.contains("watch") })
    #expect(watch.isUnused)
  }

  // MARK: - Browser

  @Test func namesTheHelperThatABrowserKeepsOpen() throws {
    try adopt()
    let helper =
      mac.path(copy) + "/Contents/Helpers/chrome-native-host chrome-extension://abc/"
    #expect(try diagnosis("work", [helper]).states == ["closed (chrome-native-host runs)"])
    #expect(throws: EditError.hasHelper("Work", "chrome-native-host")) {
      try editor([helper]).remove("work", deleteData: false)
    }
    // If the app is also open, the user must quit the app.
    let app = "\(mac.path(copy))/Contents/MacOS/Claude --user-data-dir=\(mac.path(support))/Claude-Work"
    #expect(try diagnosis("work", [helper, app]).states == ["open"])
    #expect(throws: EditError.isOpen("Work")) {
      try editor([helper, app]).remove("work", deleteData: false)
    }
  }

  @Test func connectsTheBrowserToTheOriginalApp() throws {
    let program = "Contents/Helpers/chrome-native-host"
    let file =
      "\(support)/Google/Chrome/NativeMessagingHosts/com.anthropic.claude_browser_extension.json"
    for app in ["Applications/Claude.app", copy] {
      try mac.write("\(app)/\(program)")
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: mac.path("\(app)/\(program)"))
    }
    func write(_ path: String) throws {
      try mac.write(file, #"{"name": "x", "path": "\#(mac.path(path))"}"#)
    }
    try adopt()
    try write("\(copy)/\(program)")
    #expect(try !diagnosis("personal").findings.contains { $0.subject == BrowserLink.subject })
    let changes = try editor().remove("work", deleteData: false)
    #expect(changes.contains { $0.contains("extension of Google Chrome") })
    let values = ClaudeSetup.json(mac.root.appending(path: file))
    #expect(values?["path"] as? String == mac.path("Applications/Claude.app/\(program)"))
    #expect(values?["name"] as? String == "x")

    try write("Gone.app/\(program)")
    #expect(try diagnosis("personal").findings.contains { $0.subject == BrowserLink.subject })
  }

  // MARK: - Forget

  @Test func forgetsOnlyTheRegistration() throws {
    let before = try mac.snapshot()
    try adopt()
    #expect(throws: Failure.self) { try editor().forget("personal") }
    #expect(try editor().forget("work", dryRun: true).count == 1)
    #expect(try registry().suitcases.count == 2)
    _ = try editor().forget("work")
    _ = try editor().forget("personal")
    #expect(try registry().suitcases.isEmpty && registry().removed == nil)
    #expect(try mac.snapshot().filter { !$0.key.hasPrefix("home/.config") } == before)

    try adopt()
    _ = try editor().remove("work", deleteData: false)
    _ = try creator.add("Work", reuseData: true)
    #expect(throws: Failure.self) { try editor().forget("work") }
  }

  @Test func removesTheSkillFromASharedFolderOnce() throws {
    try adopt()
    let installer = SkillInstaller(registry: try registry(), locations: mac.locations)
    _ = try installer.install()
    let link = mac.path("home/.claude/skills/suitcase")
    #expect(try installer.uninstall(dryRun: true) == [link] && installer.isInstalled)
    #expect(try installer.uninstall() == [link] && !installer.isInstalled)
  }
}
