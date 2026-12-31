import Foundation

/// Installs one copy of the skill and links it into each supported agent.
public struct SkillInstaller {
  public static let text = String(decoding: PackageResources.SKILL_md, as: UTF8.self)
  static let name = "suitcase"
  /// The subject of a finding about the skill.
  public static let subject = "Skill"

  /// If this data folder of Claude Code has skills. The skill of this tool does not count, because
  /// each suitcase can have it.
  public static func hasOtherSkills(in codeData: String) -> Bool {
    let folder = URL(filePath: codeData).appending(path: "skills")
    return FileManager.default.visibleContents(of: folder).contains { $0.lastPathComponent != name }
  }

  public enum State: String, Encodable, Sendable { case linked, missing, blocked, unavailable }

  public struct Place: Encodable, Equatable, Sendable {
    /// The agent that reads the link.
    public let agent: String
    /// Nil if the suitcase has no Claude Code folder in the registry.
    public let link: String?
    public var state: State

    /// The reason that this agent cannot use the skill, or nil.
    public var failure: String?

    /// A suitcase without a Claude Code folder has no place for a skill. That is not an error.
    public var isError: Bool { failure != nil && state != .unavailable }
  }

  private let registry: Registry
  private let locations: Locations
  private let files = FileManager.default

  public init(registry: Registry, locations: Locations) {
    self.registry = registry
    self.locations = locations
  }

  /// The folder that each link points to.
  var source: URL { locations.skills.appending(path: Self.name) }
  private var file: URL { source.appending(path: "SKILL.md") }

  public var isInstalled: Bool { files.fileExists(atPath: file.path) }
  public var isCurrent: Bool { (try? String(contentsOf: file, encoding: .utf8)) == Self.text }

  public func places() -> [Place] {
    var places = registry.suitcases.compactMap { suitcase -> Place? in
      guard let claude = suitcase.claude else { return nil }
      let folder = claude.codeData.map { URL(filePath: $0) }
      return place(
        "Claude: \(suitcase.label)", folder,
        isAvailable: folder.flatMap(files.existingFolder) != nil)
    }
    // Codex and other agents read this folder, also in each ChatGPT suitcase. Codex keeps its own data in `.codex`.
    let agents = locations.codexSkills
    let codex = locations.defaultCodeData(.chatgpt)
    if registry.suitcases.contains(where: { $0.chatgpt != nil })
      || [agents, codex].contains(where: { files.existingFolder($0) != nil })
    {
      places.append(place("Codex", agents, isAvailable: true))
    }
    return places
  }

  private func place(_ agent: String, _ folder: URL?, isAvailable: Bool) -> Place {
    guard isAvailable, let folder else {
      return Place(
        agent: agent, link: folder?.appending(path: "skills/\(Self.name)").path,
        state: .unavailable, failure: "the suitcase has no Claude Code folder")
    }
    let skills = folder.appending(path: "skills")
    let link = skills.appending(path: Self.name)
    var place = Place(agent: agent, link: link.path, state: state(of: link))
    if place.state == .blocked { place.failure = "another item has this name" }
    if place.state == .missing {
      if Target(skills).isBroken {
        place.failure = "the `skills` folder is a broken link"
      } else if files.existingFolder(skills) != nil, !files.isWritableFile(atPath: skills.path) {
        place.failure = "macOS does not let you write to the `skills` folder"
      }
    }
    return place
  }

  private func state(of link: URL) -> State {
    if pointsToSource(link) { return .linked }
    return Target(link) == .absent ? .missing : .blocked
  }

  /// Compares the paths and not the files, because the source possibly does not exist yet.
  private func pointsToSource(_ link: URL) -> Bool {
    if let path = try? files.destinationOfSymbolicLink(atPath: link.path), path == source.path {
      return true
    }
    return isInstalled && Target(link) == Target(source)
  }

