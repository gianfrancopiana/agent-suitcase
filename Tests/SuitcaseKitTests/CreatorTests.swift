import AppKit
import Testing

@testable import SuitcaseKit

@Suite struct CreatorTests {
  private struct Setup {
    let mac: TemporaryMac
    var isSigned = true
    var canSign = true
    /// The names of the folders with a login in the fake Keychain.
    var logins: [String] = []
    var commands: [String] = []

    init() throws {
      mac = try TemporaryMac.withTwoInstances()
      try setVersion("2.0", of: "Applications/Claude.app")
      try mac.write("program/suitcase", "--user-data-dir=")
      try Adoption(found: mac.find(), registry: Registry()).registry.save(
        to: mac.locations.registry)
    }

    var probe: SystemProbe {
      let (isSigned, logins, commands) = (isSigned, logins, commands)
      return SystemProbe(
        commandLines: { commands }, isSigned: { _, _ in isSigned },
        hasLogin: { logins.contains($0.lastPathComponent) })
    }
    var actions: SystemActions {
      let (canSign, trash) = (canSign, mac.root.appending(path: "trash"))
      return SystemActions(
        discard: { item in
          let result = trash.appending(path: "\(UUID().uuidString)/\(item.lastPathComponent)")
          try FileManager.default.createPrivateFolder(result.deletingLastPathComponent())
          try FileManager.default.moveItem(at: item, to: result)
          return result
        }, open: { _, _ in true },
        sign: { if !canSign { throw EditError.cannotSign($0.path) } }, register: { _ in })
    }
    var creator: Creator {
      Creator(
        locations: mac.locations, program: mac.root.appending(path: "program/suitcase"),
        probe: probe, actions: actions)
    }
    var editor: Editor { Editor(locations: mac.locations, probe: probe, actions: actions) }

    func setVersion(_ version: String, of app: String) throws {
      try mac.app(app, id: AgentApp.claude.bundleID, version: version)
    }

