import AppKit
import Testing

@testable import SuitcaseKit

@Suite struct ChatGPTTests {
  private final class Opened: @unchecked Sendable { var paths: [String] = [] }

  private struct Setup {
    let mac: TemporaryMac
    var commands: [String] = []
    var codexFiles: [String] = []
    var logins: [String] = []
    /// The launchers with these names cannot be signed.
    var unsignable: String?
    let opened = Opened()

    /// Two Claude instances and the default ChatGPT app. The registry has only what `adopt` finds.
    init(claude: Bool = true, adopts: Bool = true) throws {
      mac = claude ? try .withTwoInstances() : try TemporaryMac()
      if claude {
        try mac.app("Applications/Claude.app", id: AgentApp.claude.bundleID, version: "2.0")
      }
      try mac.app("Applications/ChatGPT.app", id: AgentApp.chatgpt.bundleID, version: "26.1")
      try mac.write("\(ChatGPTTests.support)/Codex/Local Storage/leveldb/LOG")
      try mac.write("home/.codex/auth.json", "secret")
      try mac.write("program/suitcase", "--user-data-dir=")
      if adopts { try adoption().save(to: mac.locations.registry) }
    }

    var probe: SystemProbe {
      let (commands, codexFiles, logins) = (commands, codexFiles, logins)
      return SystemProbe(
        commandLines: { commands },
        isSigned: { app, kind in
          LaunchPlan.info(of: app)["CFBundleIdentifier"] as? String == kind.bundleID
        },
        hasLogin: { logins.contains($0.lastPathComponent) }, codexFiles: { codexFiles })
    }
    var actions: SystemActions {
      let (opened, unsignable, trash) = (opened, unsignable, mac.root.appending(path: "trash"))
      return SystemActions(
        discard: { item in
          let result = trash.appending(path: "\(UUID().uuidString)/\(item.lastPathComponent)")
          try FileManager.default.createPrivateFolder(result.deletingLastPathComponent())
          try FileManager.default.moveItem(at: item, to: result)
          return result
        },
        open: { app, _ in
          opened.paths.append(app.lastPathComponent)
          return true
        },
        sign: { app in
          let name = LaunchPlan.info(of: app)["CFBundleName"] as? String
          if let unsignable, name == unsignable { throw EditError.cannotSign(app.path) }
        }, register: { _ in })
    }
    var creator: Creator {
      Creator(
        locations: mac.locations, program: mac.root.appending(path: "program/suitcase"),
        probe: probe, actions: actions)
    }
    var editor: Editor { Editor(locations: mac.locations, probe: probe, actions: actions) }

