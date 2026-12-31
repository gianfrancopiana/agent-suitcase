import Foundation

/// Creates one link. If something is in the way, the repair moves it to a backup folder first.
public struct Repair: Encodable, Equatable, Sendable {
  enum Obstacle: String, Encodable, Sendable { case none, brokenLink, copy }

  public let suitcase: String
  /// The path of the link, relative to the Claude Code folder.
  public let name: String
  public let link: String
  public let target: String
  let obstacle: Obstacle

  /// Returns the path of the backup, or nil if nothing was in the way.
  @discardableResult
  public func perform(backups: URL) throws -> URL? {
    let files = FileManager.default
    let link = URL(filePath: link)
    let target = URL(filePath: target)
    // The files can change between the report and the repair.
    guard isStillValid(link: link, target: target) else { throw RepairError.changed(link.path) }

    try files.createPrivateFolder(link.deletingLastPathComponent())
    guard obstacle != .none else {
      try files.createSymbolicLink(at: link, withDestinationURL: target)
      return nil
    }
    let backup = backups.appending(path: "\(suitcase)/\(name)")
    try files.createPrivateFolder(backup.deletingLastPathComponent())
    try files.moveItem(at: link, to: backup)
    do {
      try files.createSymbolicLink(at: link, withDestinationURL: target)
    } catch {
      guard (try? files.moveItem(at: backup, to: link)) != nil else {
        throw RepairError.notRestored(link.path, backup: backup.path, cause: "\(error)")
      }
      throw error
    }
    return backup
  }

  /// A link to a damaged settings file would also damage the settings of the other suitcase.
  static func isDamaged(_ file: URL, name: String) -> Bool {
    !name.contains("/") && name.hasSuffix(".json")
      && FileManager.default.fileExists(atPath: file.path)
      && ClaudeSetup.json(file) == nil
  }

  private func isStillValid(link: URL, target: URL) -> Bool {
    guard case .file = Target(target), !Self.isDamaged(target, name: name),
      ClaudeSetup.accountSettings(in: target).isEmpty
    else { return false }
    // A linked folder is outside this instance.
    if name.contains("/") && FileManager.default.isLink(link.deletingLastPathComponent()) {
      return false
    }
    return switch (obstacle, Target(link)) {
    case (.none, .absent): true
    case (.brokenLink, .broken): Target.isConfirmedMissing(link)
    case (.copy, .file): Target(link) != Target(target) && Sharing.isSameContent(link, target)
    default: false
    }
  }
}

public enum RepairError: Error, Equatable, CustomStringConvertible {
  case changed(String)
  case notRestored(String, backup: String, cause: String)

  public var description: String {
    switch self {
    case .changed(let path): "\(path) changed during this command. The tool did not touch it."
    case .notRestored(let path, let backup, let cause):
      "The tool could not create \(path): \(cause) Your original is at \(backup)."
    }
  }
}
