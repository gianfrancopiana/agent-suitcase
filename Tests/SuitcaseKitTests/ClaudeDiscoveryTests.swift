import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct ClaudeDiscoveryTests {
  @Test func findsBothInstances() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let found = mac.find()
    try #require(found.map(\.label) == ["Work", "Personal"])

    #expect(found[0].instance.isDefault)
    #expect(found[0].instance.app == mac.path("Applications/Claude.app"))
    #expect(found[0].instance.launcher == mac.path("home/Applications/Claude Work.app"))
    #expect(found[0].instance.codeData == mac.path("home/.claude"))

    #expect(!found[1].instance.isDefault)
    #expect(
      found[1].instance.app
        == mac.path("home/Library/Application Support/Claude Profiles/Claude Personal.app"))
    #expect(found[1].instance.launcher == mac.path("home/Applications/Claude Personal.app"))
    #expect(found[1].instance.codeData == mac.path("home/.claude-personal"))
  }

  @Test func searchChangesNothing() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let before = try mac.snapshot()
    _ = mac.find()
    #expect(try mac.snapshot() == before)
  }

  @Test func readsTheLaunchersOfAnotherTool() throws {
    let mac = try TemporaryMac()
    let claude = AgentApp.claude.bundleID
    try mac.app("Applications/Claude.app", id: claude)
    try mac.app(
      "home/Library/Application Support/Claude Profile Launchers/Claude Second.app", id: claude)
    try mac.app(
      "home/Applications/Claude Work.app", id: "local.claudeprofiles.original",
      program: "--user-data-dir=")
    try mac.app(
      "home/Applications/Claude Personal.app", id: "local.claudeprofiles.second",
      program: "--user-data-dir=")
    try mac.desktopData("Claude")
    try mac.desktopData("Claude-Second")
    try mac.write("home/.claude-second/.instance.json", "{}")

    let found = mac.find()
    try #require(found.map(\.label) == ["Work", "Personal"])
    #expect(found[1].instance.codeData == mac.path("home/.claude-second"))
    #expect(found[1].instance.app?.hasSuffix("Claude Second.app") == true)
  }

  @Test func readsAnAppleScriptLauncher() throws {
    let mac = try TemporaryMac()
    try mac.desktopData("Claude-WORK")
    try mac.app("home/Applications/Claude WORK.app", id: "com.example.work")
    try mac.write(
      "home/Applications/Claude WORK.app/Contents/Resources/Scripts/main.scpt",
      "--user-data-dir=".data(using: .utf16BigEndian)!)
    let found = mac.find()
    try #require(found.count == 1)
    #expect(found[0].instance.launcher == mac.path("home/Applications/Claude WORK.app"))
  }

  @Test func ignoresFoldersAndAppsThatAreNotInstances() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.desktopData("Claude-3p")
    try mac.desktopData("Claude-Personal-3p")
    try mac.write("home/Library/Application Support/Claude-Notes/note.txt")
    try mac.app(
      "home/Applications/Claude Code URL Handler.app", id: "com.anthropic.handler",
      program: "--user-data-dir=")
    try mac.app("home/Applications/Claude Notes.app", id: "com.example.notes", program: "notes")
    #expect(mac.find().map(\.label) == ["Work", "Personal"])
  }

  @Test func doesNotGuessBetweenTwoLaunchers() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.app(
      "home/Applications/Claude Other.app", id: "com.example.other", program: "--user-data-dir=")
    let found = mac.find()
    #expect(found.first?.label == "Default")
    #expect(found.first?.instance.launcher == nil)
  }

  @Test func reportsMissingCodeData() throws {
    let mac = try TemporaryMac()
    try mac.desktopData("Claude-Client")
    let found = mac.find()
    #expect(found.first?.instance.codeData == nil)
    #expect(found.first?.instance.app == nil)
    #expect(found.first?.instance.sharing.isEmpty == true)
  }

  @Test func separatesLinksFromCopies() throws {
    let mac = try TemporaryMac.withTwoInstances()
    // A copy with the same text is not shared, because an edit reaches only one instance.
    #expect(mac.find()[1].instance.sharing == ["skills": .shared, "CLAUDE.md": .undecided])
  }

  @Test func missingAndBrokenLinksAreNotShared() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("home/.claude/skills/synced/account.json")
    #expect(mac.find()[1].instance.sharing["skills"] == .shared)

    try mac.write("home/.claude/commands/new.md")
    #expect(mac.find()[1].instance.sharing["commands"] == .undecided)

    try mac.link("home/.claude-personal/skills/old", to: "home/.claude/skills/old")
    #expect(mac.find()[1].instance.sharing["skills"] == .undecided)
  }

  @Test func marksUnconfirmedDetails() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.desktopData("Claude-Client")
    let found = mac.find()
    try #require(found.map(\.label) == ["Work", "Client", "Personal"])
    #expect(found.map(\.assumed) == [[.launcher], [.app], []])
  }

  @Test func ignoresASecondLauncherWithTheSameName() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.app(
      "Applications/Claude Personal.app", id: "com.example.Personal", program: "--user-data-dir=")
    #expect(mac.find().map(\.label) == ["Work", "Personal"])
  }

  @Test func bundleIDHasPriorityOverTheName() throws {
    let mac = try TemporaryMac()
    for folder in ["Claude", "Claude-Personal", "Claude-Second"] { try mac.desktopData(folder) }
    try mac.app(
      "home/Applications/Claude Personal.app", id: ClaudeDiscovery.LauncherBundleID.second,
      program: "--user-data-dir=")
    let launchers = mac.find().map(\.instance.launcher)
    #expect(launchers == [nil, nil, mac.path("home/Applications/Claude Personal.app")])
  }

  @Test func reportsABrokenSingleFile() throws {
    let mac = try TemporaryMac()
    try mac.desktopData("Claude-Client")
    try mac.write("home/.claude/.instance.json")
    try mac.link("home/.claude-client/CLAUDE.md", to: "home/.claude/CLAUDE.md")
    #expect(mac.find().first?.instance.sharing == ["CLAUDE.md": .undecided])
  }
}
