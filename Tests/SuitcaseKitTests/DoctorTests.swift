import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct DoctorTests {
  /// Two registered instances. The rules of the second one are shared skills and a shared CLAUDE.md.
  private struct Setup {
    let mac: TemporaryMac
    var registry: Registry
    var commands: [String] = []
    var isSigned = true

    init() throws {
      mac = try TemporaryMac.withTwoInstances()
      registry = Adoption(found: mac.find(), registry: Registry()).registry
      try registry.set(.shared, for: "CLAUDE.md", in: "personal")
    }

    func examine() throws -> [Diagnosis] {
      let (commands, isSigned) = (commands, isSigned)
      return try Doctor(
        registry: registry, locations: mac.locations,
        probe: SystemProbe(commandLines: { commands }, isSigned: { _, _ in isSigned })
      ).examine()
    }

    /// The findings of the second instance, without the notices.
    func findings() throws -> [Finding] {
      try examine()[1].findings.filter { $0.level != .notice }
    }

    func repair() throws -> [URL] {
      try examine().flatMap(\.findings).flatMap(\.repairs)
        .compactMap { try $0.perform(backups: mac.locations.backups) }
    }

    func text(_ path: String) -> String? {
      try? String(contentsOf: mac.root.appending(path: path), encoding: .utf8)
    }

    func link(_ path: String) -> String? {
      try? FileManager.default.destinationOfSymbolicLink(atPath: mac.path(path))
    }
  }

  // MARK: - Repairs

  @Test func replacesACopyWithALinkAndKeepsABackup() throws {
    let setup = try Setup()
    let backups = try setup.repair()
    #expect(
      setup.link("home/.claude-personal/CLAUDE.md") == setup.mac.path("home/.claude/CLAUDE.md"))
    try #require(backups.count == 1)
    #expect(try String(contentsOf: backups[0], encoding: .utf8) == "rules")
    #expect(try setup.findings().isEmpty)
    #expect(try setup.repair().isEmpty)
  }

  @Test func neverReplacesDifferentContent() throws {
    let setup = try Setup()
    try setup.mac.write("home/.claude-personal/CLAUDE.md", "my own rules")
    let before = try setup.mac.snapshot()
    let findings = try setup.findings()
    #expect(findings.map(\.level) == [.problem])
    #expect(findings.first?.repairs.isEmpty == true)
    #expect(try setup.repair().isEmpty)
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func addsMissingLinksAndReplacesBrokenLinks() throws {
    let setup = try Setup()
    try setup.mac.write("home/.claude/skills/new/SKILL.md", "new")
    try setup.mac.write("home/.claude/skills/moved/SKILL.md", "moved")
    try setup.mac.link("home/.claude-personal/skills/moved", to: "home/old/moved")
    _ = try setup.repair()
    #expect(setup.text("home/.claude-personal/skills/new/SKILL.md") == "new")
    #expect(setup.text("home/.claude-personal/skills/moved/SKILL.md") == "moved")
    #expect(try setup.findings().isEmpty)
  }

  @Test func createsAMissingFolder() throws {
    var setup = try Setup()
    try setup.mac.write("home/.claude/agents/helper.md", "helper")
    try setup.registry.set(.shared, for: "agents", in: "personal")
    _ = try setup.repair()
    #expect(setup.text("home/.claude-personal/agents/helper.md") == "helper")
  }

  @Test func leavesAnEntryThatChangedAfterTheReport() throws {
    let setup = try Setup()
    let repairs = try setup.examine().flatMap(\.findings).flatMap(\.repairs)
    try #require(repairs.count == 1)
    try setup.mac.write("home/.claude-personal/CLAUDE.md", "a new edit")
    let before = try setup.mac.snapshot()
    #expect(throws: RepairError.self) {
      try repairs[0].perform(backups: setup.mac.locations.backups)
    }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func doesNotWriteIntoALinkedFolder() throws {
    var setup = try Setup()
    try setup.mac.write("home/.claude/agents/helper.md", "helper")
    try setup.mac.write("home/other/mine.md", "mine")
    try setup.mac.link("home/.claude-personal/agents", to: "home/other")
    try setup.registry.set(.shared, for: "agents", in: "personal")
    let finding = try #require(try setup.findings().first { $0.subject == "agents" })
    #expect(finding.level == .problem && finding.repairs.isEmpty)
    #expect(finding.advice?.contains("This folder is a link") == true)
  }

  @Test func acceptsExtraEntriesInASharedFolder() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude-personal/skills/private/SKILL.md", "mine")
    #expect(try setup.findings().isEmpty)
  }

  @Test func neverReplacesACopiedFolder() throws {
    let setup = try Setup()
    _ = try setup.repair()
    for home in [".claude", ".claude-personal"] {
      try setup.mac.write("home/\(home)/skills/copied/SKILL.md", "same")
    }
    let before = try setup.mac.snapshot()
    #expect(try setup.findings().map(\.subject) == ["skills"])
    #expect(try setup.repair().isEmpty)
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func keepsAFileWithADifferentPermission() throws {
    let setup = try Setup()
    let file = setup.mac.path("home/.claude-personal/CLAUDE.md")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
    #expect(try setup.repair().isEmpty)
    #expect(try setup.findings().count == 1)
  }

  @Test func keepsALinkToADisconnectedDisk() throws {
    let setup = try Setup()
    let link = setup.mac.path("home/.claude-personal/CLAUDE.md")
    try FileManager.default.removeItem(atPath: link)
    try FileManager.default.createSymbolicLink(
      atPath: link, withDestinationPath: "/Volumes/suitcase-test-disk/CLAUDE.md")
    #expect(try setup.findings().map(\.message) == ["The link is broken."])
    #expect(try setup.repair().isEmpty)
  }

  @Test func ignoresTheCaseOfANameAsTheDiskDoes() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude/commands/Review.md", "same")
    try setup.mac.write("home/.claude-personal/commands/review.md", "same")
    let isCaseInsensitive = setup.text("home/.claude/commands/REVIEW.md") != nil
    let message = try setup.findings().first?.message
    #expect(
      message
        == (isCaseInsensitive
          ? "Copies: Review.md." : "Only in Work: Review.md. Only in Personal: review.md."))
  }

  @Test func checksTheParentFolderAgainBeforeARepair() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude/skills/new/SKILL.md", "new")
    let repairs = try setup.examine().flatMap(\.findings).flatMap(\.repairs)
    try #require(repairs.count == 1)
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude-personal/skills"))
    try setup.mac.write("home/other/mine.md", "mine")
    try setup.mac.link("home/.claude-personal/skills", to: "home/other")
    let before = try setup.mac.snapshot()
    #expect(throws: RepairError.self) {
      try repairs[0].perform(backups: setup.mac.locations.backups)
    }
    #expect(try setup.mac.snapshot() == before)
  }

  // MARK: - Rules

  @Test func asksForARuleAndThenStaysQuiet() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude/settings.json", "{}")
    try setup.mac.write("home/.claude.json", #"{"mcpServers": {"docs": {}}}"#)
    try setup.mac.write(
      "home/.claude/plugins/installed_plugins.json", #"{"plugins": {"review@market": []}}"#)
    #expect(try setup.findings().map(\.level) == [.decision, .decision, .decision])
    #expect(try setup.findings().map(\.subject) == ["settings.json", "plugins", "mcp-servers"])
    #expect(try setup.repair().isEmpty)

    for item in ["settings.json", "plugins", "MCP-servers"] {
      try setup.registry.set(.separate, for: item, in: "Personal")
    }
    #expect(try setup.findings().isEmpty)
  }

  @Test func reportsBrokenLinksInSeparateItems() throws {
    var setup = try Setup()
    try setup.registry.set(.separate, for: "skills", in: "personal")
    try setup.mac.link("home/.claude-personal/skills/old", to: "home/missing")
    try setup.mac.link("home/.claude/skills/gone", to: "home/missing")
    let messages = try setup.examine().map { $0.findings.first { $0.subject == "skills" }?.message }
    #expect(messages == ["Broken links: gone.", "Broken links: old."])
  }

  @Test func refusesInvalidRules() throws {
    var registry = try Setup().registry
    let before = registry
    #expect(throws: RuleError.unknownSuitcase("client", known: ["work", "personal"])) {
      try registry.set(.shared, for: "skills", in: "client")
    }
    #expect(throws: RuleError.unknownItem("memory")) {
      try registry.set(.shared, for: "memory", in: "personal")
    }
    #expect(throws: RuleError.isDefault("Work")) {
      try registry.set(.shared, for: "skills", in: "work")
    }
    #expect(throws: RuleError.cannotLink("plugins")) {
      try registry.set(.shared, for: "plugins", in: "personal")
    }
    #expect(registry == before)
    registry.suitcases[1].label = "Work"
    #expect(try registry.index(of: "work") == 0)
  }

  // MARK: - False health

  @Test func reportsSharedItemsWithoutADefaultSuitcase() throws {
    var setup = try Setup()
    _ = try setup.repair()
    setup.registry.suitcases.removeFirst()
    #expect(
      try setup.examine()[0].findings.contains { $0.level == .problem && $0.subject == "Sharing" })
  }

  @Test(arguments: [".claude", ".claude-personal"], [SharingRule.shared, .separate])
  func reportsAnUnreadableFolder(home: String, rule: SharingRule) throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.registry.set(rule, for: "skills", in: "personal")
    try FileManager.default.removeItem(atPath: setup.mac.path("home/\(home)/skills"))
    try setup.mac.link("home/\(home)/skills", to: "home/missing")
    let diagnoses = try setup.examine()
    let owner = home == ".claude" ? 0 : 1
    #expect(diagnoses[owner].findings.contains { $0.level == .problem && $0.subject == "skills" })
  }

  @Test func reportsAMissingCodeFolder() throws {
    var setup = try Setup()
    setup.registry.suitcases[1].claude!.codeData = nil
    #expect(try setup.findings().contains { $0.level == .problem && $0.subject == "Code data" })
  }

  @Test func stopsWithoutAProcessList() throws {
    let setup = try Setup()
    let probe = SystemProbe(
      commandLines: { throw Failure("no list") }, isSigned: { _, _ in true })
    #expect(throws: Failure.self) {
      try Doctor(registry: setup.registry, locations: setup.mac.locations, probe: probe).examine()
    }
  }

  // MARK: - Health

  @Test func onlyReads() throws {
    let setup = try Setup()
    let before = try setup.mac.snapshot()
    _ = try setup.examine()
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func findsOpenInstances() throws {
    var setup = try Setup()
    let standard = setup.mac.path("Applications/Claude.app/Contents/MacOS/Claude")
    let copy = try #require(setup.registry.suitcases[1].claude!.app) + "/Contents/MacOS/Claude"
    let data = "--user-data-dir=" + setup.registry.suitcases[1].claude!.desktopData
    #expect(try setup.examine().map(\.isOpen) == [false, false])
    setup.commands = [standard, "\(copy) \(data)"]
    #expect(try setup.examine().map(\.isOpen) == [true, true])
    setup.commands = ["\(copy) \(data)-Other", "\(standard) \(data)"]
    #expect(try setup.examine().map(\.isOpen) == [false, false])
  }

  @Test func findsACopyWithTheDefaultData() throws {
    var setup = try Setup()
    _ = try setup.repair()
    setup.commands = [setup.registry.suitcases[1].claude!.app! + "/Contents/MacOS/Claude"]
    #expect(
      try setup.findings().map(\.message) == [
        "The app is open with the data of another instance."
      ])
    #expect(try setup.examine()[1].isOpen == false)
  }

  @Test func reportsAnUnconfirmedSignatureAndMissingFolders() throws {
    var setup = try Setup()
    _ = try setup.repair()
    setup.isSigned = false
    try FileManager.default.removeItem(atPath: setup.registry.suitcases[1].claude!.launcher!)
    #expect(try setup.findings().map(\.subject) == ["Launcher", "App"])
  }

  @Test func findsMixedAccountsAndMemory() throws {
    let setup = try Setup()
    _ = try setup.repair()
    let state = #"{"oauthAccount": {"accountUuid": "one"}}"#
    try setup.mac.write("home/.claude.json", state)
    try setup.mac.write("home/.claude-personal/.claude.json", state)
    try setup.mac.write("home/.claude/projects/app/memory/MEMORY.md")
    try setup.mac.link("home/.claude-personal/projects", to: "home/.claude/projects")
    #expect(try setup.findings().map(\.subject) == ["Memory", "Account"])
  }

  @Test func reportsDamagedJSON() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude-personal/.claude.json", "{broken")
    #expect(try setup.findings().map(\.subject) == [".claude.json"])
  }

  @Test func readsTheUpdateBlock() throws {
    let setup = try Setup()
    func hasNotice() throws -> Bool {
      try setup.examine()[1].findings.contains { $0.message.contains("or an update") }
    }
    #expect(try hasNotice())
    let library = "home/Library/Application Support/Claude-Personal-3p/configLibrary"
    try setup.mac.write("\(library)/_meta.json", #"{"appliedId": "a"}"#)
    try setup.mac.write("\(library)/a.json", #"{"disableAutoUpdates": true}"#)
    #expect(try !hasNotice())
  }

  @Test func reportsAnAppThatUsesTheDataOfAnotherSuitcase() throws {
    var setup = try Setup()
    _ = try setup.repair()
    let claude = setup.registry.suitcases[1].claude!
    let app = try #require(claude.app)
    let program = "\(app)/Contents/MacOS/Claude --user-data-dir="
    setup.commands = [program + setup.registry.suitcases[0].claude!.desktopData]
    #expect(try setup.findings().map(\.subject) == ["App"])
    setup.commands = [program + claude.desktopData]
    #expect(try setup.findings().isEmpty)
  }

  @Test func doesNotRepairTheFolderOfAnotherSuitcase() throws {
    var setup = try Setup()
    try setup.mac.link("home/.claude-client", to: "home/.claude-personal")
    var client = setup.registry.suitcases[1].claude!
    client.codeData = setup.mac.path("home/.claude-client")
    client.sharing = [:]
    setup.registry.suitcases.append(Suitcase(id: "client", label: "Client", claude: client))
    #expect(try setup.examine().flatMap(\.repairs).isEmpty)
    #expect(try setup.examine()[2].findings.contains { $0.subject == "Code data" })
  }

  @Test func acceptsAMacWithoutClaudeCode() throws {
    let mac = try TemporaryMac()
    try mac.app("Applications/Claude.app", id: AgentApp.claude.bundleID)
    try mac.desktopData("Claude")
    func problems(_ registry: Registry) throws -> [String] {
      try Doctor(
        registry: registry, locations: mac.locations,
        probe: SystemProbe(
          commandLines: { [] }, isSigned: { _, _ in true }, hasLogin: { _ in false })
      ).examine().flatMap(\.findings).filter { $0.level == .problem }.map(\.subject)
    }
    var registry = Adoption(found: mac.find(), registry: Registry()).registry
    #expect(registry.suitcases[0].claude?.codeData == mac.path("home/.claude"))
    #expect(try problems(registry).isEmpty)
    // The registry can have an instance without a folder.
    registry.suitcases[0].claude?.codeData = nil
    #expect(try problems(registry).isEmpty)
    registry = Adoption(found: mac.find(), registry: registry).registry
    #expect(registry.suitcases[0].claude?.codeData == mac.path("home/.claude"))
    // This file shows that Claude Code already started here.
    try mac.write("home/.claude.json", "{}")
    #expect(try problems(registry) == ["Code data"])
  }

  @Test func mentionsAMissingLauncher() throws {
    var setup = try Setup()
    setup.registry.suitcases[1].claude!.launcher = nil
    #expect(
      try setup.examine()[1].findings.contains { $0.subject == "Launcher" && $0.level == .notice })
  }

  @Test func keepsALinkThatLeadsToAnotherDiskIndirectly() throws {
    let mac = try TemporaryMac()
    let disk = "/Volumes/suitcase-\(UUID().uuidString)"
    try FileManager.default.createSymbolicLink(
      atPath: mac.path("home/dotfiles"), withDestinationPath: disk)
    try FileManager.default.createSymbolicLink(
      atPath: mac.path("home/indirect"), withDestinationPath: "dotfiles/CLAUDE.md")
    try FileManager.default.createSymbolicLink(
      atPath: mac.path("home/missing"), withDestinationPath: "../home/./nothing/CLAUDE.md")
    try FileManager.default.createSymbolicLink(
      atPath: mac.path("home/loop"), withDestinationPath: "loop")
    func isMissing(_ name: String) -> Bool {
      Target.isConfirmedMissing(mac.root.appending(path: "home/\(name)"))
    }
    #expect(!isMissing("indirect") && !isMissing("loop"))
    #expect(isMissing("missing"))
  }

  @Test func understandsEachSpellingOfTheDataFolder() throws {
    var setup = try Setup()
    _ = try setup.repair()
    let claude = setup.registry.suitcases[1].claude!
    let app = try #require(claude.app)
    let program = "\(app)/Contents/MacOS/Claude --user-data-dir="
    for suffix in ["", "/", " --lang=en", "/ claude://open", " file with spaces"] {
      setup.commands = [program + claude.desktopData + suffix]
      #expect(try setup.examine()[1].isOpen, "\(suffix)")
    }
    // A similar name is a different folder.
    try setup.mac.desktopData("Claude-Personal 2")
    setup.commands = [program + claude.desktopData + " 2"]
    #expect(try !setup.examine()[1].isOpen)
  }

  @Test func reportsSharedMemoryOfOneProject() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude/projects/app/memory/MEMORY.md", "notes")
    try setup.mac.write("home/.claude-personal/projects/other/chat.jsonl", "chat")
    #expect(try setup.findings().isEmpty)
    try setup.mac.link(
      "home/.claude-personal/projects/app/memory", to: "home/.claude/projects/app/memory")
    #expect(try setup.findings().map(\.subject) == ["Memory"])
  }

  @Test func doesNotLinkToDamagedSettings() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.registry.set(.shared, for: "settings.json", in: "personal")
    try setup.mac.write("home/.claude/settings.json", "{}")
    let repairs = try setup.examine().flatMap(\.repairs)
    try #require(repairs.count == 1)
    try setup.mac.write("home/.claude/settings.json", "{ damaged")
    #expect(try setup.examine().flatMap(\.repairs).isEmpty)
    #expect(try setup.findings().first?.advice?.hasPrefix("First correct the file") == true)
    #expect(throws: RepairError.self) {
      try repairs[0].perform(backups: setup.mac.locations.backups)
    }
  }

  @Test func reportsABrokenLinkToTheAccount() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.link("home/.claude-personal/.claude.json", to: "home/nothing.json")
    #expect(try setup.findings().map(\.subject) == [".claude.json"])
  }

  @Test func mentionsALinkThatASeparateRuleKeeps() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.registry.set(.separate, for: "CLAUDE.md", in: "personal")
    #expect(
      try setup.examine()[1].findings.contains {
        $0.subject == "CLAUDE.md" && $0.level == .notice && $0.message.contains("Still linked")
      })
  }

  @Test func neverSharesTheLoginOfAnAccount() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.registry.set(.shared, for: "settings.json", in: "personal")
    try setup.mac.write("home/.claude/settings.json", "{}")
    let repairs = try setup.examine().flatMap(\.repairs)
    try setup.mac.write(
      "home/.claude/settings.json", #"{"env": {"CLAUDE_CODE_OAUTH_TOKEN": "secret-value"}}"#)
    let finding = try #require(try setup.findings().first)
    #expect(finding.subject == "settings.json" && finding.repairs.isEmpty)
    #expect(finding.message.contains("env.CLAUDE_CODE_OAUTH_TOKEN"))
    #expect(!"\(finding)".contains("secret-value"))
    #expect(throws: RepairError.self) {
      try repairs[0].perform(backups: setup.mac.locations.backups)
    }
    // An existing link is a problem with each rule.
    try setup.mac.link("home/.claude-personal/settings.json", to: "home/.claude/settings.json")
    try setup.registry.set(.separate, for: "settings.json", in: "personal")
    #expect(try setup.findings().map(\.subject) == ["settings.json"])
  }

  @Test func reportsTheSameMemoryFolderInTwoSettings() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/memory/MEMORY.md", "notes")
    let settings = #"{"autoMemoryDirectory": "\#(setup.mac.path("home/memory"))"}"#
    try setup.mac.write("home/.claude/settings.json", settings)
    #expect(try setup.findings().filter { $0.subject == "Memory" }.isEmpty)
    try setup.mac.write("home/.claude-personal/settings.json", settings)
    #expect(try setup.findings().contains { $0.subject == "Memory" })
  }

  @Test func mentionsALinkedEmptyFolder() throws {
    var setup = try Setup()
    let rules = setup.mac.root.appending(path: "home/.claude/rules")
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: false)
    try setup.mac.link("home/.claude-personal/rules", to: "home/.claude/rules")
    try setup.registry.set(.separate, for: "rules", in: "personal")
    #expect(
      try setup.examine()[1].findings.contains { $0.subject == "rules" && $0.level == .notice })
  }

  @Test func recognizesTheSettingsThatHoldALogin() throws {
    let mac = try TemporaryMac()
    try mac.write(
      "home/settings.json",
      #"""
      {"env": {"ANTHROPIC_PROFILE": "", "ANTHROPIC_FOUNDRY_API_KEY": "", "DB_PASSWORD": "",
               "AWS_BEARER_TOKEN_BEDROCK": "",
               "MAX_THINKING_TOKENS": "1", "EDITOR": ""},
       "gcpAuthRefresh": "x", "customHeadersHelper": "x", "model": "opus",
       "hooks": {"Stop": [{"hooks": [{"type": "http", "headers": {"X": "secret"}}]}]},
       "permissions": {"defaultMode": "auto"}, "attribution": {"commit": ""}}
      """#)
    #expect(
      ClaudeSetup.accountSettings(in: mac.root.appending(path: "home/settings.json")) == [
        "customHeadersHelper", "env.ANTHROPIC_FOUNDRY_API_KEY", "env.ANTHROPIC_PROFILE",
        "env.AWS_BEARER_TOKEN_BEDROCK", "env.DB_PASSWORD", "gcpAuthRefresh",
        "hooks.Stop.hooks.headers",
      ])
  }

  @Test func reportsADifferentAppWithTheData() throws {
    var setup = try Setup()
    _ = try setup.repair()
    let data = setup.registry.suitcases[1].claude!.desktopData
    let contents = setup.mac.path("Applications/Claude.app/Contents")
    setup.commands = ["\(contents)/MacOS/Claude --user-data-dir=\(data)"]
    #expect(try setup.findings().map(\.subject) == ["App"])
    setup.commands = ["\(contents)/MacOS/Claude --disable-gpu --user-data-dir=\(data)"]
    #expect(try setup.findings().map(\.subject) == ["App"])
    let helper = "\(contents)/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"
    setup.commands = ["\(helper) --type=gpu --user-data-dir=\(data)"]
    #expect(try setup.findings().isEmpty)
  }

  @Test func reportsBrokenLinksToChatsAndMemory() throws {
    for link in [
      "projects", "projects/app", "projects/app/memory", "projects/app/memory/MEMORY.md",
    ] {
      let setup = try Setup()
      _ = try setup.repair()
      try setup.mac.link("home/.claude-personal/\(link)", to: "home/nothing")
      #expect(try setup.findings().map(\.subject) == ["Memory"], "\(link)")
    }
  }

  @Test func mentionsLinkedPluginsAndServers() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude/plugins/installed_plugins.json", "{}")
    try setup.mac.write("home/.claude.json", "{}")
    try setup.mac.link("home/.claude-personal/plugins", to: "home/.claude/plugins")
    try setup.mac.link("home/.claude-personal/.claude.json", to: "home/.claude.json")
    for item in ["plugins", "mcp-servers"] {
      try setup.registry.set(.separate, for: item, in: "personal")
    }
    let notices = try setup.examine()[1].findings.filter { $0.message == "Still linked to Work." }
    #expect(notices.map(\.subject) == ["plugins", "mcp-servers"])
  }

  @Test func mentionsARenamedLink() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.mac.link("home/.claude-personal/skills/my-review", to: "home/.claude/skills/review")
    try setup.registry.set(.separate, for: "skills", in: "personal")
    let finding = try setup.examine()[1].findings.first { $0.subject == "skills" }
    #expect(finding?.message == "Still linked to Work: my-review, review.")
  }

  @Test func comparesTheServersOfOneProject() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write(
      "home/.claude.json", #"{"projects": {"/work/app": {"mcpServers": {"database": {}}}}}"#)
    let finding = try #require(try setup.findings().first { $0.subject == "mcp-servers" })
    #expect(finding.level == .decision && finding.message.contains("database (in /work/app)"))
  }

  @Test func reportsBrokenAndWorkingLinksTogether() throws {
    var setup = try Setup()
    _ = try setup.repair()
    try setup.mac.link("home/.claude-personal/skills/old", to: "home/nothing")
    try setup.registry.set(.separate, for: "skills", in: "personal")
    let findings = try setup.examine()[1].findings.filter { $0.subject == "skills" }
    #expect(findings.map(\.level) == [.problem, .notice])
  }

  @Test func readsProcessNamesWithAccents() throws {
    let mac = try TemporaryMac()
    let program = mac.root.appending(path: "home/José")
    try FileManager.default.createDirectory(
      at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: program, withDestinationURL: URL(filePath: "/bin/sleep"))
    let process = Process()
    process.executableURL = program
    process.arguments = ["20"]
    try process.run()
    defer { process.terminate() }
    #expect(try SystemProbe.live.commandLines().contains { $0.hasPrefix(program.path) })
  }

  /// The first view of the window uses this list, so it must agree with the one of `ps`.
  @Test func findsAnOpenAppWithoutPS() throws {
    let mac = try TemporaryMac()
    let program = mac.root.appending(path: "José.app/Contents/MacOS/José")
    try FileManager.default.createDirectory(
      at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: program)
    let process = Process()
    process.executableURL = program
    // `sleep` adds the numbers.
    process.arguments = ["20", "0"]
    try process.run()
    defer { process.terminate() }
    let command = "\(program.path) 20 0"
    #expect(try SystemProbe.quick.commandLines().contains(command))
    #expect(try SystemProbe.live.commandLines().contains(command))
    #expect(SystemProbe.arguments(of: getpid()) == CommandLine.arguments)
  }

  @Test func reportsOneSharedMemoryFile() throws {
    let setup = try Setup()
    _ = try setup.repair()
    try setup.mac.write("home/.claude/projects/app/memory/MEMORY.md", "notes")
    try setup.mac.link(
      "home/.claude-personal/projects/app/memory/MEMORY.md",
      to: "home/.claude/projects/app/memory/MEMORY.md")
    #expect(try setup.findings().map(\.subject) == ["Memory"])
  }

  @Test func reportsSettingsThatSelectTheFolderOfAnotherSuitcase() throws {
    let setup = try Setup()
    _ = try setup.repair()
    let folder = setup.mac.path("home/.claude-personal")
    try setup.mac.write(
      "home/.claude/settings.json", #"{"env": {"CLAUDE_CONFIG_DIR": "\#(folder)"}}"#)
    #expect(try setup.findings().contains { $0.subject == "Code data" })
  }
}
