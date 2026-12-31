import AppKit
import Testing

@testable import SuitcaseKit

@Suite struct EditorTests {
  private struct Setup {
    let mac: TemporaryMac
    var commands: [String] = []

    init() throws {
      mac = try TemporaryMac.withTwoInstances()
      try Adoption(found: mac.find(), registry: Registry()).registry.save(
        to: mac.locations.registry)
    }

    /// The names that the fake Trash refuses.
    var refused: [String] = []
    /// The fake `open` fails if the code asks for the other kind.
    var opensNew = false
    var editor: Editor {
      let (commands, refused, opensNew) = (commands, refused, opensNew)
      let trash = mac.root.appending(path: "trash")
      return Editor(
        locations: mac.locations,
        probe: SystemProbe(commandLines: { commands }, isSigned: { _, _ in true }),
        actions: SystemActions(
          discard: { item in
            if refused.contains(item.lastPathComponent) { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            // The real Trash also renames an item if the name exists.
            let name = item.pathExtension == "app" ? UUID().uuidString : item.lastPathComponent
            let result = trash.appending(path: name)
            try FileManager.default.moveItem(at: item, to: result)
            return result
          }, open: { _, isNew in isNew == opensNew },
          sign: { _ in }, register: { _ in }))
    }

    /// Makes the next save of the registry fail.
    func blockRegistry() throws {
      let backup = Registry.backup(of: mac.locations.registry)
      try? FileManager.default.removeItem(at: backup)
      // A folder is in the place of the backup file.
      try FileManager.default.createDirectory(
        at: backup.appending(path: "block"), withIntermediateDirectories: true)
    }

    func registry() throws -> Registry { try Registry.load(from: mac.locations.registry) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: mac.path(path)) }
  }

  private let launcher = "home/Applications/Claude Personal.app"
  private let copy = "home/Library/Application Support/Claude Profiles/Claude Personal.app"

  @Test func renamesTheLabelAndLauncherOnly() throws {
    let setup = try Setup()
    let before = try setup.registry().suitcases[1]
    _ = try setup.editor.rename("personal", to: " Home ")
    let after = try setup.registry().suitcases[1]
    #expect(after.id == "personal" && after.label == "Home")
    #expect(after.claude!.desktopData == before.claude!.desktopData)
    #expect(after.claude!.launcher == setup.mac.path("home/Applications/Claude Home.app"))
    #expect(!setup.exists(launcher))
    let info = NSDictionary(
      contentsOf: setup.mac.root.appending(
        path: "home/Applications/Claude Home.app/Contents/Info.plist"))
    #expect(info?["CFBundleName"] as? String == "Claude Home")
    #expect(info?["CFBundleIdentifier"] as? String == "com.example.Personal")
    // The label and the ID both work after a rename.
    #expect(try setup.registry().index(of: "home") == 1)
    #expect(try setup.registry().index(of: "personal") == 1)
  }

