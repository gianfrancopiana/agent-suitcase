import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct UpkeepTests {
  private let mac: TemporaryMac
  private let program: URL
  private let probe = SystemProbe(
    commandLines: { [] }, isSigned: { _, _ in true }, hasLogin: { _ in false })
  private let actions = SystemActions(
    discard: { _ in nil }, open: { _, _ in true }, sign: { _ in }, register: { _ in },
    load: { _, _ in true })

  init() throws {
    mac = try .withTwoInstances()
    program = mac.root.appending(path: "program/suitcase")
    try Adoption(found: mac.find(), registry: Registry()).registry.save(to: mac.locations.registry)
  }

  private var upkeep: Upkeep {
    Upkeep(locations: mac.locations, program: program, probe: probe, actions: actions)
  }
  private func registry() throws -> Registry { try Registry.load(from: mac.locations.registry) }

  private func due(_ watch: WatchItem.State = .on) throws -> [Upkeep.Work] {
    let registry = try registry()
    let doctor = Doctor(
      registry: registry, locations: mac.locations, program: program, probe: probe)
    return upkeep.due(
      try doctor.examine(), watch: watch, originals: upkeep.originals(registry))
  }

  @Test func doesNothingWithoutAReason() throws {
    #expect(try due().isEmpty)
  }

  @Test func keepsTheWatchOnWhileAnAppCopyNeedsIt() throws {
    for state in [WatchItem.State.off, .stopped, .old] { #expect(try due(state) == [.watch]) }
    // The original apps always open with their own data.
    try Registry.update(mac.locations.registry) { registry in
      registry.suitcases.removeAll { $0.instances.contains { !$0.isDefault } }
    }
    let rest = try registry()
    #expect(!rest.suitcases.isEmpty)
    for state in [WatchItem.State.off, .stopped, .old] { #expect(try due(state).isEmpty) }
    // A different program can remove the last copy after `due`.
    try upkeep.perform(.watch)
    let item = WatchItem(locations: mac.locations, actions: actions)
    #expect(!FileManager.default.fileExists(atPath: item.propertyList.path))
  }

  @Test func addsMissingLinksButMovesNoFile() throws {
    try mac.write("home/.claude/skills/deploy/SKILL.md", "deploy")
    _ = try Registry.update(mac.locations.registry) {
      try $0.set(.shared, for: "skills", in: "personal")
      // This suitcase has its own copy of the file. A link would replace it.
      return try $0.set(.shared, for: "CLAUDE.md", in: "personal")
    }
    let work = try due()
    let link = mac.path("home/.claude-personal/skills/deploy")
    #expect(work == [.links("personal", [link])])
    for work in work { try upkeep.perform(work) }
    #expect(
      try FileManager.default.destinationOfSymbolicLink(atPath: link)
        == mac.path("home/.claude/skills/deploy"))
    #expect(!FileManager.default.isLink(URL(filePath: mac.path("home/.claude-personal/CLAUDE.md"))))
    #expect(try due().isEmpty)
  }

  @Test func offersAnAppThatTheUserInstalledLater() throws {
    try mac.app("Applications/ChatGPT.app", id: AgentApp.chatgpt.bundleID)
    try mac.write("home/Library/Application Support/Codex/Local Storage/x")
    let originals = upkeep.originals(try registry())
    #expect(originals.added.isEmpty)
    #expect(originals.gained.count == 1)
    // The user must agree, because only the user knows the account.
    #expect(try due().isEmpty)
  }

  @Test func doesNotOfferARemovedSuitcase() throws {
    _ = try Registry.update(mac.locations.registry) { registry in
      registry.suitcases.removeAll { $0.id == "personal" }
    }
    #expect(upkeep.originals(try registry()).isEmpty)
  }

  @Test func findsTheDataOfARemovedSuitcase() throws {
    var registry = try registry()
    #expect(registry.keptApps("Personal").isEmpty)
    let index = try registry.index(of: "personal")
    registry.removed = [registry.suitcases.remove(at: index)]
    #expect(registry.keptApps(" personal ") == [.claude])
    #expect(registry.keptApps("Other").isEmpty)
    for folder in registry.removed![0].instances.flatMap(\.dataFolders) {
      try FileManager.default.removeItem(atPath: folder)
    }
    #expect(registry.keptApps("Personal").isEmpty)
  }
}
