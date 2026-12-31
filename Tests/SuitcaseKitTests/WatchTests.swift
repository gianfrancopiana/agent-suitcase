import AppKit
import Testing

@testable import SuitcaseKit

@Suite struct WatchTests {
  private let mac: TemporaryMac
  private var registry: Registry
  private let copy: String
  private let launcher: String

  init() throws {
    mac = try TemporaryMac.withTwoInstances()
    registry = Adoption(found: mac.find(), registry: Registry()).registry
    copy = mac.path("home/Library/Application Support/Claude Profiles/Claude Personal.app")
    launcher = mac.path("home/Applications/Claude Personal.app")
  }

  private func start(_ command: String) -> WrongStart? {
    WrongStart(command: command, registry: registry, locations: mac.locations)
  }

  // MARK: - Wrong starts

  @Test func findsACopyWithoutItsFlag() {
    for command in ["\(copy)/Contents/MacOS/Claude", "\(copy)/Contents/MacOS/Claude --hidden"] {
      #expect(start(command)?.launcher.path == launcher)
    }
  }

  @Test func acceptsACopyWithAFlag() {
    let data = mac.path("home/Library/Application Support/Claude-Personal")
    #expect(start("\(copy)/Contents/MacOS/Claude --user-data-dir=\(data)") == nil)
    #expect(start("\(copy)/Contents/MacOS/Claude --user-data-dir=/tmp/other") == nil)
  }

  @Test func ignoresOtherPrograms() {
    #expect(start("\(mac.path("Applications/Claude.app"))/Contents/MacOS/Claude") == nil)
    #expect(start("\(copy)/Contents/MacOS/ClaudeHelper") == nil)
    #expect(start("\(copy)/Contents/Helpers/chrome-native-host") == nil)
    #expect(start("/Applications/Other.app/Contents/MacOS/Claude") == nil)
  }

  @Test func keepsACopyOpenIfItsLauncherIsMissing() throws {
    try FileManager.default.removeItem(atPath: launcher)
    #expect(start("\(copy)/Contents/MacOS/Claude") == nil)
  }

  @Test func correctsOnlyARecentStart() {
    let now = Date()
    #expect(WrongStart.isRecent(now.addingTimeInterval(-5), now: now))
    // `watch on` must not close a copy that holds work.
    #expect(!WrongStart.isRecent(now.addingTimeInterval(-600), now: now))
    #expect(!WrongStart.isRecent(nil, now: now))
  }

  // MARK: - Background item

  private func item(_ canLoad: Bool = true) -> WatchItem {
    WatchItem(
      locations: mac.locations,
      actions: SystemActions(
        discard: { _ in nil }, open: { _, _ in true }, sign: { _ in }, register: { _ in },
        load: { _, _ in canLoad }))
  }

  private func source(_ content: String) throws -> URL {
    try mac.write("program/suitcase", content)
    return mac.root.appending(path: "program/suitcase")
  }

  @Test func installsUpdatesAndRemovesTheItem() throws {
    let before = try mac.snapshot()
    _ = try item().turnOn(program: source("one"))
    let info = try #require(NSDictionary(contentsOf: item().propertyList))
    #expect(info["ProgramArguments"] as? [String] == [item().program.path, "watch", "run"])
    #expect(
      info["EnvironmentVariables"] as? [String: String]
        == ["XDG_CONFIG_HOME": mac.locations.configHome.path])
    _ = try item().turnOn(program: source("two"))
    #expect(try String(contentsOf: item().program, encoding: .utf8) == "two")
    // The installed copy can update itself.
    _ = try item().turnOn(program: item().program)
    #expect(try String(contentsOf: item().program, encoding: .utf8) == "two")
    #expect(try item().turnOff().count == 4)
    #expect(try item().turnOff().isEmpty)
    let files = try mac.snapshot().filter { !$0.value.isEmpty && $0.key != "program/suitcase" }
    #expect(files == before.filter { !$0.value.isEmpty })
  }

  @Test func theItemIsAnAppForLinks() throws {
    try mac.write("home/.config/agentsuitcase/watch/suitcase", "old command")
    _ = try item().turnOn(program: source("one"))
    let info = LaunchPlan.info(of: item().app)
    #expect(info["CFBundleIdentifier"] as? String == WatchItem.bundleID)
    let icon = item().app.appending(path: "Contents/Resources/\(info["CFBundleIconFile"] ?? "")")
    #expect(NSImage(contentsOf: icon)?.isValid == true)
    let types = info["CFBundleURLTypes"] as? [[String: Any]]
    #expect(types?.first?["CFBundleURLSchemes"] as? [String] == ["claude"])
    let folder = item().app.deletingLastPathComponent().path
    let items = try FileManager.default.contentsOfDirectory(atPath: folder)
    #expect(items == ["Agent Suitcase Links.app"])
  }

  @Test func saysIfNoCopyNeedsTheItem() throws {
    try registry.save(to: mac.locations.registry)
    #expect(!item().isUnused)
    _ = try item().turnOn(program: source("one"))
    #expect(!item().isUnused)
    var rest = registry
    rest.suitcases.removeAll { !$0.isDefault }
    try rest.save(to: mac.locations.registry)
    #expect(item().isUnused)
  }

  // MARK: - Links

  @Test func findsTheSuitcaseOfAnOpenApp() throws {
    func label(_ command: String) -> String? {
      LinkReceiver.label(of: command, in: registry)
    }
    let data = mac.path("home/Library/Application Support/Claude-Personal")
    let original = mac.path("Applications/Claude.app") + "/Contents/MacOS/Claude"
    let personal = try #require(label("\(copy)/Contents/MacOS/Claude --user-data-dir=\(data)"))
    let standard = try #require(label(original))
    #expect(personal != standard)
    #expect(registry.suitcases.first { $0.label == standard }?.instances.first?.isDefault == true)
    // A wrong start shows the default data, but the watch closes it.
    #expect(label("\(copy)/Contents/MacOS/Claude") == nil)
    #expect(label("\(original) --user-data-dir=/tmp/other") == nil)
  }

  @Test func knowsTheLinkOfALogin() throws {
    #expect(LinkReceiver.isLogin(try #require(URL(string: "claude://login/google-auth?code=x"))))
    #expect(!LinkReceiver.isLogin(try #require(URL(string: "claude://claude.ai/chat/1"))))
  }

  @Test func aDryRunChangesNothing() throws {
    let program = try source("one")
    let before = try mac.snapshot()
    #expect(try item().turnOn(program: program, dryRun: true).count == 4)
    #expect(try mac.snapshot() == before)
  }

  @Test func saysIfMacOSDoesNotStartTheItem() throws {
    #expect(throws: Failure.self) { try item(false).turnOn(program: source("one")) }
  }

  @Test func reportsTheStateOfTheItem() throws {
    func findings(_ commands: [String]) throws -> [Finding] {
      try Doctor(
        registry: registry, locations: mac.locations, program: nil,
        probe: SystemProbe(commandLines: { commands }, isSigned: { _, _ in true })
      ).examine().flatMap(\.findings).filter { $0.subject == WatchItem.subject }
    }
    // Only the copy has the finding, because the default app needs no flag.
    #expect(try findings([]).map(\.level) == [.notice])
    _ = try item().turnOn(program: source("one"))
    #expect(try findings([]).map(\.level) == [.problem])
    #expect(try findings(["\(item().program.path) watch run"]).isEmpty)
  }
}
