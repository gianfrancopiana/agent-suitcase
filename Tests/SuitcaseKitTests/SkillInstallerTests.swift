import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct SkillInstallerTests {
  private func installer(_ mac: TemporaryMac) -> SkillInstaller {
    SkillInstaller(
      registry: Adoption(found: mac.find(), registry: Registry()).registry, locations: mac.locations
    )
  }

  @Test func linksOneCopyIntoEachAgent() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.codex/config.toml")
    let installer = installer(mac)
    #expect(installer.places().map(\.state) == [.missing, .missing, .missing])
    #expect(try installer.install().map(\.state) == [.linked, .linked, .linked])
    for folder in [".claude", ".claude-personal", ".agents"] {
      let link = mac.path("home/\(folder)/skills/suitcase")
      #expect(
        try FileManager.default.destinationOfSymbolicLink(atPath: link) == installer.source.path)
      #expect(
        try String(contentsOfFile: link + "/SKILL.md", encoding: .utf8) == SkillInstaller.text)
    }
    let before = try mac.snapshot()
    _ = try installer.install()
    #expect(try mac.snapshot() == before)
    // Both suitcases have the same skill, so the shared rule stays correct.
    #expect(mac.find()[1].instance.sharing["skills"] == .shared)
  }

  @Test func leavesCodexAloneIfItIsNotInstalled() throws {
    let mac = try TemporaryMac.withTwoInstances()
    _ = try installer(mac).install()
    #expect(!FileManager.default.fileExists(atPath: mac.path("home/.agents")))
  }

  @Test func neverReplacesTheSkillOfAnotherOwner() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.claude/skills/suitcase/SKILL.md", "mine")
    let installer = installer(mac)
    #expect(try installer.install().map(\.state) == [.blocked, .linked])
    _ = try installer.uninstall()
    #expect(
      try String(contentsOfFile: mac.path("home/.claude/skills/suitcase/SKILL.md"), encoding: .utf8)
        == "mine")
    #expect(
      !FileManager.default.isLink(mac.root.appending(path: "home/.claude-personal/skills/suitcase"))
    )
    #expect(!installer.isInstalled)
  }

  @Test func oneLinkServesALinkedSkillsFolder() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.agents/skills/other/SKILL.md")
    try FileManager.default.removeItem(atPath: mac.path("home/.claude/skills"))
    try mac.link("home/.claude/skills", to: "home/.agents/skills")
    #expect(try installer(mac).install().allSatisfy { $0.state == .linked })
  }

  @Test func repairsTheSkillAndReportsAnOldVersion() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let registry = Adoption(found: mac.find(), registry: Registry()).registry
    let installer = installer(mac)
    _ = try installer.install()
    try mac.write("home/.config/agentsuitcase/skills/suitcase/SKILL.md", "old")
    let doctor = Doctor(
      registry: registry, locations: mac.locations,
      probe: SystemProbe(commandLines: { [] }, isSigned: { _, _ in true }))
    #expect(try doctor.examine().flatMap(\.findings).filter { $0.subject == "Skill" }.count == 1)
    _ = try installer.install()
    #expect(try doctor.examine().flatMap(\.findings).filter { $0.subject == "Skill" }.isEmpty)
  }

  @Test func hasAValidHeader() {
    let lines = SkillInstaller.text.split(separator: "\n")
    #expect(lines[0] == "---" && lines[1] == "name: suitcase")
    #expect(lines[2].hasPrefix("description: ") && lines[2].count < 1024 && lines[3] == "---")
  }

  @Test func neverWritesOrDeletesThroughALinkedSource() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.agents/skills/suitcase/SKILL.md", "mine")
    try mac.link("home/.config/agentsuitcase/skills", to: "home/.agents/skills")
    let before = try mac.snapshot()
    #expect(throws: Failure.self) { try installer(mac).install() }
    #expect(throws: Failure.self) { try installer(mac).uninstall() }
    #expect(try mac.snapshot() == before)
  }

  @Test func uninstallKeepsAFileThatItDidNotWrite() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let installer = installer(mac)
    _ = try installer.install()
    try mac.write("home/.config/agentsuitcase/skills/suitcase/notes.md", "mine")
    _ = try installer.uninstall()
    #expect(try mac.snapshot()["home/.config/agentsuitcase/skills/suitcase/notes.md"] != nil)
    #expect(!installer.isInstalled)
  }

  @Test func reportsASuitcaseWithoutItsFolder() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let installer = installer(mac)
    try FileManager.default.removeItem(atPath: mac.path("home/.claude-personal"))
    let places = try installer.install()
    #expect(places.map(\.state) == [.linked, .unavailable])
    #expect(places[1].failure != nil)
    // The other links work, so the command did not fail.
    #expect(places.allSatisfy { !$0.isError })
    #expect(!FileManager.default.fileExists(atPath: mac.path("home/.claude-personal")))
  }

  @Test func reportsASuitcaseWithoutARegisteredFolder() throws {
    let mac = try TemporaryMac.withTwoInstances()
    var registry = Adoption(found: mac.find(), registry: Registry()).registry
    registry.suitcases[1].claude!.codeData = nil
    let places = try SkillInstaller(registry: registry, locations: mac.locations).install()
    #expect(places.map(\.state) == [.linked, .unavailable])
  }

  @Test func oneBadFolderDoesNotStopTheOtherLinks() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.codex/config.toml")
    try FileManager.default.removeItem(atPath: mac.path("home/.claude/skills"))
    try mac.link("home/.claude/skills", to: "home/nothing")
    let installer = installer(mac)
    #expect(try installer.install(dryRun: true).map { $0.failure == nil } == [false, true, true])
    let places = try installer.install()
    #expect(places.map(\.state) == [.missing, .linked, .linked])
    #expect(places.map(\.isError) == [true, false, false])
  }

  @Test func uninstallKeepsAFolderInThePlaceOfTheFile() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.config/agentsuitcase/skills/suitcase/SKILL.md/mine.md", "mine")
    let before = try mac.snapshot()
    _ = try installer(mac).uninstall()
    #expect(try mac.snapshot() == before)
  }

  @Test func keepsABackupOfAnEditedSkill() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let installer = installer(mac)
    _ = try installer.install()
    try mac.write("home/.config/agentsuitcase/skills/suitcase/SKILL.md", "my edit")
    _ = try installer.install()
    #expect(installer.isCurrent)
    let backups = try mac.snapshot().filter { $0.key.hasSuffix("skill/SKILL.md") }
    #expect(backups.values.map { String(decoding: $0, as: UTF8.self) } == ["my edit"])
  }

  @Test func reportsASkillThatItCannotRemove() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let installer = installer(mac)
    _ = try installer.install()
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o500], ofItemAtPath: installer.source.path)
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: installer.source.path)
    }
    #expect(throws: (any Error).self) { try installer.uninstall() }
    #expect(installer.places().allSatisfy { $0.state == .linked })
  }

  @Test func uninstallKeepsEditsAndChangesAllOrNothing() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let installer = installer(mac)
    _ = try installer.install()
    try mac.write("home/.config/agentsuitcase/skills/suitcase/SKILL.md", "my edit")
    let skills = mac.path("home/.claude-personal/skills")
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: skills)
    let before = try mac.snapshot()
    #expect(throws: Failure.self) { try installer.uninstall() }
    #expect(try mac.snapshot() == before)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: skills)
    #expect(try installer.uninstall().count == 2)
    let backups = try mac.snapshot().filter { $0.key.hasSuffix("skill/SKILL.md") }
    #expect(backups.values.map { String(decoding: $0, as: UTF8.self) } == ["my edit"])
  }
}
