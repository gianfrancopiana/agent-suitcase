import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct RefreshTests {
  private struct Setup {
    let mac: TemporaryMac
    /// The launcher with this name cannot be signed.
    var unsignable: String?

    init() throws {
      mac = try .withTwoInstances()
      for app in AgentApp.allCases {
        try mac.app("Applications/\(app.name).app", id: app.bundleID, version: "2.0")
      }
      try build("old")
      try Adoption(found: mac.find(), registry: Registry()).registry.save(
        to: mac.locations.registry)
      let creator = Creator(
        locations: mac.locations, program: program, probe: probe, actions: actions)
      for app in AgentApp.allCases { _ = try creator.add("Client", app: app) }
      _ = try creator.add("Studio")
    }

    var program: URL { mac.root.appending(path: "program/suitcase") }
    var probe: SystemProbe {
      SystemProbe(commandLines: { [] }, isSigned: { _, _ in true }, hasLogin: { _ in false })
    }
    var actions: SystemActions {
      let unsignable = unsignable
      return SystemActions(
        discard: { _ in nil }, open: { _, _ in true },
        sign: { app in
          let name = LaunchPlan.info(of: app)["CFBundleName"] as? String
          if let unsignable, name == unsignable { throw EditError.cannotSign(app.path) }
        }, register: { _ in })
    }
    var editor: Editor {
      Editor(locations: mac.locations, program: program, probe: probe, actions: actions)
    }

    /// Replaces the `suitcase` command.
    func build(_ name: String) throws { try mac.write("program/suitcase", Self.program(name)) }
    func launcher(_ name: String) -> URL {
      mac.root.appending(path: "home/Applications/\(name).app")
    }
    func content(_ name: String) throws -> Data {
      try Data(contentsOf: launcher(name).appending(path: "Contents/MacOS/suitcase"))
    }
    func registry() throws -> Registry { try Registry.load(from: mac.locations.registry) }
    /// The suitcases and apps with an old launcher.
    func old() throws -> [String] {
      try Doctor(registry: registry(), locations: mac.locations, program: program, probe: probe)
        .examine().flatMap { diagnosis in
          diagnosis.findings.filter { $0.subject == Finding.launcherProgram }
            .map { "\(diagnosis.id) \($0.app!.rawValue)" }
        }
    }

    /// The suitcases and apps with a deleted launcher that `refresh` can repair.
    func lost() throws -> [String] {
      try Doctor(registry: registry(), locations: mac.locations, program: program, probe: probe)
        .examine().flatMap { diagnosis in
          diagnosis.findings.filter(\.isLostLauncher).map { "\(diagnosis.id) \($0.app!.rawValue)" }
        }
    }

    /// The smallest file that macOS accepts as the start of a program, then a signature.
    static func program(_ build: String, signature: String = "") -> Data {
      func numbers(_ values: UInt32...) -> Data {
        values.reduce(into: Data()) { data, value in
          withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
      }
      let id = Data(build.utf8.prefix(16)) + Data(count: max(0, 16 - build.utf8.count))
      // A different command comes first.
      return numbers(0xfeed_facf, 0, 0, 2, 2, 40, 0, 0) + numbers(0x32, 16, 0, 0)
        + numbers(0x1b, 24) + id + Data(signature.utf8)
    }
  }

  @Test func updatesOnlyTheOldLaunchersOfThisTool() throws {
    let setup = try Setup()
    #expect(try setup.old().isEmpty)
    #expect(try setup.editor.refresh().isEmpty)

    try setup.build("new")
    #expect(try setup.old() == ["client claude", "client chatgpt", "studio claude"])
    let before = try setup.mac.snapshot()
    let changes = try setup.editor.refresh(dryRun: true)
    #expect(changes.count == 3 && changes[0].contains("~/Applications/Claude Client.app"))
    #expect(try setup.mac.snapshot() == before)

    let info = NSDictionary(
      dictionary: LaunchPlan.info(of: setup.launcher("ChatGPT Client")))
    let registry = try setup.registry()
    #expect(try setup.editor.refresh() == changes)
    for name in ["Claude Client", "ChatGPT Client", "Claude Studio"] {
      #expect(try setup.content(name) == Setup.program("new"))
    }
    // The settings, the registry, and the launcher of another tool stay.
    #expect(info.isEqual(to: LaunchPlan.info(of: setup.launcher("ChatGPT Client"))))
    #expect(try setup.registry() == registry)
    #expect(
      !FileManager.default.fileExists(
        atPath: setup.launcher("Claude Personal").appending(path: "Contents/MacOS/suitcase").path))
    // Each old launcher has a backup.
    let backups = try FileManager.default.subpathsOfDirectory(
      atPath: setup.mac.locations.backups.path)
    #expect(backups.filter { $0.hasSuffix("Contents/MacOS/suitcase") }.count == 3)
    #expect(try setup.old().isEmpty && setup.editor.refresh().isEmpty)
  }

  @Test func removesTheMarkOfADownload() throws {
    let setup = try Setup()
    try setup.build("new")
    let mark = "com.apple.quarantine"
    let value = Array("0083;00000000;Safari;".utf8)
    #expect(setxattr(setup.program.path, mark, value, value.count, 0, 0) == 0)
    _ = try setup.editor.refresh()
    _ = try Creator(
      locations: setup.mac.locations, program: setup.program, probe: setup.probe,
      actions: setup.actions
    ).add("Third")
    for name in ["Claude Client", "Claude Third"] {
      let program = setup.launcher(name).appending(path: "Contents/MacOS/suitcase")
      #expect(try setup.content(name) == Data(contentsOf: setup.program))
      #expect(getxattr(program.path, mark, nil, 0, 0, 0) == -1)
    }
  }

  @Test func updatesOneSuitcase() throws {
    let setup = try Setup()
    try setup.build("new")
    #expect(try setup.editor.refresh("studio").count == 1)
    #expect(try setup.old() == ["client claude", "client chatgpt"])
    #expect(throws: RuleError.self) { try setup.editor.refresh("other") }
  }

  @Test func storesTheFolderOfTheRegistry() throws {
    let setup = try Setup()
    var info = LaunchPlan.info(of: setup.launcher("Claude Studio"))
    var plan = try #require(LaunchPlan(info: info))
    // A launcher can be without it.
    plan.configHome = nil
    info[LaunchPlan.key] = plan.values
    try setup.mac.setInfo(info, of: "home/Applications/Claude Studio.app")
    try setup.build("new")
    _ = try setup.editor.refresh()
    let result = LaunchPlan(info: LaunchPlan.info(of: setup.launcher("Claude Studio")))
    #expect(result?.configHome == setup.mac.locations.configHome.path)
  }

  @Test func putsTheLaunchersBackAfterAFailure() throws {
    var setup = try Setup()
    try setup.build("new")
    setup.unsignable = "ChatGPT Client"
    #expect(throws: EditError.self) { try setup.editor.refresh("client") }
    for name in ["Claude Client", "ChatGPT Client"] {
      #expect(try setup.content(name) == Setup.program("old"))
    }
    setup.unsignable = nil
    #expect(try setup.editor.refresh("client").count == 2)
  }

  @Test func repairsADamagedProgram() throws {
    let setup = try Setup()
    try setup.mac.write("home/Applications/Claude Studio.app/Contents/MacOS/suitcase", "damaged")
    #expect(try setup.old() == ["studio claude"])
    _ = try setup.editor.refresh()
    #expect(try setup.content("Claude Studio") == Setup.program("old"))

    try FileManager.default.removeItem(
      at: setup.launcher("Claude Studio").appending(path: "Contents/MacOS"))
    #expect(try setup.editor.refresh().count == 1)
    #expect(try setup.content("Claude Studio") == Setup.program("old"))
  }

  @Test func keepsALauncherOfAnotherSuitcase() throws {
    let setup = try Setup()
    let files = FileManager.default
    // For example, the user puts a backup in the wrong place.
    try files.removeItem(at: setup.launcher("Claude Studio"))
    try files.copyItem(at: setup.launcher("Claude Client"), to: setup.launcher("Claude Studio"))
    try setup.build("new")
    #expect(try setup.old() == ["client claude", "client chatgpt"])
    #expect(try setup.editor.refresh("studio").isEmpty)
  }

  @Test func makesADeletedLauncherAgain() throws {
    let setup = try Setup()
    let files = FileManager.default
    let info = NSDictionary(dictionary: LaunchPlan.info(of: setup.launcher("Claude Client")))
    let icon = setup.launcher("Claude Client").appending(path: "Contents/Resources/Profile.icns")
    let color = try color(of: icon)
    for app in AgentApp.allCases {
      try files.removeItem(at: setup.launcher("\(app.name) Client"))
    }
    #expect(try setup.lost() == ["client claude", "client chatgpt"])

    let before = try setup.mac.snapshot()
    let changes = try setup.editor.refresh("client", dryRun: true)
    #expect(changes.count == 2 && changes[0].contains("~/Applications/Claude Client.app"))
    #expect(try setup.mac.snapshot() == before)

    let registry = try setup.registry()
    #expect(try setup.editor.refresh() == changes)
    #expect(info.isEqual(to: LaunchPlan.info(of: setup.launcher("Claude Client"))))
    #expect(try setup.content("ChatGPT Client") == Setup.program("old"))
    #expect(try self.color(of: icon) == color)
    #expect(try setup.registry() == registry)
    #expect(try setup.lost().isEmpty && setup.editor.refresh().isEmpty)
  }

  /// The color of the tile, below the logo.
  private func color(of icon: URL) throws -> [Int] {
    let image = try IconImage(contentsOf: icon)
    var color: [Int] = []
    _ = try IconImage.bitmap(64) { context in
      context.draw(image.image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
      let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
      // Two conversions can change a value by a small step.
      color = (0..<4).map { Int(bytes[54 * context.bytesPerRow + 32 * 4 + $0]) / 16 }
    }
    return color
  }

  @Test func makesALauncherThatTheRegistryDoesNotHave() throws {
    let setup = try Setup()
    try FileManager.default.removeItem(at: setup.launcher("Claude Studio"))
    try Registry.update(setup.mac.locations.registry) {
      $0.suitcases[try $0.index(of: "studio")].claude?.launcher = nil
    }
    #expect(try setup.editor.refresh().count == 1)
    #expect(
      try setup.registry().suitcase("studio").claude?.launcher
        == setup.launcher("Claude Studio").path)
    #expect(try setup.content("Claude Studio") == Setup.program("old"))
  }

  @Test func forgetsTheDeletedLauncherOfADefaultApp() throws {
    let setup = try Setup()
    let standard = try #require(
      try setup.registry().suitcases.first { $0.claude?.isDefault == true })
    try FileManager.default.removeItem(atPath: try #require(standard.claude?.launcher))
    #expect(try setup.lost() == ["\(standard.id) claude"])
    #expect(try setup.editor.refresh().count == 1)
    #expect(try setup.registry().suitcase(standard.id).claude?.launcher == nil)
    #expect(try setup.lost().isEmpty)
  }

  @Test func keepsTheRegistryIfANewLauncherFails() throws {
    var setup = try Setup()
    for app in AgentApp.allCases {
      try FileManager.default.removeItem(at: setup.launcher("\(app.name) Client"))
    }
    let before = try setup.mac.snapshot()
    setup.unsignable = "ChatGPT Client"
    #expect(throws: EditError.self) { try setup.editor.refresh() }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func usesTheNewNameAfterARename() throws {
    let setup = try Setup()
    try FileManager.default.removeItem(at: setup.launcher("Claude Studio"))
    _ = try setup.editor.rename("studio", to: "Office")
    #expect(try setup.editor.refresh().count == 1)
    let launcher = setup.launcher("Claude Office")
    #expect(try setup.registry().suitcase("studio").claude?.launcher == launcher.path)
    #expect(LaunchPlan.info(of: launcher)["CFBundleName"] as? String == "Claude Office")
    #expect(try setup.lost().isEmpty)
  }

  @Test func keepsABrokenLinkInThePlaceOfALauncher() throws {
    let setup = try Setup()
    let launcher = setup.launcher("Claude Studio")
    try FileManager.default.removeItem(at: launcher)
    try setup.mac.link("home/Applications/Claude Studio.app", to: "missing.app")
    #expect(try setup.lost().isEmpty && setup.editor.refresh().isEmpty)
    #expect(FileManager.default.isLink(launcher))
  }

  @Test func doesNotReplaceALauncherOnAMissingDisk() throws {
    let setup = try Setup()
    try Registry.update(setup.mac.locations.registry) {
      $0.suitcases[try $0.index(of: "studio")].claude?.launcher =
        "/Volumes/suitcase-\(UUID().uuidString)/Claude Studio.app"
    }
    #expect(try setup.lost().isEmpty && setup.editor.refresh().isEmpty)
  }

  @Test func refusesALauncherThatChangedAfterTheCheck() throws {
    let setup = try Setup()
    let instance = try #require(try setup.registry().suitcase("studio").claude)
    let before = try setup.mac.snapshot()
    // One is from another tool, and one is from another suitcase.
    for name in ["Claude Personal", "Claude Client"] {
      let launcher = Launcher(url: setup.launcher(name), actions: setup.actions)
      let program = Launcher.Program(
        command: setup.program, configHome: setup.mac.locations.configHome, instance: instance)
      #expect(throws: EditError.self) {
        try launcher.edit(
          .init(program: program), backup: setup.mac.root.appending(path: "backup"))
      }
    }
    #expect(try setup.mac.snapshot() == before)
  }

  @Test func keepsALauncherThatStartsAnotherProgram() throws {
    let setup = try Setup()
    var info = LaunchPlan.info(of: setup.launcher("Claude Studio"))
    info["CFBundleExecutable"] = "other"
    try setup.mac.setInfo(info, of: "home/Applications/Claude Studio.app")
    try setup.build("new")
    #expect(try setup.editor.refresh("studio").isEmpty)
  }

  @Test func identifiesABuild() throws {
    let mac = try TemporaryMac()
    func id(_ content: Data) throws -> BuildID? {
      try mac.write("file", content)
      return BuildID(contentsOf: mac.root.appending(path: "file"))
    }
    let first = try #require(try id(Setup.program("first")))
    // A signature is not a part of the build.
    #expect(try id(Setup.program("first", signature: "signature")) == first)
    #expect(try id(Setup.program("second")) != first)
    for content in [Data(), Data("text".utf8), Setup.program("first").prefix(60)] {
      #expect(try id(content) == nil)
    }
    // Apple makes this program for two processor types.
    let system = URL(filePath: "/bin/ls")
    #expect(BuildID(contentsOf: system) != nil)
    // The first part is complete, but the second is not.
    let content = try Data(contentsOf: system)
    #expect(try id(content) == BuildID(contentsOf: system))
    #expect(try id(content.prefix(content.count / 4)) == nil)
    #expect(BuildID(contentsOf: mac.root.appending(path: "missing")) == nil)
    #expect(BuildID(contentsOf: mac.root) == nil)
    let pipe = mac.root.appending(path: "pipe")
    #expect(mkfifo(pipe.path, 0o600) == 0)
    #expect(BuildID(contentsOf: pipe) == nil)
  }
}