    func registry() throws -> Registry { try Registry.load(from: mac.locations.registry) }
    func adoption() throws -> Adoption { Adoption(found: mac.find(), registry: try registry()) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: mac.path(path)) }
    /// Without the notice about the watch, which `WatchTests` examines.
    func diagnosis(_ id: String) throws -> Diagnosis {
      let full = try #require(
        Doctor(registry: registry(), locations: mac.locations, probe: probe).examine(only: id)
          .first)
      return Diagnosis(
        id: full.id, label: full.label, apps: full.apps,
        findings: full.findings.filter { $0.subject != WatchItem.subject })
    }
    func session(_ id: String, _ app: AgentApp? = nil, _ variables: [String: String] = [:]) throws
      -> TerminalSession
    {
      try TerminalSession(
        registry().suitcase(id), app: app, in: registry(), locations: mac.locations,
        probe: probe, environment: variables.merging(["PATH": mac.path("bin")]) { $1 })
    }
    /// Changes the sharing rules so that only ChatGPT can have a finding.
    func settleRules() throws {
      try Registry.update(mac.locations.registry) {
        for item in SetupItem.all { try $0.set(.separate, for: item.name, in: "personal") }
      }
    }
  }

  fileprivate static let support = "home/Library/Application Support"
  private let support = Self.support
  private let launcher = "home/Applications/ChatGPT Personal.app"
  private let copy = "\(Self.support)/ChatGPT Profiles/ChatGPT Personal.app"

  // MARK: - Registry

  @Test func keepsTheOldFormatUntilASuitcaseHasChatGPT() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let file = mac.locations.registry
    try Adoption(found: mac.find(), registry: Registry()).save(to: file)
    #expect(try String(contentsOf: file, encoding: .utf8).contains("\"version\" : 1"))

    let setup = try Setup()
    let text = try String(contentsOf: setup.mac.locations.registry, encoding: .utf8)
    #expect(text.contains("\"version\" : 2"))
    #expect(try setup.registry().suitcases[0].chatgpt?.kind == .chatgpt)
    #expect(!text.contains("secret"))
  }

  @Test func refusesASuitcaseWithoutAnApp() throws {
    let mac = try TemporaryMac()
    let file = mac.locations.registry
    try mac.write(
      "home/.config/agentsuitcase/profiles.json",
      #"{"version":1,"suitcases":[{"id":"a","label":"A"}]}"#)
    #expect(throws: RegistryError.unreadable(file)) { try Registry.load(from: file) }
  }

  // MARK: - Adopt

  @Test func putsTheDefaultAppInTheDefaultSuitcaseAndSaysSo() throws {
    let setup = try Setup(adopts: false)
    let adoption = try setup.adoption()
    #expect(adoption.added.map(\.id) == ["work", "personal"])
    let chatgpt = try #require(adoption.added[0].chatgpt)
    #expect(chatgpt.isDefault && chatgpt.codeData == setup.mac.path("home/.codex"))
    #expect(chatgpt.app == setup.mac.path("Applications/ChatGPT.app"))
    #expect(adoption.added[1].chatgpt == nil)
    #expect(adoption.assumed["work"]?.contains(.chatgpt) == true)
  }

  @Test func addsTheDefaultAppToARegistryThatExists() throws {
    let setup = try Setup(adopts: false)
    let old = Adoption(
      found: setup.mac.find().filter { $0.instance.kind == .claude }, registry: Registry())
    try old.save(to: setup.mac.locations.registry)
    let next = try setup.adoption()
    #expect(next.added.isEmpty && next.changed.map(\.id) == ["work"] && !next.isEmpty)
    try next.save(to: setup.mac.locations.registry)
    #expect(try setup.adoption().isEmpty)
  }

  @Test func movesTheDefaultAppToTheSuitcaseOfTheUser() throws {
    let setup = try Setup()
    var adoption = try setup.adoption()
    try adoption.placeChatGPT(in: "Personal")
    #expect(adoption.changed.map(\.id) == ["work", "personal"])
    try adoption.save(to: setup.mac.locations.registry)
    #expect(try setup.registry().suitcase("work").chatgpt == nil)
    #expect(try setup.registry().suitcase("personal").chatgpt?.isDefault == true)
    // A later run does not move it back.
    #expect(try setup.adoption().isEmpty)

    _ = try setup.creator.add("work", app: .chatgpt)
    var again = try setup.adoption()
    #expect(throws: Failure.self) { try again.placeChatGPT(in: "work") }
    #expect(throws: RuleError.self) { try again.placeChatGPT(in: "nobody") }
  }

  @Test func worksWithoutClaude() throws {
    let setup = try Setup(claude: false)
    #expect(try setup.registry().suitcases.map(\.id) == ["chatgpt"])
    let work = try setup.creator.add("Work", app: .chatgpt).suitcase
    #expect(work.claude == nil && work.chatgpt?.isDefault == false)
    #expect(try setup.diagnosis("work").findings.isEmpty)
    #expect(try setup.diagnosis("chatgpt").findings.isEmpty)
    #expect(throws: Failure.self) { try setup.creator.add("Work") }

    // A suitcase that loses its only app goes away.
    try setup.mac.desktopData("Claude")
    var adoption = try setup.adoption()
    #expect(adoption.added.map(\.id) == ["default"])
    try adoption.placeChatGPT(in: "default")
    #expect(adoption.emptied.map(\.id) == ["chatgpt"])
  }

  @Test func doesNotAskAboutChatGPTWhenClaudeJoins() throws {
    let setup = try Setup(claude: false)
    _ = try setup.creator.add("Work", app: .chatgpt)
    try setup.mac.desktopData("Claude")
    try setup.mac.app(
      "home/Applications/Claude Work.app", id: "com.example.work", program: "--user-data-dir=")
    let adoption = try setup.adoption()
    #expect(try adoption.registry.suitcase("work").claude?.isDefault == true)
    #expect(adoption.assumed["work"] == [.launcher])
  }

  @Test func ignoresTheOlderAppWithTheSameName() throws {
    let setup = try Setup(adopts: false)
    try setup.mac.app("Applications/ChatGPT.app", id: "com.openai.chat", version: "1")
    #expect(try setup.adoption().added[0].chatgpt?.app == nil)
    try setup.adoption().save(to: setup.mac.locations.registry)
    let error = #expect(throws: Failure.self) {
      try setup.creator.add("Personal", app: .chatgpt)
    }
    // OpenAI signed the older app, so a message about the signature would be wrong.
    #expect(error?.description.contains("with Codex") == true)
    #expect(error?.description.contains("signed") == false)
  }

  // MARK: - Add

  @Test func theWindowAddsChatGPTNextToDataThatNoSuitcaseHad() throws {
    let setup = try Setup()
    try setup.mac.write("home/.codex-client/auth.json", "mine")
    let client = try setup.creator.add("Client", choice: .new).suitcase
    #expect(client.claude?.codeData == setup.mac.path("home/.claude-client"))
    let both = try setup.creator.add(client.id, app: .chatgpt, choice: .existing).suitcase
    #expect(both.id == "client" && both.claude == client.claude)
    #expect(both.chatgpt?.codeData == setup.mac.path("home/.codex-client-2"))
    #expect(both.chatgpt?.desktopData == setup.mac.path("\(support)/ChatGPT-client-2"))
    #expect(
      try String(contentsOfFile: setup.mac.path("home/.codex-client/auth.json"), encoding: .utf8)
        == "mine")
  }

  @Test func explainsANameThatIsAnID() throws {
    let setup = try Setup()
    // The ID stays after a rename, so the message must explain it.
    _ = try setup.editor.rename("personal", to: "Home")
    let error = #expect(throws: Failure.self) {
      try setup.creator.add("Personal", app: .chatgpt, choice: .new)
    }
    #expect(error?.description.contains("Home had the name") == true)
  }

  @Test func addsChatGPTToASuitcaseThatExists() throws {
    let setup = try Setup()
    try setup.settleRules()
    let before = try setup.registry().suitcase("personal").claude
    let snapshot = try setup.mac.snapshot()
    _ = try setup.creator.add("Personal", app: .chatgpt, dryRun: true)
    // The window selects a suitcase by its ID. Without that suitcase, nothing new appears.
    for label in ["gone", "Personal"] {
      #expect(throws: Failure.self, "\(label)") {
        try setup.creator.add(label, app: .chatgpt, choice: .existing)
      }
    }
    // A new suitcase must not become a part of this one, also if its label is only the old ID.
    #expect(throws: EditError.self) {
      try setup.creator.add(" Personal ", app: .chatgpt, choice: .new)
    }
    #expect(try setup.mac.snapshot() == snapshot)

    let result = try setup.creator.add("personal", app: .chatgpt, choice: .existing)
    #expect(result.warnings.isEmpty)
    #expect(result.changes.last == "Add ChatGPT to Personal in the registry.")
    let suitcase = try setup.registry().suitcase("personal")
    #expect(suitcase == result.suitcase && suitcase.claude == before)
    let chatgpt = try #require(suitcase.chatgpt)
    #expect(chatgpt.app == setup.mac.path(copy) && chatgpt.launcher == setup.mac.path(launcher))
    #expect(chatgpt.desktopData == setup.mac.path("\(support)/ChatGPT-personal"))
    #expect(chatgpt.codeData == setup.mac.path("home/.codex-personal"))
    #expect(chatgpt.sharing.isEmpty)
    #expect(try setup.registry().suitcases.count == 2)
    #expect(try setup.diagnosis("personal").findings.filter { $0.app == .chatgpt }.isEmpty)

    let info = LaunchPlan.info(of: setup.mac.root.appending(path: launcher))
    #expect(
      info["CFBundleIdentifier"] as? String == "com.agentsuitcase.launcher.chatgpt.personal")
    let plan = try #require(LaunchPlan(info: info))
    let claude = try #require(suitcase.claude)
    #expect(plan.opens(chatgpt) && !plan.opens(claude))
    #expect(plan.arguments == ["--user-data-dir=\(chatgpt.desktopData)"])
    #expect(
      plan.environment == [
        "CODEX_HOME": chatgpt.codeData, "CODEX_ELECTRON_USER_DATA_PATH": chatgpt.desktopData,
        "CODEX_SPARKLE_ENABLED": "false",
      ])
    #expect(throws: EditError.labelInUse("Personal")) {
      try setup.creator.add("Personal", app: .chatgpt)
    }
  }

  @Test func addsClaudeToASuitcaseWithChatGPT() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let client = try setup.creator.add("Client").suitcase
    #expect(client.id == "client" && client.instances.map(\.kind) == [.claude, .chatgpt])
    #expect(client.claude?.codeData == setup.mac.path("home/.claude-client"))
    #expect(try setup.diagnosis("client").counts == [])
  }

  @Test func neverGivesAnOldLoginToASuitcaseThatExists() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    setup.logins = [".claude-client"]
    let client = try setup.creator.add("Client").suitcase
    #expect(client.id == "client")
    #expect(client.claude?.codeData == setup.mac.path("home/.claude-client-2"))
  }

  @Test func sharesOnlyItemsOfClaude() throws {
    let setup = try Setup()
    #expect(throws: Failure.self) {
      try setup.creator.add("Personal", app: .chatgpt, shared: ["skills"])
    }
    _ = try setup.creator.add("Client", app: .chatgpt)
    #expect(throws: RuleError.hasNoClaude("Client")) {
      try Registry.update(setup.mac.locations.registry) {
        try $0.set(.shared, for: "skills", in: "client")
      }
    }
  }

  @Test func removesEverythingIfTheLauncherFails() throws {
    var setup = try Setup()
    let before = try setup.mac.snapshot()
    setup.unsignable = "ChatGPT Personal"
    #expect(throws: EditError.self) { try setup.creator.add("Personal", app: .chatgpt) }
    let added = Set(try setup.mac.snapshot().keys).subtracting(before.keys)
    // Only the empty parent folders stay.
    #expect(added.allSatisfy { !$0.contains("ersonal") })
    #expect(try setup.registry().suitcase("personal").chatgpt == nil)
  }

  @Test func findsBothAppsAfterTheRegistryIsLost() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.creator.add("Second Job", app: .chatgpt)
    _ = try setup.creator.add("Client", app: .chatgpt)
    let registry = try setup.registry()
    try FileManager.default.removeItem(at: setup.mac.locations.registry)
    let found = try setup.adoption().registry
    for id in ["second-job", "client"] {
      let (old, new) = (try registry.suitcase(id), try found.suitcase(id))
      #expect(new.label == old.label && new.chatgpt == old.chatgpt)
      #expect(new.claude?.codeData == old.claude?.codeData)
    }
    #expect(found.suitcases.count == registry.suitcases.count)
  }

  // MARK: - Change

  @Test func renamesBothLaunchersOrNone() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Client")
    _ = try setup.creator.add("Client", app: .chatgpt)
    let registry = try setup.registry()
    setup.unsignable = "ChatGPT Agency"
    #expect(throws: EditError.self) { try setup.editor.rename("client", to: "Agency") }
    #expect(try setup.registry() == registry)
    for name in ["Claude", "ChatGPT"] {
      #expect(setup.exists("home/Applications/\(name) Client.app/Contents/Info.plist"))
      #expect(!setup.exists("home/Applications/\(name) Agency.app"))
    }

    setup.unsignable = nil
    _ = try setup.editor.rename("client", to: "Agency")
    let agency = try setup.registry().suitcase("agency")
    #expect(agency.id == "client")
    #expect(agency.claude?.launcher == setup.mac.path("home/Applications/Claude Agency.app"))
    #expect(agency.chatgpt?.launcher == setup.mac.path("home/Applications/ChatGPT Agency.app"))
    #expect(!setup.exists("home/Applications/ChatGPT Client.app"))
  }

  @Test func changesTheIconOfOneAppOrBoth() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client")
    _ = try setup.creator.add("Client", app: .chatgpt)
    #expect(try setup.editor.setIcon(.color(red), of: "client").count == 4)
    #expect(try setup.editor.setIcon(.color(red), of: "client", app: .chatgpt).count == 2)
    func icon(_ name: String) throws -> Data {
      try Data(
        contentsOf: setup.mac.root.appending(
          path: "home/Applications/\(name) Client.app/Contents/Resources/Profile.icns"))
    }
    // The Dock must show which app is which.
    #expect(try icon("Claude") != icon("ChatGPT"))
  }

  @Test func removesOneAppAndBringsItBack() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Personal", app: .chatgpt)
    let before = try setup.registry().suitcase("personal")
    try setup.mac.write("home/.codex-personal/installation_id", "1")
    _ = try setup.editor.remove("personal", app: .chatgpt, deleteData: false)
    #expect(try setup.registry().suitcase("personal").instances == [before.claude])
    #expect(!setup.exists(launcher) && !setup.exists(copy))
    #expect(setup.exists("home/.codex-personal/installation_id"))
    #expect(throws: EditError.hasNoApp("Personal", .chatgpt)) {
      try setup.editor.remove("personal", app: .chatgpt, deleteData: false)
    }

    // The label can change before the app returns.
    _ = try setup.editor.rename("personal", to: "Home")
    #expect(throws: Failure.self) { try setup.creator.add("Home", app: .chatgpt) }
    let after = try setup.creator.add("Home", app: .chatgpt, reuseData: true).suitcase
    #expect(after.id == "personal" && after.chatgpt?.codeData == before.chatgpt?.codeData)
    #expect(try setup.registry().removed == nil)
  }

  @Test func remembersBothAppsOfARemovedSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client")
    _ = try setup.creator.add("Client", app: .chatgpt)
    let before = try setup.registry().suitcase("client")
    _ = try setup.editor.remove("client", deleteData: false)
    #expect(try setup.registry().suitcases.count == 2)
    #expect(throws: Failure.self) { try setup.creator.add("Client", app: .chatgpt) }
    _ = try setup.creator.add("Client", app: .chatgpt, reuseData: true)
    // The data of Claude still belongs to the removed suitcase.
    #expect(throws: Failure.self) { try setup.creator.add("Client") }
    let after = try setup.creator.add("Client", reuseData: true).suitcase
    #expect(after.id == before.id && after.chatgpt?.codeData == before.chatgpt?.codeData)
    #expect(after.claude?.codeData == before.claude?.codeData)
    #expect(try setup.registry().removed == nil)
  }

  @Test func neverRemovesTheDefaultApp() throws {
    let setup = try Setup()
    var adoption = try setup.adoption()
    try adoption.placeChatGPT(in: "personal")
    try adoption.save(to: setup.mac.locations.registry)
    #expect(throws: EditError.isDefault("Personal", .chatgpt, removable: .claude)) {
      try setup.editor.remove("personal", deleteData: true)
    }
    #expect(throws: EditError.self) {
      try setup.editor.remove("personal", app: .chatgpt, deleteData: true)
    }
    _ = try setup.editor.remove("personal", app: .claude, deleteData: false)
    #expect(try setup.registry().suitcase("personal").instances.map(\.kind) == [.chatgpt])
  }

  @Test func keepsTheDataWhileCodexUsesIt() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Personal", app: .chatgpt)
    let folder = PathWalk(URL(filePath: setup.mac.path("home/.codex-personal"))).realPath
    setup.codexFiles = [folder + "/logs_2.sqlite"]
    #expect(throws: EditError.hasSession("Personal", .chatgpt)) {
      try setup.editor.remove("personal", app: .chatgpt, deleteData: true)
    }
    setup.codexFiles = [folder + "-other/logs_2.sqlite"]
    setup.commands = [setup.mac.path("home/.codex-personal/computer-use/Helper")]
    #expect(throws: EditError.isOpen("Personal")) {
      try setup.editor.remove("personal", app: .chatgpt, deleteData: true)
    }
    setup.commands = []
    _ = try setup.editor.remove("personal", app: .chatgpt, deleteData: true)
    #expect(!setup.exists("home/.codex-personal") && setup.exists("home/.codex/auth.json"))
  }

  // MARK: - Open and check

  @Test func opensBothAppsAndReportsAFailure() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Personal", app: .chatgpt)
    try setup.editor.open("personal")
    #expect(setup.opened.paths == ["Claude Personal.app", "ChatGPT Personal.app"])
    try setup.editor.open("personal", app: .chatgpt)
    #expect(setup.opened.paths.last == "ChatGPT Personal.app")
    try setup.editor.open("work", app: .chatgpt)
    #expect(setup.opened.paths.last == "ChatGPT.app")

    setup.opened.paths = []
    try FileManager.default.removeItem(
      atPath: setup.mac.path("home/Applications/Claude Personal.app"))
    #expect(throws: Failure.self) { try setup.editor.open("personal") }
    #expect(setup.opened.paths == ["ChatGPT Personal.app"])
    #expect(throws: EditError.hasNoApp("Client", .claude)) {
      _ = try setup.creator.add("Client", app: .chatgpt)
      try setup.editor.open("client", app: .claude)
    }
  }

  @Test func showsWhichAppIsOpen() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Personal", app: .chatgpt)
    let data = setup.mac.path("\(support)/ChatGPT-personal")
    setup.commands = [
      "\(setup.mac.path(copy))/Contents/MacOS/ChatGPT --user-data-dir=\(data)",
      "\(setup.mac.path("Applications/ChatGPT.app"))/Contents/MacOS/ChatGPT",
    ]
    #expect(
      try setup.diagnosis("personal").apps
        == [.init(app: .claude, isOpen: false), .init(app: .chatgpt, isOpen: true)])
    #expect(try setup.diagnosis("work").apps.last == .init(app: .chatgpt, isOpen: true))

    // The Dock can start the copy without the flag.
    setup.commands = ["\(setup.mac.path(copy))/Contents/MacOS/ChatGPT"]
    let wrong = try setup.diagnosis("personal").findings.filter { $0.app == .chatgpt }
    #expect(wrong.map(\.title) == ["ChatGPT app"] && wrong[0].level == .problem)
  }

  @Test func reportsASharedLogin() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Personal", app: .chatgpt)
    try setup.mac.link("home/.codex-personal/auth.json", to: "home/.codex/auth.json")
    let found = try setup.diagnosis("personal").findings.filter { $0.app == .chatgpt }
    #expect(found.map(\.title) == ["ChatGPT account"])
  }

  @Test func readsTheFirstLaunchersAsClaude() throws {
    let values = [
      "id": "a", "original": "/A.app", "app": "/B.app", "desktopData": "/d", "codeData": "/c",
    ]
    let plan = try #require(LaunchPlan(info: [LaunchPlan.key: values]))
    #expect(plan.kind == .claude && plan.environment == ["CLAUDE_CONFIG_DIR": "/c"])
    #expect(LaunchPlan(info: [LaunchPlan.key: values.merging(["kind": "other"]) { $1 }]) == nil)
  }

  // MARK: - Terminal

  @Test func runsCodexWithTheFolderOfTheSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.creator.add("Personal", app: .chatgpt)
    #expect(throws: Failure.self) { try setup.session("client") }
    // The ChatGPT app contains the program.
    let bundled = "Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
    for path in [bundled, "bin/claude"] {
      try setup.mac.write(path)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: setup.mac.path(path))
    }
    let variables = ["OPENAI_API_KEY": "x", "CODEX_HOME": "/other", "LANG": "en"]
    let client = try setup.session("client", nil, variables)
    #expect(client.program.path == setup.mac.path(bundled))
    #expect(client.environment["CODEX_HOME"] == setup.mac.path("home/.codex-client"))
    #expect(client.environment["OPENAI_API_KEY"] == nil && client.environment["LANG"] == "en")

    // The copy also contains the program.
    let original = setup.mac.path("Applications/ChatGPT.app")
    try FileManager.default.moveItem(atPath: original, toPath: original + ".old")
    let copied = "\(support)/ChatGPT Profiles/ChatGPT Client.app"
    try setup.mac.write("\(copied)/Contents/Resources/codex-cli/bin/codex")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: setup.mac.path("\(copied)/Contents/Resources/codex-cli/bin/codex"))
    #expect(try setup.session("client").program.path.contains("ChatGPT Profiles"))
    try FileManager.default.moveItem(atPath: original + ".old", toPath: original)

    // Never run a program from an app that OpenAI did not sign.
    try setup.mac.app(copied, id: "com.example.other")
    try FileManager.default.moveItem(atPath: original, toPath: original + ".old")
    #expect(throws: Failure.self) { try setup.session("client") }
    try FileManager.default.moveItem(atPath: original + ".old", toPath: original)

    // The default folder needs no variable.
    #expect(try setup.session("work", .chatgpt, variables).environment["CODEX_HOME"] == nil)
    // With two agents, the user must choose.
    #expect(throws: Failure.self) { try setup.session("personal") }
    let claude = try setup.session("personal", .claude, variables)
    #expect(claude.program.path == setup.mac.path("bin/claude"))
    #expect(claude.environment["CODEX_HOME"] == nil)
    #expect(claude.environment["OPENAI_API_KEY"] == "x")
  }

  // MARK: - Mixed accounts

  @Test func ignoresALauncherThatOpensAnotherFolder() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let app = setup.mac.root.appending(path: "home/Applications/ChatGPT Client.app")
    var info = LaunchPlan.info(of: app)
    var plan = try #require(info[LaunchPlan.key] as? [String: String])
    try setup.mac.write("home/Documents/note.txt")
    plan["desktopData"] = setup.mac.path("home/Documents")
    info[LaunchPlan.key] = plan
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: app.appending(path: "Contents/Info.plist"))
    try FileManager.default.removeItem(at: setup.mac.locations.registry)
    #expect(try setup.adoption().registry.instances.filter { $0.kind == .chatgpt }.count == 1)
  }

  @Test func keepsARemovedAppAwayFromASuitcaseWithItsOldName() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.editor.rename("client", to: "Agency")
    _ = try setup.editor.remove("agency", deleteData: false)
    #expect(try setup.creator.add("Client").suitcase.id == "client-2")
    let client = try setup.creator.add("Client", app: .chatgpt).suitcase
    #expect(client.chatgpt?.codeData == setup.mac.path("home/.codex-client-2"))
    let agency = try setup.creator.add("Agency", app: .chatgpt, reuseData: true).suitcase
    #expect(agency.chatgpt?.codeData == setup.mac.path("home/.codex-client"))
  }

  @Test func givesBothAppsOfOneLabelTheSameID() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.editor.remove("client", deleteData: false)
    #expect(try setup.creator.add("Client").suitcase.id == "client")
    let client = try setup.creator.add("Client", app: .chatgpt, reuseData: true).suitcase
    #expect(client.id == "client" && client.instances.count == 2)
  }

  @Test func warnsAboutTheLoginOfALaterSuitcase() throws {
    let setup = try Setup()
    var adoption = try setup.adoption()
    try adoption.placeChatGPT(in: "personal")
    try adoption.save(to: setup.mac.locations.registry)
    _ = try setup.creator.add("Work", app: .chatgpt)
    _ = try setup.editor.remove("work", app: .chatgpt, deleteData: false)
    try setup.mac.link("home/.codex-work/auth.json", to: "home/.codex/auth.json")
    let result = try setup.creator.add("Work", app: .chatgpt, reuseData: true)
    #expect(result.warnings.contains { $0.contains("ChatGPT account") })
  }

  @Test func keepsAnOlderLauncherAndChatGPTTogether() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Personal", app: .chatgpt)
    _ = try setup.creator.add("Client", app: .chatgpt)
    let registry = try setup.registry()
    try FileManager.default.removeItem(at: setup.mac.locations.registry)
    let found = try setup.adoption().registry
    #expect(Set(found.suitcases.map(\.id)) == ["work", "personal", "client"])
    #expect(try found.suitcase("personal").chatgpt == registry.suitcase("personal").chatgpt)
    #expect(try found.suitcase("personal").claude?.isDefault == false)
  }

  @Test func addsAPathThatWasMissing() throws {
    let setup = try Setup(adopts: false)
    try setup.mac.app("Applications/ChatGPT.app", id: "com.openai.chat", version: "1")
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex"))
    var adoption = try setup.adoption()
    try adoption.placeChatGPT(in: "personal")
    try adoption.save(to: setup.mac.locations.registry)
    try setup.mac.app("Applications/ChatGPT.app", id: AgentApp.chatgpt.bundleID, version: "26")
    try setup.mac.write("home/.codex/installation_id")
    let next = try setup.adoption()
    #expect(next.changed.map(\.id) == ["personal"])
    let chatgpt = try next.registry.suitcase("personal").chatgpt
    #expect(chatgpt?.app == setup.mac.path("Applications/ChatGPT.app"))
    #expect(chatgpt?.codeData == setup.mac.path("home/.codex"))
  }

  @Test func protectsTheDefaultFolderThatCodexCreatesLater() throws {
    let setup = try Setup(adopts: false)
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex"))
    try setup.adoption().save(to: setup.mac.locations.registry)
    #expect(try setup.diagnosis("work").findings.isEmpty)
    try setup.mac.write("bin/codex")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: setup.mac.path("bin/codex"))
    #expect(try setup.session("work", .chatgpt).environment["CODEX_HOME"] == nil)

    _ = try setup.creator.add("Client", app: .chatgpt)
    try setup.mac.write("home/.codex-client/sessions/a.jsonl")
    try setup.mac.link("home/.codex/sessions", to: "home/.codex-client/sessions")
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    #expect(try setup.diagnosis("client").findings.map(\.title) == ["ChatGPT memory"])
  }

  @Test(arguments: [
    // A link to a folder or a file, in one of the two suitcases.
    [("home/.codex-beta/sessions/2026/12", "home/.codex-alpha/sessions/2026/12")],
    [("home/.codex-alpha/sessions/2026/11", "home/.codex-beta/sessions/2026/11")],
    [("home/.codex-beta/sessions/b.jsonl", "home/.codex-alpha/sessions/2026/12/a.jsonl")],
    [("home/.codex-beta/archived_sessions", "home/.codex-alpha/sessions")],
    // Both suitcases have a link to a different folder.
    [
      ("home/.codex-alpha/sessions/old", "home/disk"),
      ("home/.codex-beta/sessions/old", "home/disk"),
    ],
  ]) func findsALinkInsideTheChats(links: [(String, String)]) throws {
    let setup = try Setup()
    _ = try setup.creator.add("Alpha", app: .chatgpt)
    _ = try setup.creator.add("Beta", app: .chatgpt)
    try setup.mac.write("home/.codex-alpha/sessions/2026/12/a.jsonl")
    try setup.mac.write("home/.codex-beta/sessions/2026/11/b.jsonl")
    try setup.mac.write("home/disk/c.jsonl")
    // A link that stays in the suitcase is correct.
    try setup.mac.link("home/.codex-beta/sessions/latest", to: "home/.codex-beta/sessions/2026")
    #expect(try setup.diagnosis("beta").findings.isEmpty)
    for (link, target) in links { try setup.mac.link(link, to: target) }
    #expect(try setup.diagnosis("beta").findings.map(\.title) == ["ChatGPT memory"])
  }

  @Test func reportsAChatFolderThatItCannotRead() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Alpha", app: .chatgpt)
    try setup.mac.write("home/.codex-alpha/sessions/2026/a.jsonl")
    let folder = setup.mac.path("home/.codex-alpha/sessions/2026")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
    }
    #expect(try setup.diagnosis("alpha").findings.map(\.title) == ["ChatGPT memory"])
    // The other suitcase has no problem.
    #expect(try setup.diagnosis("work").findings.isEmpty)

    // A link that goes through this folder has the same result.
    _ = try setup.creator.add("Beta", app: .chatgpt)
    try setup.mac.write("home/.codex-beta/sessions/b.jsonl")
    try setup.mac.link(
      "home/.codex-beta/sessions/a.jsonl", to: "home/.codex-alpha/sessions/2026/a.jsonl")
    #expect(try setup.diagnosis("beta").findings.map(\.title) == ["ChatGPT memory"])
  }

  @Test func reportsAChatFolderOfARemovedSuitcaseOnce() throws {
    let setup = try Setup()
    for name in ["Alpha", "Beta"] { _ = try setup.creator.add(name, app: .chatgpt) }
    try setup.mac.write("home/.codex-alpha/sessions/2026/a.jsonl")
    _ = try setup.editor.remove("alpha", deleteData: false)
    let folder = setup.mac.path("home/.codex-alpha/sessions/2026")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
    }
    func findings(in registry: Registry? = nil) throws -> [Finding] {
      try Doctor(
        registry: registry ?? setup.registry(), locations: setup.mac.locations, probe: setup.probe
      ).examine().flatMap(\.findings)
        .filter { $0.app == .chatgpt && $0.subject != WatchItem.subject }
    }
    #expect(try findings().map(\.title) == ["ChatGPT memory"])
    #expect(try findings().first?.message.hasPrefix("Alpha (removed): ") == true)
    // A report of one suitcase also shows it, because that check is not complete.
    #expect(try setup.diagnosis("beta").findings.map(\.title) == ["ChatGPT memory"])

    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
    #expect(try findings().isEmpty)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)

    // The default folder is not registered now, and it is a link to the same folder.
    var registry = try setup.registry()
    let index = try registry.index(of: "work")
    registry.suitcases[index].chatgpt = nil
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex"))
    try setup.mac.link("home/.codex", to: "home/.codex-alpha")
    let linked = try findings(in: registry).filter {
      $0.message.contains("cannot read a chat folder")
    }
    #expect(linked.count == 1)
  }

  @Test func theLauncherFindsTheRegistryOfTheShell() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let launcher = setup.mac.root.appending(path: "home/Applications/ChatGPT Client.app")
    let plan = try #require(LaunchPlan(info: LaunchPlan.info(of: launcher)))
    // Finder has a different value than the shell.
    let finder = Locations(
      home: setup.mac.locations.home, applications: setup.mac.locations.applications,
      configHome: setup.mac.root.appending(path: "home/other"))
    let stored = setup.mac.locations.registry.path
    func registries(_ plan: LaunchPlan) throws -> [String] {
      try plan.places(from: finder).map(\.registry.path)
    }
    #expect(try registries(plan) == [stored])

    // A registry that the launcher cannot read stops the launch.
    let folder = setup.mac.locations.registry.deletingLastPathComponent()
    let files = FileManager.default
    try files.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
    let isReadable =
      (try? plan.places(from: finder).map { try Registry.load(from: $0.registry) }) != nil
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    #expect(!isReadable)
    var disk = plan
    disk.configHome = "/Volumes/No Such Disk/config"
    #expect(throws: Failure.self) { try disk.places(from: finder) }
    disk.configHome = setup.mac.path("home/linked")
    try setup.mac.write("home/linked/agentsuitcase/note")
    try files.createSymbolicLink(
      atPath: setup.mac.path("home/linked/agentsuitcase/profiles.json"),
      withDestinationPath: "/Volumes/No Such Disk/profiles.json")
    #expect(throws: Failure.self) { try disk.places(from: finder) }

    // The window can have its own registry, which can also show a shared login.
    try setup.mac.write("home/other/agentsuitcase/profiles.json", "{}")
    #expect(try registries(plan) == [stored, finder.registry.path])
    // The user moved the registry.
    try FileManager.default.removeItem(at: setup.mac.locations.registry)
    #expect(try registries(plan) == [finder.registry.path])
    // An older launcher does not store the folder.
    var old = plan
    old.configHome = nil
    #expect(try registries(old) == [finder.registry.path])
    #expect(LaunchPlan(info: [LaunchPlan.key: old.values]) == old)
  }

  @Test func aBrokenRegistryLinkStopsTheLauncher() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let launcher = setup.mac.root.appending(path: "home/Applications/ChatGPT Client.app")
    let plan = try #require(LaunchPlan(info: LaunchPlan.info(of: launcher)))
    let registry = setup.mac.locations.registry
    try FileManager.default.removeItem(at: registry)
    try FileManager.default.createSymbolicLink(
      atPath: registry.path, withDestinationPath: "/Volumes/No Such Disk/profiles.json")
    // An empty registry would hide a shared login.
    #expect(throws: RegistryError.brokenLink(registry.path)) {
      for place in try plan.places(from: setup.mac.locations) {
        try plan.checkLogin(in: Registry.load(from: place.registry), place)
      }
    }
  }

  @Test func asksWhichRemovedAccountReturns() throws {
    let setup = try Setup()
    for name in ["Alpha", "Beta"] {
      let id = try setup.creator.add(name, app: .chatgpt).suitcase.id
      _ = try setup.editor.rename(id, to: "Client")
      _ = try setup.editor.remove(id, deleteData: false)
    }
    // The new suitcase must not take the ID of one of them.
    #expect(try setup.creator.add("Client").suitcase.id == "client")
    #expect(throws: RuleError.ambiguousLabel("Client", ids: ["alpha", "beta"])) {
      try setup.creator.add("Client", app: .chatgpt, reuseData: true)
    }
    let client = try setup.creator.add("beta", app: .chatgpt, reuseData: true).suitcase
    #expect(client.id == "client" && client.claude != nil)
    #expect(client.chatgpt?.codeData == setup.mac.path("home/.codex-beta"))
    #expect(try setup.registry().removed?.map(\.id) == ["alpha"])

    // Each record keeps its own ID, so that no account returns in place of another one.
    _ = try setup.editor.remove("client", app: .chatgpt, deleteData: false)
    _ = try setup.creator.add("alpha", app: .chatgpt, reuseData: true)
    _ = try setup.editor.remove("client", app: .chatgpt, deleteData: false)
    let removed = try #require(try setup.registry().removed)
    #expect(removed.map(\.id) == ["client", "client-2"])
    #expect(throws: RuleError.ambiguousLabel("Client", ids: ["client", "client-2"])) {
      try setup.creator.add("Client", app: .chatgpt, reuseData: true)
    }
    let alpha = try setup.creator.add("client-2", app: .chatgpt, reuseData: true).suitcase
    #expect(alpha.id == "client" && alpha.chatgpt?.codeData == setup.mac.path("home/.codex-alpha"))
  }

  @Test func skipsAFolderWithTheNumberOfAnotherID() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    setup.logins = [".claude-client"]
    _ = try setup.creator.add("Client")
    let second = try setup.creator.add("Client 2").suitcase
    #expect(second.claude?.codeData == setup.mac.path("home/.claude-client-2-2"))

    // An existing suitcase keeps its ID, but not the folder with that number.
    _ = try setup.creator.add("Agency", app: .chatgpt)
    _ = try setup.creator.add("Agency 2", app: .chatgpt)
    setup.logins = [".claude-agency"]
    _ = try setup.creator.add("Agency")
    let agency = try setup.creator.add("Agency 2").suitcase
    #expect(agency.id == "agency-2")
    #expect(agency.claude?.codeData == setup.mac.path("home/.claude-agency-2-2"))

    // A removed instance keeps its folder.
    _ = try setup.creator.add("Studio", app: .chatgpt)
    _ = try setup.creator.add("Studio 2", app: .chatgpt)
    setup.logins = [".claude-studio"]
    _ = try setup.creator.add("Studio")
    _ = try setup.editor.remove("studio", app: .claude, deleteData: false)
    let studio = try setup.creator.add("Studio 2").suitcase
    #expect(studio.claude?.codeData == setup.mac.path("home/.claude-studio-2-2"))
  }

  @Test func aRemovedAppStaysWithItsRenamedSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.creator.add("Second Job", app: .chatgpt)
    _ = try setup.editor.remove("second-job", app: .chatgpt, deleteData: false)
    _ = try setup.editor.rename("second-job", to: "Agency")
    let other = try setup.creator.add("Second Job").suitcase.id
    #expect(other == "second-job-2")
    #expect(throws: Failure.self) {
      try setup.creator.add(other, app: .chatgpt, reuseData: true)
    }
    let agency = try setup.creator.add("Agency", app: .chatgpt, reuseData: true).suitcase
    #expect(agency.chatgpt?.codeData == setup.mac.path("home/.codex-second-job"))
  }

  @Test func neverOpensAnAppInPlaceOfTheLauncher() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let launcher = "home/Applications/ChatGPT Client.app"
    try FileManager.default.removeItem(atPath: setup.mac.path(launcher))
    try setup.mac.app(launcher, id: AgentApp.chatgpt.bundleID)
    #expect(throws: Failure.self) { try setup.editor.open("client", app: .chatgpt) }
    #expect(setup.opened.paths.isEmpty)
  }

  @Test func aNewDefaultClaudeDoesNotJoinACopyWithTheNameDefault() throws {
    let setup = try Setup()
    try FileManager.default.removeItem(atPath: setup.mac.path("home/Applications/Claude Work.app"))
    _ = try setup.creator.add("Default", app: .chatgpt)
    // The registry has only the ChatGPT instances.
    try Registry.update(setup.mac.locations.registry) { registry in
      for index in registry.suitcases.indices { registry.suitcases[index].claude = nil }
      registry.suitcases.removeAll { $0.instances.isEmpty }
    }
    let registry = try setup.adoption().registry
    let copy = try #require(registry.suitcases.first { $0.chatgpt?.isDefault == false })
    #expect(copy.claude == nil)
    #expect(registry.standard(.claude) != nil)
  }

  @Test func protectsLinksInTheDataOfARemovedApp() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.creator.add("Agency", app: .chatgpt)
    try setup.mac.write("home/.codex-client/sessions/a.jsonl")
    try setup.mac.link("home/.codex-agency/sessions", to: "home/.codex-client/sessions")
    _ = try setup.editor.remove("agency", deleteData: false)
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    #expect(setup.exists("home/.codex-client/sessions/a.jsonl"))
  }

  @Test func neverRestoresIntoADifferentSuitcase() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client A")
    _ = try setup.creator.add("Client A", app: .chatgpt)
    _ = try setup.editor.remove("client-a", app: .chatgpt, deleteData: false)
    _ = try setup.editor.rename("client-a", to: "Agency")
    _ = try setup.creator.add("Other", app: .chatgpt)
    _ = try setup.editor.rename("other", to: "Client A")
    #expect(throws: EditError.labelInUse("Client A")) {
      try setup.creator.add("Client A", app: .chatgpt, reuseData: true)
    }
  }

  @Test(arguments: [true, false]) func neverStartsCodexWithAnotherLogin(isRegistered: Bool) throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    if !isRegistered {
      try Registry.update(setup.mac.locations.registry) { registry in
        let index = try #require(registry.suitcases.firstIndex { $0.chatgpt?.isDefault == true })
        registry.suitcases[index].chatgpt = nil
      }
    }
    try setup.mac.write("bin/codex")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: setup.mac.path("bin/codex"))
    #expect(try setup.session("client").environment["CODEX_HOME"] != nil)
    try setup.mac.link("home/.codex-client/auth.json", to: "home/.codex/auth.json")
    #expect(throws: Failure.self) { try setup.session("client") }
  }

  @Test func namesTheLinkAndNotTheRealLogin() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    // The later suitcase has the real file.
    try setup.mac.write("home/.codex-client/auth.json")
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex/auth.json"))
    try setup.mac.link("home/.codex/auth.json", to: "home/.codex-client/auth.json")
    #expect(try setup.diagnosis("client").findings.isEmpty)
    let advice = try setup.diagnosis("work").findings.compactMap(\.advice)
    #expect(advice.contains { $0.contains("`~/.codex/auth.json`") })

    // Only the suitcase with the link would use a wrong account.
    try setup.mac.write("bin/codex")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: setup.mac.path("bin/codex"))
    #expect(throws: Failure.self) { try setup.session("work", .chatgpt) }
    #expect(throws: Failure.self) { try setup.editor.open("work", app: .chatgpt) }
    #expect(setup.opened.paths.isEmpty)
    _ = try setup.session("client")
    try setup.editor.open("client", app: .chatgpt)
    #expect(setup.opened.paths.count == 1)
  }

  @Test func theLauncherAlsoChecksTheLogin() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let launcher = setup.mac.root.appending(path: "home/Applications/ChatGPT Client.app")
    let plan = try #require(LaunchPlan(info: LaunchPlan.info(of: launcher)))
    try plan.checkLogin(in: setup.registry(), setup.mac.locations)
    try setup.mac.link("home/.codex-client/auth.json", to: "home/.codex/auth.json")
    for registry in [try setup.registry(), Registry()] {
      #expect(throws: Failure.self) { try plan.checkLogin(in: registry, setup.mac.locations) }
    }
  }

  @Test func theLauncherKnowsItsSuitcaseAfterANewID() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let launcher = setup.mac.root.appending(path: "home/Applications/ChatGPT Client.app")
    let plan = try #require(LaunchPlan(info: LaunchPlan.info(of: launcher)))
    var registry = try setup.registry()
    let index = try registry.index(of: "client")
    registry.suitcases[index] = Suitcase(
      id: "client-2", label: "Client", chatgpt: registry.suitcases[index].chatgpt)
    try plan.checkLogin(in: registry, setup.mac.locations)
  }

  @Test func reportsASharedCodexFolderAtTheLink() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Alpha", app: .chatgpt)
    _ = try setup.creator.add("Beta", app: .chatgpt)
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex-alpha"))
    try setup.mac.link("home/.codex-alpha", to: "home/.codex-beta")
    let all = try Doctor(
      registry: setup.registry(), locations: setup.mac.locations, probe: setup.probe
    ).examine()
    func problems(_ id: String) -> Int {
      all.first { $0.id == id }?.findings.filter { $0.level == .problem }.count ?? -1
    }
    #expect(problems("alpha") == 1 && problems("beta") == 0)
  }

  @Test func skipsAnIDOfAnAppThatWasRemovedLater() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.creator.add("Second Job", app: .chatgpt)
    _ = try setup.editor.remove("second-job", app: .chatgpt, deleteData: false)
    _ = try setup.editor.rename("second-job", to: "Agency")
    _ = try setup.editor.remove("second-job", deleteData: false)
    #expect(try setup.creator.add("Second Job").suitcase.id == "second-job-2")
  }

  @Test func aPreviewOfARestoreHasNoFalseConflict() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.editor.remove("client", deleteData: false)
    let preview = try setup.creator.add("Client", app: .chatgpt, reuseData: true, dryRun: true)
    #expect(preview.warnings.isEmpty)
  }

  @Test func findsALauncherThatHasOnlyItsCodexFolder() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    try FileManager.default.removeItem(atPath: setup.mac.path("\(support)/ChatGPT-client"))
    let registry = Adoption(found: setup.mac.find(), registry: Registry()).registry
    #expect(registry.suitcases.contains { $0.id == "client" && $0.chatgpt != nil })
  }

  @Test func aRemovedSuitcaseKeepsItsLogin() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.creator.add("Agency", app: .chatgpt)
    try setup.mac.write("home/.codex-agency/auth.json")
    try setup.mac.link("home/.codex-client/auth.json", to: "home/.codex-agency/auth.json")
    _ = try setup.editor.remove("agency", deleteData: false)
    #expect(throws: Failure.self) { try setup.editor.open("client", app: .chatgpt) }
    #expect(setup.opened.paths.isEmpty)
    #expect(try setup.diagnosis("client").findings.map(\.title) == ["ChatGPT account"])
  }

  @Test func protectsTheDataOfAnUnregisteredDefaultApp() throws {
    let setup = try Setup(adopts: false)
    try Adoption(
      found: setup.mac.find().filter { $0.instance.kind == .claude }, registry: Registry()
    ).save(to: setup.mac.locations.registry)
    _ = try setup.creator.add("Client", app: .chatgpt)
    let data = setup.mac.path("\(support)/ChatGPT-client")
    try FileManager.default.createDirectory(atPath: data, withIntermediateDirectories: true)
    try? FileManager.default.removeItem(atPath: setup.mac.path("\(support)/Codex"))
    try setup.mac.link("\(support)/Codex", to: "\(support)/ChatGPT-client")
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    #expect(FileManager.default.fileExists(atPath: data))
  }

  @Test func refusesAnIDThatClaudeCannotUse() throws {
    let setup = try Setup()
    #expect(throws: Failure.self) { try setup.creator.add("Client 3p", app: .chatgpt) }
  }

  @Test func keepsTheIDThatIsAlsoTheNameOfTheDefaultApp() throws {
    let setup = try Setup()
    let id = try setup.creator.add("Default", app: .chatgpt).suitcase.id
    _ = try setup.creator.add("Default")
    _ = try setup.editor.rename(id, to: "Client")
    // Without a launcher, the default app gets the label "Default" again.
    try FileManager.default.removeItem(atPath: setup.mac.path("home/Applications/Claude Work.app"))
    let registry = Adoption(found: setup.mac.find(), registry: Registry()).registry
    #expect(registry.standard(.claude)?.label == "Default 2")
    let client = try #require(registry.suitcases.first { $0.label == "Client" })
    #expect(client.id == id && client.claude != nil && client.chatgpt != nil)
  }

  @Test func findsAFolderWithCapitalLettersWithoutTheRegistry() throws {
    let setup = try Setup()
    try setup.mac.write("home/.Codex-client/auth.json")
    try setup.mac.write("\(support)/ChatGPT-client/Local Storage/a")
    _ = try setup.creator.add("Client", app: .chatgpt, reuseData: true)
    #expect(
      setup.mac.find().contains { $0.instance.codeData?.hasSuffix("odex-client") == true })
  }

  @Test func neverOpensAnotherAppWithTheSameName() throws {
    let setup = try Setup()
    try setup.mac.app("Applications/ChatGPT.app", id: "com.openai.chat", version: "1")
    #expect(throws: Failure.self) { try setup.editor.open("work", app: .chatgpt) }
    #expect(setup.opened.paths.isEmpty)
  }

  @Test func protectsCodexWithoutTheDefaultApp() throws {
    let setup = try Setup(adopts: false)
    try Adoption(
      found: setup.mac.find().filter { $0.instance.kind == .claude }, registry: Registry()
    ).save(to: setup.mac.locations.registry)
    _ = try setup.creator.add("Client", app: .chatgpt)
    try setup.mac.write("home/.codex-client/sessions/a.jsonl")
    try setup.mac.link("home/.codex/sessions", to: "home/.codex-client/sessions")
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    #expect(try setup.diagnosis("client").findings.map(\.title) == ["ChatGPT memory"])
    // A linked skills folder can hold the link.
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex/sessions"))
    try setup.mac.link("home/shared/review", to: "home/.codex-client/sessions")
    try setup.mac.link("home/.codex/skills", to: "home/shared")
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    // Another copy can have the same link.
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex/skills"))
    _ = try setup.creator.add("Agency", app: .chatgpt)
    try setup.mac.link("home/.codex-agency/skills", to: "home/shared")
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex-agency/skills"))
    _ = try setup.editor.remove("client", deleteData: true)
  }

  @Test func linksTheSkillForTheFirstChatGPTApp() throws {
    let setup = try Setup()
    _ = try SkillInstaller(registry: Registry(), locations: setup.mac.locations).install()
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.agents"))
    _ = try setup.creator.add("Client", app: .chatgpt)
    #expect(setup.exists("home/.agents/skills/suitcase/SKILL.md"))
    // A second instance uses the same link.
    #expect(try setup.creator.add("Agency", app: .chatgpt).warnings.isEmpty)
  }

  @Test func skipsTheFolderOfAnotherSuitcase() throws {
    var setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    _ = try setup.creator.add("Client 2")
    setup.logins = [".claude-client", ".claude-client-3"]
    let client = try setup.creator.add("Client").suitcase
    #expect(client.claude?.codeData == setup.mac.path("home/.claude-client-4"))
  }

  @Test func namesTheSuitcaseThatGetsTheAppBack() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Second Job")
    _ = try setup.creator.add("Second Job", app: .chatgpt)
    _ = try setup.editor.remove("second-job", app: .chatgpt, deleteData: false)
    _ = try setup.editor.rename("second-job", to: "Agency")
    let error = #expect(throws: Failure.self) { try setup.creator.add("Agency", app: .chatgpt) }
    #expect(error.map { "\($0)" }?.contains("add \"Agency\" --app chatgpt --reuse-data") == true)
  }

  @Test func keepsTheIDOfAppsThatWereRemovedOneByOne() throws {
    let setup = try Setup()
    let before = try setup.creator.add("Second Job").suitcase
    _ = try setup.creator.add("Second Job", app: .chatgpt)
    let data = try #require(before.claude?.desktopData)
    try Data("{}".utf8).write(to: URL(filePath: data + "/claude_desktop_config.json"))
    _ = try setup.editor.remove("second-job", app: .chatgpt, deleteData: false)
    _ = try setup.editor.remove("second-job", deleteData: false)
    #expect(try setup.adoption().added.map(\.id) == ["second-job"])
  }

  @Test func keepsTheFilesOfAnEqualEntry() throws {
    let setup = try Setup()
    let client = try setup.creator.add("Client", app: .chatgpt).suitcase
    try Registry.update(setup.mac.locations.registry) {
      $0.suitcases.append(Suitcase(id: "twin", label: "Twin", chatgpt: client.chatgpt))
    }
    #expect(throws: EditError.self) { try setup.editor.remove("client", deleteData: true) }
    #expect(setup.exists("home/.codex-client"))
  }

  @Test func restoresTheFirstIconIfTheSecondFails() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", icon: .color(red))
    _ = try setup.creator.add("Client", app: .chatgpt)
    let claude = setup.mac.path("\(support)/Claude Profiles/Claude Client.app")
    let folder = setup.mac.path("\(support)/ChatGPT Profiles/ChatGPT Client.app")
    func isRed() throws -> Bool {
      let tile = try color(NSWorkspace.shared.icon(forFile: claude), 40, 128)
      return tile.redComponent - tile.blueComponent > 0.3
    }
    #expect(try isRed())
    // The Finder stores an icon in the folder of the app.
    let mode = [FileAttributeKey.posixPermissions: 0o555]
    try FileManager.default.setAttributes(mode, ofItemAtPath: folder)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
    }
    let launcher = "home/Applications/Claude Client.app/Contents/Resources/Profile.icns"
    let before = try Data(contentsOf: setup.mac.root.appending(path: launcher))
    #expect(throws: EditError.self) {
      try setup.editor.setIcon(.color(IconColor(hex: 0xAF52DE)), of: "client")
    }
    #expect(FinderIcon.exists(on: URL(filePath: claude)))
    // The new color is purple.
    #expect(try isRed())
    #expect(try Data(contentsOf: setup.mac.root.appending(path: launcher)) == before)
  }

  @Test func installsTheSkillForCodexWithoutTheDefaultFolder() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.codex"))
    let places = SkillInstaller(registry: try setup.registry(), locations: setup.mac.locations)
      .places()
    #expect(places.map(\.agent).contains("Codex"))
  }

  @Test func findsTheOtherAppAfterARestoreWithANewID() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Alpha")
    _ = try setup.creator.add("Alpha", app: .chatgpt)
    _ = try setup.editor.rename("alpha", to: "Client")
    _ = try setup.editor.remove("alpha", deleteData: false)
    _ = try setup.creator.add("Alpha")
    let client = try setup.creator.add("Client", reuseData: true).suitcase
    #expect(client.id != "alpha")
    _ = try setup.editor.rename(client.id, to: "Studio")
    let studio = try setup.creator.add("Studio", app: .chatgpt, reuseData: true).suitcase
    #expect(studio.id == client.id)
    #expect(studio.chatgpt?.codeData == setup.mac.path("home/.codex-alpha"))
  }

  @Test func keepsAppsTogetherThatWereRemovedWithDifferentLabels() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Alpha")
    _ = try setup.creator.add("Alpha", app: .chatgpt)
    _ = try setup.editor.remove("alpha", app: .chatgpt, deleteData: false)
    _ = try setup.editor.rename("alpha", to: "Studio")
    _ = try setup.editor.remove("alpha", deleteData: false)
    _ = try setup.creator.add("Alpha")
    let studio = try setup.creator.add("Studio", reuseData: true).suitcase
    let both = try setup.creator.add("Studio", app: .chatgpt, reuseData: true).suitcase
    #expect(both.id == studio.id)
    #expect(both.chatgpt?.codeData == setup.mac.path("home/.codex-alpha"))
  }

  // MARK: - Icons

  /// A white tile with a black square, or a tile with a gradient of many colors.
  private func drawIcon(of app: String, in mac: TemporaryMac, isPlain: Bool = true) throws {
    let image = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { canvas in
      if isPlain {
        NSColor.white.setFill()
        canvas.insetBy(dx: 24, dy: 24).fill()
      } else {
        NSGradient(colors: [.red, .green, .blue, .white, .black])?.draw(in: canvas, angle: 45)
      }
      NSColor.black.setFill()
      if isPlain { canvas.insetBy(dx: 90, dy: 90).fill() }
      return true
    }
    let file = mac.root.appending(path: "icon.tiff")
    try #require(image.tiffRepresentation).write(to: file)
    try mac.write("\(app)/Contents/Resources/logo.icns", IconImage(contentsOf: file).icns())
    let plist = mac.root.appending(path: "\(app)/Contents/Info.plist")
    var info = LaunchPlan.info(of: mac.root.appending(path: app))
    info["CFBundleIconFile"] = "logo"
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: plist)
  }

  private func color(_ image: NSImage, _ x: Int, _ y: Int) throws -> NSColor {
    let data = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init))
    let scale = data.pixelsWide
    return try #require(
      data.colorAt(x: x * scale / 256, y: y * scale / 256)?.usingColorSpace(.sRGB))
  }

  private let red = IconColor(hex: 0xFF3B30)

  private func brightness(_ color: NSColor) -> CGFloat {
    max(color.redComponent, color.greenComponent, color.blueComponent)
  }

  @Test func colorsTheTileAndKeepsTheLogo() throws {
    let mac = try TemporaryMac()
    let path = "Applications/ChatGPT.app"
    let app = mac.root.appending(path: path)
    try mac.app(path, id: AgentApp.chatgpt.bundleID)
    #expect(IconImage(logoOf: app, .color(red)) == nil)
    try drawIcon(of: path, in: mac)
    let icon = try #require(IconImage(logoOf: app, .color(red))).nsImage
    let (tile, logo) = try (color(icon, 40, 128), color(icon, 128, 128))
    #expect(tile.redComponent > 0.9 && tile.greenComponent < 0.35 && tile.blueComponent < 0.35)
    // A black logo is hard to see on red.
    #expect(brightness(logo) > 0.9)
    #expect(try color(icon, 5, 5).alphaComponent < 0.1)

    // On a light color, the logo stays as it is.
    let yellow = try #require(IconColor("yellow"))
    let light = try #require(IconImage(logoOf: app, .color(yellow))).nsImage
    #expect(try brightness(color(light, 128, 128)) < 0.1)

    // Without a plain tile, the icon gets a letter.
    try drawIcon(of: path, in: mac, isPlain: false)
    #expect(IconImage(logoOf: app, .color(red)) == nil)
    _ = try IconDesign.color(red).image(label: "Work", app: .chatgpt, original: app)
  }

  @Test func usesTheOriginalIcon() throws {
    let mac = try TemporaryMac()
    let path = "Applications/ChatGPT.app"
    let app = mac.root.appending(path: path)
    try mac.app(path, id: AgentApp.chatgpt.bundleID)
    #expect(IconImage(of: app) == nil)
    // An app without a plain tile has no usable logo, but it has an icon.
    for isPlain in [true, false] {
      try drawIcon(of: path, in: mac, isPlain: isPlain)
      let icon = try IconDesign.original.image(label: "Work", app: .chatgpt, original: app)
      #expect(try icon.icns() == #require(IconImage(of: app)).icns())
    }
  }

  @Test func makesADarkIcon() throws {
    let mac = try TemporaryMac()
    let path = "Applications/ChatGPT.app"
    let app = mac.root.appending(path: path)
    try mac.app(path, id: AgentApp.chatgpt.bundleID)
    try drawIcon(of: path, in: mac)
    // The logo gets the original color of the tile, which is white here.
    let plain = try #require(IconImage(logoOf: app, .dark(nil))).nsImage
    #expect(try brightness(color(plain, 40, 128)) < 0.2)
    #expect(try brightness(color(plain, 128, 128)) > 0.9)

    let red = try #require(IconImage(logoOf: app, .dark(red))).nsImage
    let logo = try color(red, 128, 128)
    #expect(try brightness(color(red, 40, 128)) < 0.2)
    #expect(logo.redComponent > 0.9 && logo.greenComponent < 0.35)

    // A dark logo on a dark tile becomes lighter.
    let black = try #require(IconImage(logoOf: app, .dark(.black))).nsImage
    #expect(try brightness(color(black, 128, 128)) > 0.35)
  }

  @Test func readsColors() {
    #expect(IconColor("Blue") == IconColor("#007aff"))
    #expect(IconColor("7C3AED") == IconColor(hex: 0x7C3AED))
    #expect(IconColor("#73e") == IconColor(hex: 0x7733EE))
    for text in ["", "#", "blu", "#12345", "+12345", "#1234567", "##123456"] {
      #expect(IconColor(text) == nil, "\(text)")
    }
  }

  @Test(arguments: AgentApp.allCases) func showsTheLetterOnALightColor(app: AgentApp) throws {
    let mac = try TemporaryMac()
    let icon = try IconDesign.color(.white).image(
      label: "I", app: app, original: mac.root.appending(path: "None.app")
    ).nsImage
    #expect(try brightness(color(icon, 128, 128)) < 0.3)
    #expect(try brightness(color(icon, 60, 128)) > 0.9)
    // A light color stays in the icon.
    let yellow = try #require(IconColor("yellow"))
    let light = try IconDesign.color(yellow).image(
      label: "I", app: app, original: mac.root.appending(path: "None.app")
    ).nsImage
    #expect(try color(light, 60, 128).blueComponent < 0.5)
  }

  @Test func listsTheAppsThatCanGetAnIcon() throws {
    let setup = try Setup()
    _ = try setup.creator.add("Client", app: .chatgpt)
    let suitcases = try setup.registry().suitcases
    let client = try #require(suitcases.first { $0.id == "client" })
    #expect(setup.editor.iconApps(of: client) == [.chatgpt])
    // The default ChatGPT app has no launcher, so its icon cannot change.
    let standard = try #require(suitcases.first { $0.chatgpt?.isDefault == true })
    #expect(!setup.editor.iconApps(of: standard).contains(.chatgpt))
    // The tool cannot edit a launcher of another tool.
    try setup.mac.write(
      "home/Applications/ChatGPT Client.app/Contents/Resources/Scripts/main.scpt", "script")
    #expect(setup.editor.iconApps(of: client).isEmpty)
  }

  @Test func givesAPhotoTheShapeOfAnIcon() throws {
    let mac = try TemporaryMac()
    func picture(_ name: String, _ draw: @escaping (NSRect) -> Void) throws -> NSImage {
      let image = NSImage(size: NSSize(width: 300, height: 200), flipped: false) {
        draw($0)
        return true
      }
      let file = mac.root.appending(path: name)
      try #require(image.tiffRepresentation).write(to: file)
      return try IconImage(contentsOf: file).nsImage
    }
    let photo = try picture("photo.tiff") {
      NSColor.green.setFill()
      $0.fill()
    }
    // The photo fills the tile, and the margin and the corners are empty.
    #expect(try color(photo, 5, 128).alphaComponent < 0.1)
    #expect(try color(photo, 28, 28).alphaComponent < 0.1)
    #expect(try color(photo, 128, 32).alphaComponent > 0.9)

    // The transparent parts are only at the two ends of the picture.
    let sign = try picture("sign.tiff") {
      NSColor.green.setFill()
      $0.insetBy(dx: 20, dy: 0).fill()
    }
    #expect(try color(sign, 128, 32).alphaComponent < 0.1)
    #expect(try color(sign, 22, 128).alphaComponent > 0.9)

    let glass = try picture("glass.tiff") {
      NSColor.green.withAlphaComponent(0.99).setFill()
      $0.fill()
    }
    #expect(try color(glass, 128, 32).alphaComponent < 0.1)
    #expect(try color(glass, 4, 128).alphaComponent > 0.9)

    let logo = try picture("logo.tiff") {
      NSColor.green.setFill()
      $0.insetBy(dx: 60, dy: 0).fill()
    }
    // A picture with transparent parts keeps its shape.
    #expect(try color(logo, 128, 60).alphaComponent > 0.9)
    #expect(try color(logo, 10, 128).alphaComponent < 0.1)
  }

  @Test func keepsTheColorAfterAnUpdate() throws {
    let setup = try Setup()
    let original = "Applications/ChatGPT.app"
    try drawIcon(of: original, in: setup.mac)
    _ = try setup.creator.add("Client", app: .chatgpt, icon: .color(red))
    let copy = setup.mac.root.appending(path: "\(support)/ChatGPT Profiles/ChatGPT Client.app")
    let launcher = setup.mac.root.appending(path: "home/Applications/ChatGPT Client.app")
    let plan = try #require(LaunchPlan(info: LaunchPlan.info(of: launcher)))
    let icon = try #require(
      NSImage(contentsOf: launcher.appending(path: "Contents/Resources/Profile.icns")))
    func isRed() throws -> Bool {
      let tile = try color(NSWorkspace.shared.icon(forFile: copy.path), 60, 128)
      return FinderIcon.exists(on: copy) && tile.redComponent - tile.greenComponent > 0.15
    }
    #expect(try isRed())

    // The original app gets an update. The launcher then replaces the copy.
    try setup.mac.app(original, id: AgentApp.chatgpt.bundleID, version: "27.0")
    try drawIcon(of: original, in: setup.mac)
    try plan.copy(setup.probe).prepare(icon: icon)
    #expect(AppCopy.version(copy) == "27.0")
    #expect(try isRed())

    // The older app from OpenAI is not an update, although its version is higher.
    try setup.mac.app(original, id: "com.openai.chat", version: "1759961041")
    try plan.copy(setup.probe).prepare(icon: icon)
    #expect(AppCopy.version(copy) == "27.0")
    let findings = try Doctor(
      registry: setup.registry(), locations: setup.mac.locations, probe: setup.probe
    ).examine(only: "client").flatMap(\.findings).filter { $0.subject == Finding.appSubject }
    #expect(findings.isEmpty)

    // The copy updates itself. That removes the icon.
    try FinderIcon.set(nil, of: copy)
    #expect(try !isRed())
    try plan.copy(setup.probe).prepare(icon: icon)
    #expect(try isRed())
  }
}
