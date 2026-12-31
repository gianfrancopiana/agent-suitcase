import Foundation

public struct Registry: Codable, Equatable, Sendable {
  /// Version 2 adds ChatGPT. An older tool would remove those entries without a message.
  public static let currentVersion = 2
  var version: Int { (suitcases + (removed ?? [])).contains { $0.chatgpt != nil } ? 2 : 1 }
  public var suitcases: [Suitcase] = []
  /// The removed suitcases that still have data on this Mac. A name alone does not show its owner.
  var removed: [Suitcase]?

  public init(suitcases: [Suitcase] = []) { self.suitcases = suitcases }

  private enum CodingKeys: String, CodingKey { case version, suitcases, removed }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    suitcases = try values.decode([Suitcase].self, forKey: .suitcases)
    removed = try values.decodeIfPresent([Suitcase].self, forKey: .removed)
  }

  public func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(version, forKey: .version)
    try values.encode(suitcases, forKey: .suitcases)
    try values.encodeIfPresent(removed, forKey: .removed)
  }

  var instances: [Instance] { suitcases.flatMap(\.instances) }

  /// The suitcase with the instance that the app opens without a launcher.
  public func standard(_ app: AgentApp) -> Suitcase? {
    suitcases.first { $0[app]?.isDefault == true }
  }

  /// Returns an empty registry if no file exists. Throws if the file is not usable, or if a link
  /// in its path leads to nothing.
  public static func load(from file: URL) throws -> Registry {
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch CocoaError.fileReadNoSuchFile {
      try refuseBrokenLink(file)
      return Registry()
    }
    struct Header: Decodable { let version: Int }
    guard let header = try? JSONDecoder().decode(Header.self, from: data) else {
      throw RegistryError.unreadable(file)
    }
    guard header.version <= currentVersion else { throw RegistryError.newerVersion(file) }
    guard let registry = try? JSONDecoder().decode(Registry.self, from: data) else {
      throw RegistryError.unreadable(file)
    }
    return registry
  }

  /// The registry is possibly on a disk that is not connected. An empty one would hide that.
  private static func refuseBrokenLink(_ file: URL) throws {
    var place = file
    while place.pathComponents.count > 1 {
      if Target(place).isBroken { throw RegistryError.brokenLink(place.path) }
      place.deleteLastPathComponent()
    }
  }

  /// The previous version. If the registry is a link, the backup is next to the target of the link.
  public static func backup(of file: URL) -> URL {
    file.resolvingSymlinksInPath().appendingPathExtension("bak")
  }

  /// Keeps the previous version as a backup, then replaces the file in one step.
  public func save(to file: URL) throws {
    let files = FileManager.default
    // Dotfile managers can link this file. Write to the target and keep the link.
    let target = file.resolvingSymlinksInPath()
    try files.createPrivateFolder(target.deletingLastPathComponent())
    if let previous = try? Data(contentsOf: target) {
      try write(previous, to: Self.backup(of: file))
    }
    try write(Self.encoder.encode(self) + Data("\n".utf8), to: target)
  }

  /// Two commands cannot change the registry at the same time. Do not nest the calls.
  /// A dry run changes nothing, so it needs no lock.
  static func withLock<T>(on file: URL, unless dryRun: Bool = false, _ body: () throws -> T) throws
    -> T
  {
    if dryRun { return try body() }
    try refuseBrokenLink(file)
    let folder = file.resolvingSymlinksInPath().deletingLastPathComponent()
    try FileManager.default.createPrivateFolder(folder)
    let lock = open(folder.path, O_RDONLY | O_CLOEXEC)
    guard lock >= 0 else { throw Failure("The tool cannot lock \(folder.path).") }
    // The system also releases the lock if the program stops.
    defer { close(lock) }
    guard flock(lock, LOCK_EX) == 0 else {
      throw Failure("The tool cannot lock \(folder.path).")
    }
    return try body()
  }

  /// Loads the newest version, changes it, and saves it.
  public static func update<T>(_ file: URL, _ change: (inout Registry) throws -> T) throws -> T {
    try withLock(on: file) {
      var registry = try load(from: file)
      let result = try change(&registry)
      try registry.save(to: file)
      return result
    }
  }

  private func write(_ data: Data, to file: URL) throws {
    try data.write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }

  public static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return encoder
  }
}

public enum RegistryError: Error, Equatable, CustomStringConvertible {
  case unreadable(URL)
  case newerVersion(URL)
  case brokenLink(String)

  public var description: String {
    switch self {
    case .unreadable(let file):
      "The registry at \(file.path) is not valid. Nothing changed. Repair the file, or restore the backup if \(Registry.backup(of: file).path) exists."
    case .newerVersion(let file):
      "A newer version of suitcase wrote \(file.path). Nothing changed. Update suitcase, then try again."
    case .brokenLink(let link):
      "The registry is not available, because the link \(link) leads to nothing. Nothing changed. If the registry is on another disk, connect the disk. If not, correct or remove the link."
    }
  }
}

extension Registry {
  /// The apps that a new suitcase with this label gets back, because the data of a removed one is
  /// still on this Mac. With an ID, the apps that this suitcase gets back.
  public func keptApps(_ label: String, id: String? = nil) -> [AgentApp] {
    let records = (removed ?? []).filter { record in
      if let id, record.id == id { return true }
      // The rest of a removed suitcase can still be here. Its record belongs to that one.
      return record.label.caseInsensitiveCompare(label.trimmed) == .orderedSame
        && !suitcases.contains { $0.id == record.id }
    }
    return AgentApp.allCases.filter { app in
      records.contains { record in
        record[app]?.dataFolders.contains { !Target.isConfirmedMissing(URL(filePath: $0)) } == true
      }
    }
  }
}
