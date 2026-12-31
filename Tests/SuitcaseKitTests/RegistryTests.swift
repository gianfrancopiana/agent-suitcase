import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct RegistryTests {
  @Test func savesPrivateFilesAndKeepsABackup() throws {
    let mac = try TemporaryMac.withTwoInstances()
    let file = mac.locations.registry
    #expect(try Registry.load(from: file) == Registry())

    let first = Adoption(found: [mac.find()[0]], registry: Registry()).registry
    try first.save(to: file)
    #expect(try Registry.load(from: file) == first)

    let second = Adoption(found: mac.find(), registry: Registry()).registry
    try second.save(to: file)
    let backup = Registry.backup(of: file)
    #expect(try Registry.load(from: file) == second)
    #expect(try Registry.load(from: backup) == first)
    for path in [file.path, backup.path] {
      let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]
      #expect(mode as? Int == 0o600)
    }
  }

  @Test func knowsIfNobodyOpenedAnApp() throws {
    let mac = try TemporaryMac()
    let folder = mac.locations.home.appending(path: "Claude-new")
    func instance(isDefault: Bool = false) -> Instance {
      Instance(
        isDefault: isDefault, app: nil, launcher: nil, desktopData: folder.path, codeData: nil)
    }
    #expect(!instance().isUnopened)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(instance().isUnopened)
    #expect(!instance(isDefault: true).isUnopened)
    try mac.write("home/Claude-new/.DS_Store", "")
    #expect(instance().isUnopened)
    try mac.write("home/Claude-new/Preferences", "{}")
    #expect(!instance().isUnopened)
  }

  @Test func refusesAnUnusableFile() throws {
    let mac = try TemporaryMac()
    let path = "home/.config/agentsuitcase/profiles.json"
    let file = mac.locations.registry
    for text in ["", "{", "{\"version\": 1}"] {
      try mac.write(path, text)
      #expect(throws: RegistryError.unreadable(file)) { try Registry.load(from: file) }
    }
    try mac.write(path, "{\"version\": 3, \"future\": true}")
    #expect(throws: RegistryError.newerVersion(file)) { try Registry.load(from: file) }
  }

  @Test func keepsALinkedRegistry() throws {
    let mac = try TemporaryMac.withTwoInstances()
    try mac.write("dotfiles/profiles.json", "{\"version\":1,\"suitcases\":[]}")
    try mac.link("home/.config/agentsuitcase/profiles.json", to: "dotfiles/profiles.json")
    let registry = Adoption(found: mac.find(), registry: Registry()).registry
    try registry.save(to: mac.locations.registry)
    let link = try FileManager.default.destinationOfSymbolicLink(
      atPath: mac.locations.registry.path)
    #expect(link == mac.path("dotfiles/profiles.json"))
    #expect(try Registry.load(from: mac.root.appending(path: "dotfiles/profiles.json")) == registry)
  }

  @Test(arguments: [".config/agentsuitcase/profiles.json", ".config/agentsuitcase", ".config"])
  func refusesABrokenLink(item: String) throws {
    let mac = try TemporaryMac.withTwoInstances()
    let file = mac.locations.registry
    let link = mac.path("home/\(item)")
    try mac.link("home/\(item)", to: "disk/config")
    let before = try mac.snapshot()
    #expect(throws: RegistryError.brokenLink(link)) { try Registry.load(from: file) }
    // Not an empty registry in the place of the one that is missing.
    #expect(throws: RegistryError.brokenLink(link)) { try Registry.update(file) { _ in } }
    #expect(try mac.snapshot() == before)
  }

  @Test func secondAdoptionKeepsTheChoicesOfTheUser() throws {
    let mac = try TemporaryMac.withTwoInstances()
    var registry = Adoption(found: mac.find(), registry: Registry()).registry
    registry.suitcases[1].label = "Home"
    registry.suitcases[1].claude!.sharing["CLAUDE.md"] = .separate
    #expect(Adoption(found: mac.find(), registry: registry).added.isEmpty)

    try mac.desktopData("Claude-Client")
    let next = Adoption(found: mac.find(), registry: registry)
    #expect(next.added.map(\.id) == ["client"])
    #expect(Array(next.registry.suitcases.prefix(2)) == registry.suitcases)
  }

  @Test func numbersEqualLabelsInOrder() throws {
    let mac = try TemporaryMac.withTwoInstances()
    var found = mac.find()
    let registry = Adoption(found: [found.removeFirst()], registry: Registry()).registry
    var other = found[0]
    other.instance.desktopData += "-Other"
    found = [found[0], other].map { instance in
      var instance = instance
      instance.label = "Work"
      return instance
    }
    #expect(
      Adoption(found: found, registry: registry).added.map(\.id) == ["work-2", "work-3"])
  }

  @Test(arguments: [
    ("Client A", [], "client-a"), ("Work", ["work"], "work-2"),
    ("Work", ["work", "work-2"], "work-3"), ("🧳", [], "profile"),
  ])
  func makesUniqueIDs(label: String, taken: [String], expected: String) {
    #expect(Adoption.uniqueID(label, taken: taken) == expected)
  }

  @Test func ignoresARelativeConfigPath() {
    let environment = ["HOME": "/tmp/home", "XDG_CONFIG_HOME": "config"]
    #expect(
      Locations.current(environment: environment).registry.path
        == "/tmp/home/.config/agentsuitcase/profiles.json")
  }

  @Test func namesAnAppAsMacOSShowsIt() {
    func name(_ app: AgentApp, isDefault: Bool, _ path: String?, _ launcher: String?) -> String {
      Instance(
        app, isDefault: isDefault, app: path, launcher: launcher, desktopData: "/d", codeData: nil
      ).appName
    }
    #expect(name(.claude, isDefault: true, "/A/Claude.app", "/B/Claude Work.app") == "Claude")
    #expect(name(.chatgpt, isDefault: true, nil, nil) == "ChatGPT")
    #expect(
      name(.claude, isDefault: false, "/A/Old.app", "/B/Claude Job 1.5.app") == "Claude Job 1.5")
    #expect(name(.claude, isDefault: false, "/A/Claude Personal.app", nil) == "Claude Personal")
    #expect(name(.chatgpt, isDefault: false, nil, nil) == "ChatGPT")
  }
}
