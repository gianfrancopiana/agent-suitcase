import Foundation
import Testing

@testable import SuitcaseKit

@Suite struct DockEditorTests {
  private let mac: TemporaryMac
  private let settings = "home/Library/Preferences/com.apple.dock.plist"

  init() throws {
    mac = try TemporaryMac()
    try write([tile("file:///System/Applications/Mail.app/", id: "com.apple.mail")])
    try mac.app("home/Applications/Claude Work.app", id: "test.work")
  }

  private var editor: DockEditor { DockEditor(locations: mac.locations) }
  private var launcher: URL { URL(filePath: mac.path("home/Applications/Claude Work.app")) }

  private func tile(_ url: String, id: String) -> [String: Any] {
    [
      "GUID": 7, "tile-type": "file-tile",
      "tile-data": [
        "bundle-identifier": id, "book": Data([1, 2]),
        "file-data": ["_CFURLString": url, "_CFURLStringType": 15] as [String: Any],
      ] as [String: Any],
    ]
  }

  private func write(_ tiles: [[String: Any]]) throws {
    let all: [String: Any] = ["persistent-apps": tiles, "tilesize": 48]
    try mac.write(
      settings, PropertyListSerialization.data(fromPropertyList: all, format: .binary, options: 0))
  }

  private func read() throws -> (all: NSDictionary, tiles: [NSDictionary]) {
    let all = try #require(NSDictionary(contentsOf: URL(filePath: mac.path(settings))))
    return (all, try #require(all["persistent-apps"] as? [NSDictionary]))
  }

  @Test func addsALauncherAtTheEndAndKeepsTheRest() throws {
    let before = try read()
    try editor.add([launcher])
    let after = try read()
    #expect(after.tiles.count == 2)
    #expect(after.tiles[0] == before.tiles[0])
    #expect(after.all["tilesize"] as? Int == 48)
    #expect(editor.paths()?.contains(launcher.path) == true)
  }

  @Test func addsALauncherOnlyOnce() throws {
    try editor.add([launcher])
    try editor.add([launcher])
    #expect(try read().tiles.count == 2)
  }

  @Test func recognizesAPathWithoutAScheme() throws {
    try write([tile(launcher.path + "/", id: "test.work")])
    try editor.add([launcher])
    #expect(try read().tiles.count == 1)
  }

  @Test func replacesTheLauncherWithTheEarlierName() throws {
    let old = URL(filePath: mac.path("home/Applications/Claude Job.app")).absoluteString
    try write([
      tile(old, id: "test.work"), tile("file:///System/Applications/Mail.app/", id: "mail"),
    ])
    try editor.add([launcher])
    #expect(try read().tiles.count == 2)
    let first = try #require(try read().tiles[0]["tile-data"] as? NSDictionary)
    #expect(first["file-label"] as? String == "Claude Work")
  }

  @Test func findsItsOwnItemAfterANewName() throws {
    try editor.add([launcher])
    let new = URL(filePath: mac.path("home/Applications/Claude Job.app"))
    try FileManager.default.moveItem(at: launcher, to: new)
    try editor.add([new])
    #expect(try read().tiles.count == 2)
    #expect(editor.paths()?.contains(new.path) == true)
  }

  private var suitcase: Suitcase {
    Suitcase(
      id: "work", label: "Work",
      claude: Instance(
        isDefault: false, app: mac.path("home/Copies/Claude.app"), launcher: launcher.path,
        desktopData: "/d", codeData: nil))
  }

  @Test func takesOutARemovedSuitcase() throws {
    let before = try read()
    // The user can also keep the copy of the app in the Dock.
    let copy = URL(filePath: mac.path("home/Copies/Claude.app")).absoluteString
    try write(before.tiles.map { $0 as? [String: Any] ?? [:] } + [tile(copy, id: "claude")])
    try editor.add([launcher])
    let items = DockEditor.Items(suitcase)
    try FileManager.default.removeItem(at: launcher)
    try editor.remove(items)
    #expect(try read().tiles == before.tiles)
  }

  @Test func takesOutALauncherWithItsEarlierName() throws {
    let old = URL(filePath: mac.path("home/Applications/Claude Job.app")).absoluteString
    try write([tile(old, id: "test.work"), tile("file:///Gone.app/", id: "other")])
    let items = DockEditor.Items(suitcase)
    try FileManager.default.removeItem(at: launcher)
    try editor.remove(items)
    // An item of a different app stays, also if its app does not exist.
    #expect(editor.paths() == ["/Gone.app"])
  }

  @Test func keepsTheItemOfAnAppThatExists() throws {
    try editor.add([launcher])
    let before = try read()
    try editor.remove(DockEditor.Items(suitcase))
    #expect(try read().tiles == before.tiles)
  }

  @Test func leavesTheDockAloneWithoutAnItem() throws {
    let list = try PropertyListSerialization.data(
      fromPropertyList: [tile("file:///System/Applications/Mail.app/", id: "mail")],
      format: .binary, options: 0)
    let untouched = DockSettings(
      load: { list },
      save: { _ in
        Issue.record("The list must not change.")
        return false
      }, restart: { Issue.record("The Dock must not start again.") })
    let items = DockEditor.Items(suitcase)
    try FileManager.default.removeItem(at: launcher)
    try DockEditor(locations: mac.locations, settings: untouched).remove(items)
  }

  @Test func savesTheEarlierListFirst() throws {
    try editor.add([launcher])
    let folders = try FileManager.default.contentsOfDirectory(
      at: mac.locations.backups, includingPropertiesForKeys: nil)
    let backup = try #require(folders.first).appending(path: "com.apple.dock.plist")
    #expect((NSDictionary(contentsOf: backup)?["persistent-apps"] as? [Any])?.count == 1)
  }

  @Test func neverReplacesAListThatItCannotRead() throws {
    try mac.write(settings, "not a property list")
    #expect(throws: Failure.self) { try editor.add([launcher]) }
    let data = try Data(contentsOf: URL(filePath: mac.path(settings)))
    #expect(String(decoding: data, as: UTF8.self) == "not a property list")
  }

  @Test func refusesALauncherThatDoesNotExist() throws {
    let missing = URL(filePath: mac.path("home/Applications/Claude Home.app"))
    #expect(throws: Failure.self) { try editor.add([missing]) }
    #expect(try read().tiles.count == 1)
  }

  @Test func reportsADockThatBringsBackItsEarlierList() throws {
    let list = try PropertyListSerialization.data(
      fromPropertyList: [[String: Any]](), format: .binary, options: 0)
    let stubborn = DockSettings(load: { list }, save: { _ in true }, restart: {})
    #expect(throws: Failure.self) {
      try DockEditor(locations: mac.locations, settings: stubborn).add([launcher])
    }
  }

  /// The same functions of macOS as for the real Dock, but with settings that no program uses.
  @Test func changesPreferences() throws {
    // With a path, macOS keeps the file in the folder of the test.
    let domain = mac.path("com.agentsuitcase.test")
    defer {
      CFPreferencesSetAppValue("persistent-apps" as CFString, nil, domain as CFString)
      CFPreferencesAppSynchronize(domain as CFString)
    }
    let real = DockSettings.preferences(of: domain)
    #expect(real.load() == nil)
    let list = [tile("file:///System/Applications/Mail.app/", id: "com.apple.mail")]
    #expect(
      real.save(
        try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)))
    let quiet = DockSettings(load: real.load, save: real.save, restart: {})
    let editor = DockEditor(locations: mac.locations, settings: quiet)
    try editor.add([launcher])
    #expect(editor.paths() == ["/System/Applications/Mail.app", launcher.path])
  }
}