  /// A link here leads to files that can belong to someone else.
  private func checkSource() throws {
    if let link = [locations.skills, source].first(where: files.isLink) {
      throw Failure("\(link.path) is a link. Remove it, then try again.")
    }
  }

  /// The user or an agent can edit the file through a link.
  private func keepEdits() throws {
    guard isInstalled, !isCurrent else { return }
    let backup = locations.newBackup().appending(path: "skill/SKILL.md")
    try files.createPrivateFolder(backup.deletingLastPathComponent())
    try files.copyItem(at: file, to: backup)
  }

  /// Never replaces an item that has the same name but belongs to someone else.
  public func install(dryRun: Bool = false) throws -> [Place] {
    try checkSource()
    if dryRun { return places() }
    if !isCurrent {
      try keepEdits()
      try files.createPrivateFolder(source)
      try Data(Self.text.utf8).write(to: file, options: .atomic)
    }
    // One failure must not stop the other links.
    var failures: [String: String] = [:]
    for place in places() where place.state == .missing && place.failure == nil {
      guard let path = place.link else { continue }
      let link = URL(filePath: path)
      // A skills folder can be a link to another one. Then the first link serves both.
      guard Target(link) == .absent else { continue }
      do {
        try files.createPrivateFolder(link.deletingLastPathComponent())
        try files.createSymbolicLink(at: link, withDestinationURL: source)
      } catch { failures[path] = error.localizedDescription }
    }
    return places().map { place in
      var place = place
      place.failure = place.failure ?? place.link.flatMap { failures[$0] }
      return place
    }
  }

  /// The reason that a link in this folder is not possible, or nil.
  func conflict(folder: URL) -> String? {
    let link = folder.appending(path: "skills/\(Self.name)")
    return isInstalled && state(of: link) == .blocked
      ? "Another item has the name \(link.path)." : nil
  }

  /// Links the skill into the folder of a new suitcase, if the user installed the skill.
  func link(folder: URL) throws {
    let link = folder.appending(path: "skills/\(Self.name)")
    guard isInstalled, state(of: link) != .linked else { return }
    if let conflict = conflict(folder: folder) { throw Failure(conflict) }
    try checkSource()
    try files.createPrivateFolder(link.deletingLastPathComponent())
    try files.createSymbolicLink(at: link, withDestinationURL: source)
  }

  /// Removes the link from the folder of a removed suitcase.
  /// Keeps it if it belongs to someone else, or if a registered suitcase also reads it.
  func unlink(folder: URL) throws {
    let parent = folder.appending(path: "skills")
    let link = parent.appending(path: Self.name)
    let isUsed = places().compactMap(\.link).contains {
      PathWalk.isSame(URL(filePath: $0).deletingLastPathComponent().path, parent.path)
    }
    if !isUsed, files.isLink(link), pointsToSource(link) { try files.removeItem(at: link) }
  }

  /// Removes only the links to the skill of this tool, then the skill.
  public func uninstall(dryRun: Bool = false) throws -> [String] {
    try checkSource()
    // Two suitcases can use the same folder of Claude Code.
    let linked = Set(places().filter { $0.state == .linked }.compactMap(\.link)).sorted()
    let links = linked.map { URL(filePath: $0) }.filter(files.isLink)
    // Never delete a folder in the place of the file, because the tool did not write it.
    let hasFile = isInstalled && files.existingFolder(file) == nil
    // Check everything first, so that a refusal does not leave a part of the skill.
    for folder in links.map({ $0.deletingLastPathComponent() }) + (hasFile ? [source] : [])
    where !files.isWritableFile(atPath: folder.path) {
      throw Failure("macOS does not let you write to \(folder.path). Nothing changed.")
    }
    if dryRun { return linked }
    if hasFile { try keepEdits() }
    // The file goes last. Until then, each remaining link works.
    for link in links { try files.removeItem(at: link) }
    if hasFile { try files.removeItem(at: file) }
    // This fails if the folder holds something else. Then it stays.
    rmdir(source.path)
    return linked
  }
}