    func registry() throws -> Registry { try Registry.load(from: mac.locations.registry) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: mac.path(path)) }
    func link(_ path: String) -> String? {
      try? FileManager.default.destinationOfSymbolicLink(atPath: mac.path(path))
    }
    func info(_ app: String) -> [String: Any] {
      LaunchPlan.info(of: mac.root.appending(path: app))
    }
    func diagnosis(_ id: String) throws -> Diagnosis? {
      try Doctor(registry: registry(), locations: mac.locations, probe: probe).examine()
        .first { $0.id == id }
    }
  }

  private let support = "home/Library/Application Support"
  private let launcher = "home/Applications/Claude Second Job.app"
  private let copy = "home/Library/Application Support/Claude Profiles/Claude Second Job.app"

  @Test func createsAHealthySeparateSuitcase() throws {
    let setup = try Setup()
    let result = try setup.creator.add(" Second Job ")
    #expect(result.warnings.isEmpty)
    let suitcase = try setup.registry().suitcase("second job")
    #expect(suitcase == result.suitcase && suitcase.id == "second-job")
    #expect(suitcase.claude!.desktopData == setup.mac.path("\(support)/Claude-second-job"))
    #expect(suitcase.claude!.codeData == setup.mac.path("home/.claude-second-job"))
    #expect(try setup.diagnosis("second-job")?.counts == [])
    // The new suitcase takes nothing from the default one.
    #expect(!setup.exists("home/.claude-second-job/skills"))
    let info = setup.info(launcher)
    #expect(info["CFBundleName"] as? String == "Claude Second Job")
    #expect(info["CFBundleIdentifier"] as? String == "com.agentsuitcase.launcher.second-job")
    let plan = try #require(LaunchPlan(info: info))
    #expect(plan.app == suitcase.claude!.app && plan.desktopData == suitcase.claude!.desktopData)
    #expect(plan.codeData == suitcase.claude!.codeData)
    #expect(plan.original == setup.mac.path("Applications/Claude.app"))
    #expect(setup.exists("\(launcher)/Contents/MacOS/suitcase"))
    #expect(setup.exists("\(launcher)/Contents/Resources/Profile.icns"))
    #expect(setup.exists("\(copy)/Icon\r"))
    for folder in ["\(support)/Claude-second-job", "home/.claude-second-job"] {
      let mode = try FileManager.default.attributesOfItem(atPath: setup.mac.path(folder))[
        .posixPermissions]
      #expect(mode as? Int == 0o700)
    }
  }

  @Test func aDryRunAndARefusalChangeNothing() throws {
    let setup = try Setup()
    try setup.mac.write("home/.claude-taken/file")
    try setup.mac.link("\(support)/Claude-broken", to: "nowhere")
    try setup.mac.app("home/Applications/Claude Used.app", id: "com.example.used")
    try setup.mac.write("home/.claude/settings.json", #"{"apiKeyHelper": "x"}"#)
    let before = try setup.mac.snapshot()
    let preview = try setup.creator.add("Second Job", shared: ["skills"], dryRun: true)
    #expect(preview.changes.contains("Share with Work: skills."))
    for label in ["personal", "Work", "a/b", "", "3p", "Acme 3p", "Taken", "Broken", "Used"] {
      #expect(throws: (any Error).self, "\(label)") { try setup.creator.add(label) }
    }
    for item in ["plugins", "nothing", "settings.json", "keybindings.json"] {
      #expect(throws: (any Error).self, "\(item)") {
        try setup.creator.add("Second Job", shared: [item])
      }
    }
    #expect(throws: (any Error).self) { try setup.creator.add("Second Job", reuseData: true) }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func linksOnlyTheChosenItemsAndTheSkill() throws {
    let setup = try Setup()
    _ = try SkillInstaller(registry: setup.registry(), locations: setup.mac.locations).install()
    let result = try setup.creator.add("Second Job", shared: ["Skills"])
    #expect(result.warnings.isEmpty)
    #expect(result.suitcase.claude!.items(.shared) == ["skills"])
    let folder = "home/.claude-second-job"
    #expect(
      setup.link("\(folder)/skills/review") == setup.mac.path("home/.claude/skills/review"))
    #expect(setup.link("\(folder)/skills/suitcase") != nil)
    #expect(!setup.exists("\(folder)/CLAUDE.md"))
    #expect(try setup.diagnosis("second-job")?.counts == [])
  }

  @Test func theSkillOfTheToolIsNotASharedItem() throws {
    let setup = try Setup()
    _ = try SkillInstaller(registry: setup.registry(), locations: setup.mac.locations).install()
    _ = try setup.creator.add("Second Job")
    let folder = "home/.claude-second-job/skills"
    #expect(setup.link("\(folder)/suitcase") != nil)
    #expect(
      try setup.diagnosis("second-job")?.findings.contains { $0.subject == "skills" } == false)
    // A different link still gets the note, without the skill of the tool.
    try setup.mac.link("\(folder)/review", to: "home/.claude/skills/review")
    let finding = try setup.diagnosis("second-job")?.findings.first { $0.subject == "skills" }
    #expect(finding?.message == "Still linked to Work: review.")
  }

  @Test func removesItsWorkIfAStepFails() throws {
    for step in ["verify", "sign", "registry"] {
      var setup = try Setup()
      setup.isSigned = step != "verify"
      setup.canSign = step != "sign"
      if step == "registry" {
        // A folder is in the place of the backup file.
        try setup.mac.write(
          "home/.config/agentsuitcase/profiles.json.bak/block")
      }
      let before = try setup.mac.snapshot().filter { $0.key.contains("econd") }
      let registry = try setup.registry()
      #expect(throws: (any Error).self) { try setup.creator.add("Second Job") }
      let after = try setup.mac.snapshot()
      #expect(after.filter { $0.key.contains("econd") } == before, "\(step)")
      #expect(!after.keys.contains { $0.contains(".suitcase-") }, "\(step)")
      #expect(try setup.registry() == registry)
    }
  }

  @Test func usesTheDataOfARemovedSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job", shared: ["skills"])
    try setup.mac.write("home/.claude-second-job/projects/p/chat.jsonl", "chat")
    _ = try setup.editor.remove("second-job", deleteData: false)
    #expect(throws: (any Error).self) { try setup.creator.add("Second Job") }
    let result = try setup.creator.add("Second Job", reuseData: true)
    #expect(setup.exists("home/.claude-second-job/projects/p/chat.jsonl"))
    #expect(result.suitcase.claude!.sharing["skills"] == .shared)
    #expect(try setup.diagnosis("second-job")?.counts == [])
  }

  /// The label "Second Job" belonged to other data before a rename.
  @Test func neverGivesTheDataOfAnotherRemovedAccount() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try setup.mac.write("home/.claude-second-job/owner", "Acme")
    _ = try setup.editor.rename("second-job", to: "Acme")
    let second = try setup.creator.add("Second Job").suitcase
    #expect(second.id == "second-job-2")
    #expect(second.claude!.app?.hasSuffix("Claude Second Job 2.app") == true)
    _ = try setup.editor.remove("acme", deleteData: false)
    _ = try setup.editor.remove("second-job-2", deleteData: false)

    let error = #expect(throws: Failure.self) { try setup.creator.add("Second Job") }
    #expect(error?.description.contains("--reuse-data") == true)
    // A new label never gets the ID or the data of a removed suitcase.
    let other = try setup.creator.add("second job.", dryRun: true).suitcase
    #expect(other.id == "second-job-3")
    let restored = try setup.creator.add("Second Job", reuseData: true).suitcase
    #expect(restored.id == second.id && restored.label == second.label)
    #expect(restored.claude!.desktopData == second.claude!.desktopData)
    #expect(restored.claude!.codeData == second.claude!.codeData)
    let acme = try setup.creator.add("Acme", reuseData: true).suitcase
    #expect(acme.id == "second-job" && acme.label == "Acme")
    #expect(acme.claude!.codeData == setup.mac.path("home/.claude-second-job"))
    #expect(try setup.registry().removed == nil)
  }

  @Test func forgetsDataThatIsDeletedOrAdopted() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.editor.remove("second-job", deleteData: true)
    #expect(try setup.registry().removed == nil)
    _ = try setup.editor.remove("personal", deleteData: false)
    #expect(try setup.registry().removed?.map(\.id) == ["personal"])
    try Adoption(found: setup.mac.find(), registry: setup.registry())
      .save(to: setup.mac.locations.registry)
    #expect(try setup.registry().removed == nil)
    #expect(try setup.registry().suitcases.count == 2)
  }

  @Test func anIDSelectsOneOfTwoEqualLabels() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Alpha")
    _ = try setup.editor.rename("alpha", to: "Client")
    _ = try setup.editor.remove("alpha", deleteData: false)
    _ = try setup.creator.add("Beta")
    _ = try setup.editor.rename("beta", to: "Client")
    _ = try setup.editor.remove("beta", deleteData: false)
    #expect(throws: RuleError.ambiguousLabel("client", ids: ["alpha", "beta"])) {
      try setup.creator.add("Client", reuseData: true)
    }
    #expect(try setup.creator.add("alpha", reuseData: true, dryRun: true).suitcase.id == "alpha")
    let beta = try setup.creator.add("beta", reuseData: true).suitcase
    #expect(beta.id == "beta" && beta.label == "Client")
  }

  @Test func neverUsesAFolderThatIsNotFromClaude() throws {
    let setup = try Setup()
    try setup.mac.write("\(support)/Claude-notes/note.txt", "mine")
    #expect(throws: Failure.self) { try setup.creator.add("Notes", reuseData: true) }
    try setup.mac.write("home/.claude-tools/run.sh", "mine")
    try setup.mac.write("home/.claude-tools/settings.json", "{}")
    #expect(throws: Failure.self) { try setup.creator.add("Tools", reuseData: true) }
    try FileManager.default.createDirectory(
      atPath: setup.mac.path("\(support)/Claude-tools"), withIntermediateDirectories: false)
    #expect(throws: Failure.self) { try setup.creator.add("Tools", reuseData: true) }
    try setup.mac.desktopData("Claude-tools")
    #expect(throws: Failure.self) { try setup.creator.add("Tools", reuseData: true) }
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude-tools/run.sh"))
    #expect(throws: Failure.self) { try setup.creator.add("Tools", reuseData: true) }
    try setup.mac.desktopData("Claude-old")
    #expect(try setup.creator.add("Old", reuseData: true).suitcase.id == "old")
  }

  /// The window cannot offer data that no suitcase had, so it must not stop there.
  @Test func theWindowLeavesDataAloneThatNoSuitcaseHad() throws {
    for folder in ["home/.claude-client", "\(support)/Claude-client"] {
      let setup = try Setup()
      try setup.mac.write("\(folder)/notes.txt", "mine")
      // The command can ask for `--reuse-data`, so the user must choose there.
      #expect(throws: Failure.self) { try setup.creator.add("Client") }
      let client = try setup.creator.add("Client", choice: .new).suitcase
      #expect(client.id == "client" && client.label == "Client")
      #expect(client.claude!.desktopData == setup.mac.path("\(support)/Claude-client-2"))
      #expect(client.claude!.codeData == setup.mac.path("home/.claude-client-2"))
      let files = try FileManager.default.contentsOfDirectory(atPath: setup.mac.path(folder))
      #expect(files == ["notes.txt"])
      // Without the registry, the search finds the same folders again.
      let found = setup.mac.find().first { $0.label == "Client" }
      #expect(found?.instance.desktopData == client.claude!.desktopData)
      #expect(found?.instance.codeData == client.claude!.codeData)
    }
  }

  @Test func anAppCopyBelongsToOneSuitcase() throws {
    let setup = try Setup()
    try setup.mac.desktopData("Claude-client")
    let client = try setup.creator.add("Client", choice: .new).suitcase
    // Without the launcher, only the name shows which data the copy opens.
    try FileManager.default.removeItem(atPath: client.claude!.launcher!)
    let adoption = Adoption(found: setup.mac.find(), registry: try setup.registry())
    let old = try #require(adoption.added.first)
    #expect(old.claude?.desktopData == setup.mac.path("\(support)/Claude-client"))
    #expect(old.claude?.app == setup.mac.path("Applications/Claude.app"))
    #expect(adoption.assumed[old.id] == [.app])
    try adoption.save(to: setup.mac.locations.registry)
    _ = try setup.editor.remove(client.id, deleteData: false)
  }

  @Test func neverTakesTheMissingFolderOfAnotherSuitcase() throws {
    let setup = try Setup()
    let data = setup.mac.path("\(support)/Claude-Second")
    try Registry.update(setup.mac.locations.registry) {
      $0.suitcases[1].claude!.desktopData = data
    }
    // The next number can also be in use, by a folder that no suitcase has.
    try setup.mac.desktopData("Claude-second-2")
    #expect(throws: EditError.isShared(setup.mac.path("\(support)/Claude-second"))) {
      try setup.creator.add("Second", reuseData: true)
    }
    let second = try setup.creator.add("Second").suitcase
    #expect(second.claude!.desktopData == setup.mac.path("\(support)/Claude-second-3"))
    #expect(second.claude!.codeData == setup.mac.path("home/.claude-second-3"))
    #expect(try setup.registry().suitcases[1].claude!.desktopData == data)
  }

  @Test func acceptsTheLabelAfterTheUserDeletedTheData() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.editor.remove("second-job", deleteData: false)
    #expect(throws: Failure.self) { try setup.creator.add("Second Job") }
    for folder in ["\(support)/Claude-second-job", "home/.claude-second-job"] {
      try FileManager.default.removeItem(atPath: setup.mac.path(folder))
    }
    #expect(try setup.creator.add("Second Job").suitcase.id == "second-job")
    #expect(try setup.registry().removed == nil)
  }

  @Test func warnsIfRestoredDataSharesALogin() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try setup.mac.link("home/.claude-second-job/settings.json", to: "home/.claude/settings.json")
    _ = try setup.editor.remove("second-job", deleteData: false)
    try setup.mac.write("home/.claude/settings.json", #"{"apiKeyHelper": "x"}"#)
    let warnings = try setup.creator.add("Second Job", reuseData: true).warnings
    #expect(warnings.count == 1 && warnings[0].contains("apiKeyHelper"))
  }

  @Test func adoptUsesTheRecordOfARemovedSuitcase() throws {
    let setup = try Setup()
    try Registry.update(setup.mac.locations.registry) {
      $0.suitcases[1].claude!.codeData = nil
      $0.suitcases[1].label = "Home"
    }
    _ = try setup.editor.remove("personal", deleteData: false)
    let adopted = try Adoption(found: setup.mac.find(), registry: setup.registry()).added
    // The folder `.claude-personal` exists, but this suitcase did not use it.
    #expect(adopted.map(\.label) == ["Home"] && adopted[0].id == "personal")
    #expect(adopted[0].claude!.codeData == nil)
  }

  @Test func copiesTheTargetOfALinkedApp() throws {
    let setup = try Setup()
    try FileManager.default.moveItem(
      atPath: setup.mac.path("Applications/Claude.app"), toPath: setup.mac.path("Real.app"))
    try setup.mac.link("Applications/Claude.app", to: "Real.app")
    _ = try setup.creator.add("Second Job")
    #expect(setup.link(copy) == nil && setup.exists("\(copy)/Contents/Info.plist"))
  }

  @Test func warnsAboutLinksThatItCannotMake() throws {
    let setup = try Setup()
    _ = try SkillInstaller(registry: setup.registry(), locations: setup.mac.locations).install()
    _ = try setup.creator.add("Second Job", shared: ["CLAUDE.md"])
    _ = try setup.editor.remove("second-job", deleteData: false)
    try setup.mac.write("home/.claude-second-job/skills/suitcase/SKILL.md", "mine")
    try FileManager.default.moveItem(
      atPath: setup.mac.path("home/.claude"), toPath: setup.mac.path("home/moved"))
    for dryRun in [true, false] {
      let warnings = try setup.creator.add("Second Job", reuseData: true, dryRun: dryRun).warnings
      #expect(warnings.contains { $0.contains("skills/suitcase") }, "\(dryRun)")
      #expect(warnings.contains { $0.hasPrefix("Sharing:") }, "\(dryRun)")
    }
  }

  @Test func reservesTheLauncherOfAnotherSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try FileManager.default.removeItem(atPath: setup.mac.path(launcher))
    _ = try setup.editor.rename("second-job", to: "Acme")
    #expect(throws: EditError.isShared(setup.mac.path(launcher))) {
      try setup.creator.add("Second Job")
    }
    #expect(throws: EditError.isShared(setup.mac.path(launcher))) {
      try setup.editor.rename("personal", to: "Second Job")
    }
  }

  @Test func neverUsesTheOldLoginOfADeletedSuitcase() throws {
    var setup = try Setup()
    setup.logins = [".claude-client"]
    #expect(try setup.creator.add("Client").suitcase.id == "client-2")
  }

  @Test func adoptReservesTheIDsOfOtherLaunchers() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Side Job")
    _ = try setup.editor.rename("side-job", to: "Consulting")
    _ = try setup.editor.rename("work", to: "Side Job")
    let added = Adoption(found: setup.mac.find(), registry: Registry()).added
    #expect(added.first { $0.label == "Consulting" }?.id == "side-job")
    #expect(added.first { $0.claude!.isDefault }?.id == "side-job-2")
  }

  @Test func openReportsTheErrorsOfTheLauncher() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try setup.editor.open("second-job")
    setup.isSigned = false
    #expect(throws: Failure.self) { try setup.editor.open("second-job") }
    setup.isSigned = true
    setup.commands = ["\(setup.mac.path(copy))/Contents/MacOS/Claude"]
    #expect(throws: Failure.self) { try setup.editor.open("second-job") }
    setup.commands = []
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude-second-job"))
    #expect(throws: Failure.self) { try setup.editor.open("second-job") }
  }

  @Test func neverOpensTheLauncherOfAnotherSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Side Job")
    try FileManager.default.copyItem(
      atPath: setup.mac.path("home/Applications/Claude Side Job.app"),
      toPath: setup.mac.path("home/old.app"))
    _ = try setup.editor.rename("side-job", to: "Acme")
    _ = try setup.creator.add("Side Job")
    try setup.editor.open("side-job-2")
    let path = setup.mac.path("home/Applications/Claude Side Job.app")
    try FileManager.default.removeItem(atPath: path)
    try FileManager.default.moveItem(atPath: setup.mac.path("home/old.app"), toPath: path)
    #expect(throws: Failure.self) { try setup.editor.open("side-job-2") }
  }

  @Test func opensTheCopyWithoutTheOriginalApp() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try FileManager.default.removeItem(atPath: setup.mac.path("Applications/Claude.app"))
    try setup.editor.open("second-job")
    try AppCopy(
      kind: .claude, url: setup.mac.root.appending(path: copy),
      original: setup.mac.locations.original(.claude),
      probe: setup.probe
    ).prepare(icon: IconImage(letterOf: "S", on: .black, .white).nsImage)
    try FileManager.default.removeItem(atPath: setup.mac.path(copy))
    #expect(throws: Failure.self) { try setup.editor.open("second-job") }
  }

  @Test func previewShowsBrokenLinksAndSelectedFolders() throws {
    let setup = try Setup()
    try setup.mac.link("home/.claude/skills/gone", to: "nowhere")
    let preview = try setup.creator.add("Second Job", shared: ["skills"], dryRun: true)
    #expect(preview.warnings.count == 1 && preview.warnings[0].contains("gone"))
    let folder = setup.mac.path("home/.claude-client")
    try setup.mac.write(
      "home/.claude/settings.json", #"{"env": {"CLAUDE_CONFIG_DIR": "\#(folder)"}}"#)
    #expect(throws: EditError.isShared(folder)) { try setup.creator.add("Client", dryRun: true) }
  }

  @Test func refusesABrokenSharedFileInThePreview() throws {
    let setup = try Setup()
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude/CLAUDE.md"))
    try setup.mac.link("home/.claude/CLAUDE.md", to: "nowhere")
    #expect(throws: Failure.self) {
      try setup.creator.add("Second Job", shared: ["CLAUDE.md"], dryRun: true)
    }
  }

  @Test func refusesAnUnsignedAppInThePreview() throws {
    var setup = try Setup()
    setup.isSigned = false
    #expect(throws: Failure.self) { try setup.creator.add("Second Job", dryRun: true) }
  }

  @Test func refusesADamagedSharedFileInThePreview() throws {
    let setup = try Setup()
    try setup.mac.write("home/.claude/settings.json", "{")
    #expect(throws: Failure.self) {
      try setup.creator.add("Second Job", shared: ["settings.json"], dryRun: true)
    }
  }

  @Test func showsAnEqualAccountInThePreview() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    let account = #"{"oauthAccount": {"accountUuid": "one"}}"#
    try setup.mac.write("home/.claude.json", account)
    try setup.mac.write("home/.claude-second-job/.claude.json", account)
    _ = try setup.editor.remove("second-job", deleteData: false)
    let warnings = try setup.creator.add("Second Job", reuseData: true, dryRun: true).warnings
    #expect(warnings.count == 1 && warnings[0].hasPrefix("Account:"))
    #expect(try setup.creator.add("Other", dryRun: true).warnings.isEmpty)
  }

  @Test func neverGuessesTheCodeFolderOfARemovedSuitcase() throws {
    var setup = try Setup()
    try Registry.update(setup.mac.locations.registry) {
      $0.suitcases[1].claude!.codeData = nil
    }
    _ = try setup.editor.remove("personal", deleteData: false)
    setup.logins = [".claude-personal-2"]
    let suitcase = try setup.creator.add("Personal", reuseData: true).suitcase
    #expect(suitcase.id == "personal")
    #expect(suitcase.claude!.codeData == setup.mac.path("home/.claude-personal-3"))
  }

  @Test func theSkillOfTheToolDoesNotShowARule() throws {
    let setup = try Setup()
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude/skills/review"))
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude-personal/skills"))
    try setup.mac.write("home/.claude/skills/suitcase/SKILL.md")
    let personal = setup.mac.find().first { !$0.instance.isDefault }
    #expect(personal?.instance.sharing["skills"] == nil)
    #expect(personal?.instance.sharing["CLAUDE.md"] == .undecided)
  }

  @Test func bringsBackTheRulesWithTheSkillInstalled() throws {
    let setup = try Setup()
    _ = try SkillInstaller(registry: setup.registry(), locations: setup.mac.locations).install()
    _ = try setup.creator.add("Second Job", shared: ["skills"])
    _ = try setup.editor.remove("second-job", deleteData: false)
    try setup.mac.desktopData("Claude-second-job")
    // Without the record, the links show the rule.
    try Registry.update(setup.mac.locations.registry) { $0.removed = nil }
    let result = try setup.creator.add("Second Job", reuseData: true)
    #expect(result.suitcase.claude!.sharing["skills"] == .shared)
    #expect(result.warnings.isEmpty)
  }

  @Test func warnsIfASharedFileIsDifferent() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try setup.mac.write("home/.claude-second-job/CLAUDE.md", "my own")
    _ = try setup.editor.remove("second-job", deleteData: false)
    func add(dryRun: Bool) throws -> Creator.Result {
      try setup.creator.add(
        "Second Job", shared: ["CLAUDE.md", "skills"], reuseData: true, dryRun: dryRun)
    }
    #expect(try add(dryRun: true).warnings.map { $0.hasPrefix("CLAUDE.md") } == [true])
    let result = try add(dryRun: false)
    #expect(result.warnings.count == 1 && result.warnings[0].contains("CLAUDE.md"))
    #expect(setup.link("home/.claude-second-job/CLAUDE.md") == nil)
  }

  @Test func keepsTheSpellingOfReusedData() throws {
    let setup = try Setup()
    _ = try setup.editor.remove("personal", deleteData: false)
    let result = try setup.creator.add("personal", reuseData: true)
    #expect(result.suitcase.claude!.desktopData == setup.mac.path("\(support)/Claude-Personal"))
    // `adopt` must not find the same data again.
    #expect(try Adoption(found: setup.mac.find(), registry: setup.registry()).added.isEmpty)
  }

  @Test func neverUsesTheDataOfARegisteredSuitcase() throws {
    let setup = try Setup()
    try Registry.update(setup.mac.locations.registry) { registry in
      var old = registry.suitcases[1]
      // Then only the data can cause the refusal.
      old.claude!.launcher = nil
      registry.suitcases[1] = Suitcase(id: "home", label: "Home", claude: old.claude)
    }
    try FileManager.default.removeItem(
      atPath: setup.mac.path("\(support)/Claude Profiles/Claude Personal.app"))
    try FileManager.default.removeItem(
      atPath: setup.mac.path("home/Applications/Claude Personal.app"))
    #expect(throws: EditError.isShared(setup.mac.path("\(support)/Claude-Personal"))) {
      try setup.creator.add("Personal", reuseData: true)
    }
  }

  @Test func aRenameKeepsThePlanAndRemoveTakesBothApps() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    let original = LaunchPlan(info: setup.info(launcher))
    _ = try setup.editor.rename("second-job", to: "Acme")
    #expect(original != nil)
    #expect(LaunchPlan(info: setup.info("home/Applications/Claude Acme.app")) == original)
    _ = try setup.editor.setIcon(.color(IconColor.palette[5].color), of: "second-job")
    _ = try setup.editor.remove("second-job", deleteData: false)
    #expect(!setup.exists("home/Applications/Claude Acme.app") && !setup.exists(copy))
    #expect(setup.exists("\(support)/Claude-second-job"))
  }

  @Test func adoptFindsItAgainWithoutTheRegistry() throws {
    let setup = try Setup()
    let created = try setup.creator.add("Second Job").suitcase
    try setup.mac.desktopData("Claude-second-job")
    let found = Adoption(found: setup.mac.find(), registry: Registry()).added
    let suitcase = try #require(found.first { $0.id == created.id })
    #expect(suitcase.label == "Second Job")
    #expect(suitcase.claude!.app == created.claude!.app)
    #expect(suitcase.claude!.launcher == created.claude!.launcher)
    #expect(suitcase.claude!.codeData == created.claude!.codeData)
  }

  @Test func adoptReadsThePlanOfARenamedLauncher() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.editor.rename("second-job", to: "Acme")
    let expected = try setup.registry().suitcase("acme")
    try setup.mac.desktopData("Claude-second-job")
    // Without the launcher of the default suitcase, a guess would take this one.
    try FileManager.default.removeItem(atPath: setup.mac.path("home/Applications/Claude Work.app"))
    let found = Adoption(found: setup.mac.find(), registry: Registry()).added
    #expect(found.first { $0.claude!.isDefault }?.claude!.launcher == nil)
    let suitcase = try #require(found.first { $0.label == "Acme" })
    // A script can use the ID, so it stays the same.
    #expect(suitcase.id == "second-job")
    #expect(suitcase.claude!.launcher == expected.claude!.launcher)
    #expect(suitcase.claude!.app == expected.claude!.app)
    #expect(suitcase.claude!.desktopData == expected.claude!.desktopData)
    #expect(suitcase.claude!.codeData == expected.claude!.codeData)
  }

  @Test func adoptUsesTheExactCopyAndAnEmptyFolder() throws {
    let setup = try Setup()
    let created = try ["Team A", "Team.A"].map { try setup.creator.add($0).suitcase }
    // No start happened, so the data folders are empty.
    let found = Adoption(found: setup.mac.find(), registry: Registry()).added
    for suitcase in created {
      let match = try #require(found.first { $0.label == suitcase.label })
      #expect(match.claude!.app == suitcase.claude!.app)
      #expect(match.claude!.launcher == suitcase.claude!.launcher)
      #expect(match.claude!.codeData == suitcase.claude!.codeData)
    }
  }

  @Test func adoptRefusesAPlanWithAnUnrelatedFolder() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    try setup.mac.write("home/Documents/project/file")
    let plist = setup.mac.root.appending(path: "\(launcher)/Contents/Info.plist")
    var info = setup.info(launcher)
    var plan = try #require(info[LaunchPlan.key] as? [String: String])
    plan["codeData"] = setup.mac.path("home/Documents/project")
    info[LaunchPlan.key] = plan
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: plist)
    try setup.mac.desktopData("Claude-second-job")
    let found = setup.mac.find().first { $0.label == "second-job" }
    #expect(found?.instance.codeData == setup.mac.path("home/.claude-second-job"))
    // The launcher still opens the other folder. Thus, no suitcase gets it.
    #expect(!setup.mac.find().contains { $0.instance.launcher == setup.mac.path(launcher) })
  }

  @Test func adoptKeepsThePlannedCopyWhenItIsMissing() throws {
    let setup = try Setup()
    let created = try setup.creator.add("Second Job").suitcase
    try FileManager.default.removeItem(atPath: setup.mac.path(copy))
    let found = Adoption(found: setup.mac.find(), registry: Registry()).added
    #expect(found.first { $0.id == created.id }?.claude!.app == created.claude!.app)
  }

  // MARK: - App copy

  @Test func updatesOnlyAnOlderCopy() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    let appCopy = AppCopy(
      kind: .claude, url: setup.mac.root.appending(path: copy),
      original: setup.mac.locations.original(.claude),
      probe: setup.probe)
    let icon = try IconImage(letterOf: "S", on: .black, .white).nsImage
    try setup.mac.write("\(copy)/marker")
    try appCopy.prepare(icon: icon)
    #expect(setup.exists("\(copy)/marker"))
    // An update of the copy removes the icon, and the launcher restores it.
    try FileManager.default.removeItem(at: setup.mac.root.appending(path: "\(copy)/Icon\r"))
    try appCopy.prepare(icon: icon)
    #expect(setup.exists("\(copy)/Icon\r"))
    try setup.setVersion("10.0", of: "Applications/Claude.app")
    try appCopy.prepare(icon: icon)
    #expect(AppCopy.version(appCopy.url) == "10.0")
    #expect(!setup.exists("\(copy)/marker") && setup.exists("\(copy)/Icon\r"))
  }

  @Test func neverReplacesAnUnknownItemOrUsesABadSignature() throws {
    var setup = try Setup()
    let icon = try IconImage(letterOf: "S", on: .black, .white).nsImage
    func prepare(_ path: String) throws {
      try AppCopy(
        kind: .claude, url: setup.mac.root.appending(path: path),
        original: setup.mac.locations.original(.claude),
        probe: setup.probe
      ).prepare(icon: icon)
    }
    try setup.mac.link("home/link.app", to: "Applications/Claude.app")
    try setup.mac.write("home/other.app/file")
    #expect(throws: (any Error).self) { try prepare("home/link.app") }
    #expect(throws: (any Error).self) { try prepare("home/other.app") }
    #expect(setup.exists("home/other.app/file"))
    setup.isSigned = false
    // An older app from someone else must stay.
    try setup.setVersion("1.0", of: "home/old.app")
    try setup.mac.write("home/old.app/file")
    #expect(throws: (any Error).self) { try prepare("home/old.app") }
    #expect(setup.exists("home/old.app/file"))
    #expect(throws: (any Error).self) { try prepare("home/new.app") }
    #expect(!setup.exists("home/new.app"))
  }

  // MARK: - Launch plan

  @Test func choosesTheOpenProcessOfTheSuitcase() throws {
    let mac = try TemporaryMac()
    try mac.desktopData("Claude-second job")
    let data = mac.path("\(support)/Claude-second job")
    let plan = LaunchPlan(
      id: "s", original: "/Applications/Claude.app", app: "/Copies/Claude S.app", desktopData: data,
      codeData: "/code")
    let standard = "/Applications/Claude.app/Contents/MacOS/Claude"
    let own = "/Copies/Claude S.app/Contents/MacOS/Claude"
    #expect(plan.step(open: []) == .start)
    #expect(plan.step(open: [standard]) == .start)
    #expect(plan.step(open: [standard, "\(own) --user-data-dir=\(data)"]) == .show(1))
    #expect(plan.step(open: ["\(standard) --user-data-dir=\(data) --x"]) == .show(0))
    #expect(plan.step(open: [own]) == .quitFirst)
    #expect(plan.step(open: ["\(own) --user-data-dir=\(data)-other"]) == .quitFirst)
    #expect(LaunchPlan(info: [LaunchPlan.key: plan.values]) == plan)
    #expect(LaunchPlan(info: ["CFBundleName": "suitcase"]) == nil)
  }
}