  @Test func changesOnlyTheCaseOfAName() throws {
    let setup = try Setup()
    _ = try setup.editor.rename("personal", to: "PERSONAL")
    #expect(
      try setup.registry().suitcases[1].claude!.launcher?.hasSuffix("Claude PERSONAL.app") == true)
    #expect(setup.exists("home/Applications/Claude PERSONAL.app"))
  }

  @Test func refusesABadLabel() throws {
    let setup = try Setup()
    try setup.mac.app("home/Applications/Claude Taken.app", id: "com.example.taken")
    let before = try setup.mac.snapshot()
    for label in ["", "  ", "a/b", "a:b", ".hidden", String(repeating: "a", count: 49)] {
      #expect(throws: EditError.invalidLabel) { try setup.editor.rename("personal", to: label) }
    }
    #expect(throws: EditError.labelInUse("work")) {
      try setup.editor.rename("personal", to: "work")
    }
    #expect(throws: EditError.self) { try setup.editor.rename("personal", to: "Taken") }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func keepsALauncherOfAnotherTool() throws {
    let setup = try Setup()
    try setup.mac.write("\(launcher)/Contents/Resources/Scripts/main.scpt", "script")
    _ = try setup.editor.rename("personal", to: "Home")
    #expect(try setup.registry().suitcases[1].label == "Home")
    #expect(setup.exists(launcher))
    #expect(throws: EditError.self) {
      try setup.editor.setIcon(.color(IconColor.palette[0].color), of: "personal")
    }
  }

  @Test func changesTheIconsOfOneSuitcase() throws {
    let setup = try Setup()
    let standard = try setup.mac.snapshot().filter { $0.key.hasPrefix("Applications/") }
    let path = setup.mac.path(launcher)
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: path)
    _ = try setup.editor.setIcon(.color(IconColor.palette[0].color), of: "personal")
    // macOS shows the new icon only if the date of the launcher changes.
    let date = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    #expect(try #require(date).timeIntervalSinceNow > -60)
    let icon = NSImage(
      contentsOfFile: setup.mac.path("\(launcher)/Contents/Resources/Profile.icns"))
    #expect(icon?.isValid == true)
    #expect(setup.exists("\(copy)/Icon\r"))
    #expect(try setup.mac.snapshot().filter { $0.key.hasPrefix("Applications/") } == standard)
    // The default suitcase has no copy, so only its launcher changes.
    #expect(try setup.editor.setIcon(.color(IconColor.palette[0].color), of: "work").count == 1)
    #expect(try setup.mac.snapshot().filter { $0.key.hasPrefix("Applications/") } == standard)
  }

  @Test func refusesAFileThatIsNotAPicture() throws {
    let mac = try TemporaryMac()
    try mac.write("note.png", "text")
    #expect(throws: EditError.self) {
      try IconImage(contentsOf: mac.root.appending(path: "note.png"))
    }
  }

  @Test func removesTheAppsAndKeepsTheData() throws {
    let setup = try Setup()
    _ = try setup.editor.remove("personal", deleteData: false)
    #expect(try setup.registry().suitcases.map(\.id) == ["work"])
    #expect(!setup.exists(launcher) && !setup.exists(copy))
    #expect(setup.exists("home/.claude-personal/CLAUDE.md"))
    #expect(setup.exists("home/Library/Application Support/Claude-Personal"))
    #expect(setup.exists("Applications/Claude.app") && setup.exists("home/.claude/CLAUDE.md"))
    // The data can be registered again.
    #expect(Adoption(found: setup.mac.find(), registry: try setup.registry()).added.count == 1)
  }

  @Test func deletesOnlyTheDataOfTheSuitcase() throws {
    let setup = try Setup()
    _ = try setup.editor.remove("personal", deleteData: true)
    #expect(!setup.exists("home/.claude-personal"))
    #expect(setup.exists("trash/.claude-personal/CLAUDE.md"))
    // The skill was a link. Its target belongs to the default suitcase.
    #expect(setup.exists("home/.claude/skills/review/SKILL.md"))
  }

  @Test func refusesToRemoveADefaultOpenOrSharedSuitcase() throws {
    var setup = try Setup()
    #expect(throws: EditError.isDefault("Work", .claude, removable: nil)) {
      try setup.editor.remove("work", deleteData: false)
    }
    setup.commands = ["\(setup.mac.path(copy))/Contents/MacOS/Claude"]
    #expect(throws: EditError.isOpen("Personal")) {
      try setup.editor.remove("personal", deleteData: false)
    }
    setup.commands = []
    var registry = try setup.registry()
    registry.suitcases[0].claude!.codeData = setup.mac.path("home/.claude-personal")
    try registry.save(to: setup.mac.locations.registry)
    let before = try setup.mac.snapshot()
    #expect(throws: EditError.self) { try setup.editor.remove("personal", deleteData: true) }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func refusesToDeleteDataInUse() throws {
    let setup = try Setup()
    let session = "home/.claude-personal/sessions/\(ProcessInfo.processInfo.processIdentifier).json"
    try setup.mac.write(session, "{}")
    #expect(throws: EditError.hasSession("Personal", .claude)) {
      try setup.editor.remove("personal", deleteData: true, dryRun: true)
    }
    // A session from before this process: macOS gave its ID to this process later.
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: setup.mac.path(session))
    #expect(throws: Never.self) {
      try setup.editor.remove("personal", deleteData: true, dryRun: true)
    }
    try FileManager.default.removeItem(atPath: setup.mac.path(session))
    try setup.mac.write("home/.claude-personal/agents/helper.md")
    try setup.mac.link("home/.claude/agents", to: "home/.claude-personal/agents")
    #expect(throws: EditError.isLinked("/private" + setup.mac.path("home/.claude/agents"))) {
      try setup.editor.remove("personal", deleteData: true)
    }
  }

  @Test func restoresTheLauncherIfTheRegistryCannotChange() throws {
    let setup = try Setup()
    try setup.blockRegistry()
    #expect(throws: (any Error).self) { try setup.editor.rename("personal", to: "Home") }
    #expect(setup.exists(launcher) && !setup.exists("home/Applications/Claude Home.app"))
    #expect(try setup.registry().suitcases[1].label == "Personal")
  }

  @Test func refusesALinkedLauncher() throws {
    let setup = try Setup()
    let original = setup.mac.path("home/Original.app")
    try FileManager.default.moveItem(atPath: setup.mac.path(launcher), toPath: original)
    try setup.mac.link(launcher, to: "home/Original.app")
    let before = try setup.mac.snapshot()
    #expect(throws: EditError.self) {
      try setup.editor.setIcon(.color(IconColor.palette[0].color), of: "personal")
    }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func removesTheSkillLinkFromKeptData() throws {
    let setup = try Setup()
    let installer = SkillInstaller(registry: try setup.registry(), locations: setup.mac.locations)
    _ = try installer.install()
    _ = try setup.editor.remove("personal", deleteData: false)
    let link = setup.mac.root.appending(path: "home/.claude-personal/skills/suitcase")
    #expect(!FileManager.default.isLink(link))
    #expect(setup.exists("home/.claude/skills/suitcase/SKILL.md"))
  }

  /// macOS adds `/private` to the path of the temporary folder.
  @Test func refusesToDeleteChatsThatAnotherSuitcaseUses() throws {
    for link in [".claude/projects", ".claude/projects/app/memory", ".claude/new/a/b/c"] {
      let setup = try Setup()
      try setup.mac.write("home/.claude-personal/projects/app/chat.jsonl", "chat")
      try setup.mac.link("home/\(link)", to: "home/.claude-personal/projects")
      let before = try setup.mac.snapshot()
      #expect(throws: EditError.isLinked("/private" + setup.mac.path("home/\(link)"))) {
        try setup.editor.remove("personal", deleteData: true)
      }
      #expect(try setup.mac.snapshot() == before)
      // The data stays without the flag, so the link is not in the way.
      #expect(throws: Never.self) { try setup.editor.remove("personal", deleteData: false) }
    }
  }

  @Test func putsEverythingBackIfARemovalFails() throws {
    var setup = try Setup()
    setup.refused = [".claude-personal"]
    let before = try setup.mac.snapshot().filter { !$0.key.hasPrefix("trash") }
    #expect(throws: CocoaError.self) { try setup.editor.remove("personal", deleteData: true) }
    #expect(try setup.mac.snapshot().filter { !$0.key.hasPrefix("trash") } == before)

    setup.refused = []
    try setup.blockRegistry()
    #expect(throws: (any Error).self) { try setup.editor.remove("personal", deleteData: true) }
    #expect(setup.exists(launcher) && setup.exists(copy))
    #expect(setup.exists("home/.claude-personal/CLAUDE.md"))
    #expect(try setup.registry().suitcases.count == 2)
  }

  @Test func refusesAnUnreadableSessionList() throws {
    let setup = try Setup()
    let sessions = setup.mac.path("home/.claude-personal/sessions")
    try FileManager.default.createDirectory(atPath: sessions, withIntermediateDirectories: false)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: sessions)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sessions)
    }
    #expect(throws: (any Error).self) { try setup.editor.remove("personal", deleteData: true) }
    #expect(setup.exists("home/.claude-personal/CLAUDE.md") && setup.exists(launcher))
  }

  @Test func removesOnlyWhatTheUserAgreedTo() throws {
    let setup = try Setup()
    let agreed = try setup.editor.remove("personal", deleteData: false, dryRun: true)
    _ = try setup.editor.rename("personal", to: "Home")
    #expect(throws: EditError.changed("Home")) {
      try setup.editor.remove("personal", deleteData: false, agreed: agreed)
    }
    #expect(setup.exists("home/Applications/Claude Home.app"))
  }

  @Test func removesOnlyTheAppsThatTheUserSaw() throws {
    let setup = try Setup()
    let seen = try setup.registry().suitcase("personal").instances.flatMap(\.dataFolders)
    // A different app of the same kind has different folders.
    let other = seen.map { "\($0)-2" }
    for agreed in [other, seen + other] {
      #expect(throws: EditError.changed("Personal")) {
        try setup.editor.remove("personal", deleteData: false, agreedData: agreed)
      }
    }
    #expect(setup.exists("home/Applications/Claude Personal.app"))
    _ = try setup.editor.remove("personal", deleteData: false, agreedData: seen)
    #expect(!setup.exists("home/Applications/Claude Personal.app"))
  }

  @Test func refusesALauncherThatContainsALink() throws {
    let setup = try Setup()
    try setup.mac.write("home/Other/Profile.icns", "mine")
    try setup.mac.link("\(launcher)/Contents/Resources", to: "home/Other")
    let before = try setup.mac.snapshot()
    #expect(throws: EditError.self) {
      try setup.editor.setIcon(.color(IconColor.palette[0].color), of: "personal")
    }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func restoresTheLauncherIfTheIconOfTheCopyFails() throws {
    let setup = try Setup()
    let folder = setup.mac.path(copy)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
    }
    #expect(throws: EditError.cannotSetIcon(folder)) {
      try setup.editor.setIcon(.color(IconColor.palette[0].color), of: "personal")
    }
    #expect(!setup.exists("\(launcher)/Contents/Resources/Profile.icns"))
  }

  @Test func keepsASkillLinkThatAnotherSuitcaseReads() throws {
    let setup = try Setup()
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude/skills"))
    try setup.mac.link("home/.claude/skills", to: "home/.claude-personal/skills")
    _ = try SkillInstaller(registry: try setup.registry(), locations: setup.mac.locations).install()
    _ = try setup.editor.remove("personal", deleteData: false)
    #expect(setup.exists("home/.claude/skills/suitcase/SKILL.md"))
  }

  @Test func opensOnlyWithTheCorrectData() throws {
    var setup = try Setup()
    #expect(throws: Never.self) { try setup.editor.open("personal") }
    var registry = try setup.registry()
    for index in 0...1 { registry.suitcases[index].claude!.launcher = nil }
    try registry.save(to: setup.mac.locations.registry)
    // Claude.app selects the data of the default suitcase.
    #expect(throws: Never.self) { try setup.editor.open("work") }
    #expect(throws: EditError.noLauncher("Personal", .claude)) { try setup.editor.open("personal") }
    // Another suitcase runs from the same app, so macOS would show the wrong account.
    let program = setup.mac.path("Applications/Claude.app/Contents/MacOS/Claude")
    setup.commands = ["\(program) --user-data-dir=\(registry.suitcases[1].claude!.desktopData)"]
    setup.opensNew = true
    #expect(throws: Never.self) { try setup.editor.open("work") }
    setup.commands = [program]
    setup.opensNew = false
    #expect(throws: Never.self) { try setup.editor.open("work") }
  }

  @Test func opensTheDefaultAppWithoutItsDeletedLauncher() throws {
    let setup = try Setup()
    for name in ["Work", "Personal"] {
      try FileManager.default.removeItem(
        atPath: setup.mac.path("home/Applications/Claude \(name).app"))
    }
    #expect(throws: Never.self) { try setup.editor.open("work") }
    // Only the default suitcase has the correct data without a launcher.
    #expect(throws: EditError.noLauncher("Personal", .claude)) { try setup.editor.open("personal") }
  }

  @Test func parallelChangesKeepEachOther() async throws {
    let setup = try Setup()
    let file = setup.mac.locations.registry
    let items = SetupItem.all.filter(\.canLink).map(\.name)
    await withTaskGroup(of: Void.self) { group in
      for item in items {
        group.addTask {
          _ = try? Registry.update(file) { try $0.set(.separate, for: item, in: "personal") }
        }
      }
    }
    let rules = try setup.registry().suitcases[1].claude!.sharing
    #expect(items.allSatisfy { rules[$0] == .separate })
  }

  @Test func adoptDoesNotReuseTheLauncherOfAnotherSuitcase() throws {
    let setup = try Setup()
    try setup.mac.desktopData("Claude-Home")
    try setup.mac.write("home/.claude-home/CLAUDE.md", "home")
    _ = try setup.editor.rename("personal", to: "Home")
    let adoption = Adoption(found: setup.mac.find(), registry: try setup.registry())
    try #require(adoption.added.count == 1)
    #expect(adoption.added[0].claude!.desktopData.hasSuffix("Claude-Home"))
    #expect(adoption.added[0].claude!.launcher == nil)
    // The name Home still selects the first suitcase.
    #expect(adoption.added[0].label == "Home 2" && adoption.added[0].id == "home-2")
    #expect(try adoption.registry.suitcase("home").id == "personal")
  }

  @Test func findsALinkWithADifferentCase() throws {
    let setup = try Setup()
    try setup.mac.write("home/.claude-personal/projects/app/chat.jsonl", "chat")
    try #require(setup.exists("home/.CLAUDE-personal"), "This disk is case-sensitive.")
    try setup.mac.link("home/.claude/projects", to: "home/.CLAUDE-Personal/projects")
    #expect(throws: EditError.self) { try setup.editor.remove("personal", deleteData: true) }
    #expect(setup.exists("home/.claude-personal/projects/app/chat.jsonl"))
  }

  @Test func protectsTheConfiguredMemoryAndTheSkillsOfCodex() throws {
    let setup = try Setup()
    try setup.mac.write("home/.claude-personal/projects/app/memory/MEMORY.md", "notes")
    let memory = setup.mac.path("home/.claude-personal/projects/app/memory")
    try setup.mac.write("home/.claude/settings.json", #"{"autoMemoryDirectory": "\#(memory)"}"#)
    #expect(throws: EditError.isLinked(memory)) {
      try setup.editor.remove("personal", deleteData: true)
    }
    try setup.mac.write("home/.claude/settings.json", "{}")
    try setup.mac.link("home/.agents/skills", to: "home/.claude-personal/skills")
    #expect(throws: EditError.isLinked(setup.mac.path("home/.agents/skills"))) {
      try setup.editor.remove("personal", deleteData: true)
    }
  }

  @Test func mentionsMemoryThatStays() throws {
    let setup = try Setup()
    for (folder, stays) in [("home/notes", true), ("home/.claude-personal/notes", false)] {
      try setup.mac.write("\(folder)/MEMORY.md", "notes")
      try setup.mac.write(
        "home/.claude-personal/settings.json",
        #"{"autoMemoryDirectory": "\#(setup.mac.path(folder))"}"#)
      let changes = try setup.editor.remove("personal", deleteData: true, dryRun: true)
      #expect(changes.contains { $0.hasPrefix("Keep the chats or memory in") } == stays)
    }
    // The folder is inside the data, but it is a link to a different place.
    try FileManager.default.removeItem(atPath: setup.mac.path("home/.claude-personal/notes"))
    try setup.mac.link("home/.claude-personal/notes", to: "home/notes")
    let changes = try setup.editor.remove("personal", deleteData: true, dryRun: true)
    #expect(
      changes.contains { $0.hasPrefix("Keep the chats or memory in") && $0.hasSuffix("/notes.") })
    #expect(changes.contains { $0.contains("Keychain") })
    try setup.mac.write("home/.claude-personal/.credentials.json", "{}")
    #expect(
      try !setup.editor.remove("personal", deleteData: true, dryRun: true)
        .contains { $0.contains("Keychain") })
  }

  @Test func mentionsChatsThatStayAndProtectsASelectedFolder() throws {
    let setup = try Setup()
    try setup.mac.write("home/disk/app/chat.jsonl", "chat")
    try setup.mac.link("home/.claude-personal/projects", to: "home/disk")
    let changes = try setup.editor.remove("personal", deleteData: true, dryRun: true)
    #expect(changes.filter { $0.hasPrefix("Keep the chats or memory in") }.count == 1)
    let folder = setup.mac.path("home/.claude-personal")
    try setup.mac.write(
      "home/.claude/settings.json", #"{"env": {"CLAUDE_CONFIG_DIR": "\#(folder)"}}"#)
    #expect(throws: EditError.isLinked(folder)) {
      try setup.editor.remove("personal", deleteData: true)
    }
  }

  @Test func refusesToBreakALinkThatGoesThroughTheData() throws {
    let setup = try Setup()
    try setup.mac.write("home/.agents/skills/other/SKILL.md", "other")
    for folder in [".claude", ".claude-personal"] {
      try FileManager.default.removeItem(atPath: setup.mac.path("home/\(folder)/skills"))
    }
    try setup.mac.link("home/.claude-personal/skills", to: "home/.agents/skills")
    try setup.mac.link("home/.claude/skills", to: "home/.claude-personal/skills")
    #expect(throws: EditError.self) { try setup.editor.remove("personal", deleteData: true) }
    #expect(setup.exists("home/.claude/skills/other/SKILL.md"))
  }

  @Test func dryRunsChangeNothing() throws {
    let setup = try Setup()
    let before = try setup.mac.snapshot()
    #expect(try !setup.editor.rename("personal", to: "Home", dryRun: true).isEmpty)
    #expect(
      try !setup.editor.setIcon(.color(IconColor.palette[0].color), of: "personal", dryRun: true)
        .isEmpty)
    #expect(try !setup.editor.remove("personal", deleteData: true, dryRun: true).isEmpty)
    #expect(try setup.mac.snapshot() == before)
  }
}
