import Foundation

@testable import SuitcaseKit

/// A temporary home folder and Applications folder. The test removes them at the end.
final class TemporaryMac {
  let root: URL
  let locations: Locations
  private let files = FileManager.default

  init() throws {
    root = files.temporaryDirectory.appending(path: "suitcase-\(UUID().uuidString)")
    locations = Locations(
      home: root.appending(path: "home"), applications: root.appending(path: "Applications"))
    try files.createDirectory(at: locations.home, withIntermediateDirectories: true)
  }

  deinit { try? files.removeItem(at: root) }

  func write(_ path: String, _ text: String = "") throws {
    try write(path, Data(text.utf8))
  }

  func write(_ path: String, _ data: Data) throws {
    try data.write(to: prepare(path))
  }

  func link(_ path: String, to target: String) throws {
    try files.createSymbolicLink(
      at: prepare(path), withDestinationURL: root.appending(path: target))
  }

  private func prepare(_ path: String) throws -> URL {
    let file = root.appending(path: path)
    try files.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    return file
  }

  func app(_ path: String, id: String, version: String? = nil, program: String = "") throws {
    var info = ["CFBundleIdentifier": id]
    info["CFBundleVersion"] = version
    try setInfo(info, of: path)
    try write("\(path)/Contents/MacOS/Program", program)
  }

  func setInfo(_ info: [String: Any], of app: String) throws {
    let data = try PropertyListSerialization.data(
      fromPropertyList: info, format: .binary, options: 0)
    try write("\(app)/Contents/Info.plist", data)
  }

  func desktopData(_ name: String) throws {
    try write("home/Library/Application Support/\(name)/claude_desktop_config.json", "{}")
  }

  func path(_ path: String) -> String { root.appending(path: path).path }

  func find() -> [FoundInstance] { Discovery(locations: locations).find() }

  /// Lists every file and its content, to prove that a command only reads.
  func snapshot() throws -> [String: Data] {
    var result: [String: Data] = [:]
    for name in try files.subpathsOfDirectory(atPath: root.path) {
      result[name] = (try? Data(contentsOf: root.appending(path: name))) ?? Data()
    }
    return result
  }

  /// The layout with a named default launcher and a separate app copy.
  static func withTwoInstances() throws -> TemporaryMac {
    let mac = try TemporaryMac()
    let claude = AgentApp.claude.bundleID
    try mac.app("Applications/Claude.app", id: claude)
    try mac.app(
      "home/Library/Application Support/Claude Profiles/Claude Personal.app", id: claude)
    for name in ["Work", "Personal"] {
      try mac.app(
        "home/Applications/Claude \(name).app", id: "com.example.\(name)",
        program: "--user-data-dir=")
    }
    try mac.desktopData("Claude")
    try mac.desktopData("Claude-Personal")
    try mac.write("home/.claude/skills/review/SKILL.md", "review")
    try mac.write("home/.claude/CLAUDE.md", "rules")
    try mac.write("home/.claude-personal/CLAUDE.md", "rules")
    try mac.link("home/.claude-personal/skills/review", to: "home/.claude/skills/review")
    return mac
  }
}
