import Foundation

/// Compares the Claude Code setup of an instance with the setup of the default instance.
struct Sharing {
  enum Difference: Equatable {
    /// Only the default instance has it.
    case missing
    /// The instance has a link to a file that does not exist.
    case brokenLink
    /// Both have a file with the same content, but in two places.
    case copy
    /// The same as `copy`, but for a folder. A folder can hold links that work only in one place.
    case folderCopy
    case different
    /// Only this instance has it.
    case extra
  }

  let source: ClaudeSetup
  let profile: ClaudeSetup

  /// Returns the differences by name, or nil if neither instance has the item.
  func differences(in item: SetupItem) -> [String: Difference]? {
    guard item.canLink else {
      let (original, other) = (source.names(of: item), profile.names(of: item))
      if original.isEmpty && other.isEmpty { return nil }
      return Dictionary(
        uniqueKeysWithValues: original.symmetricDifference(other).map {
          ($0, original.contains($0) ? .missing : .extra)
        })
    }
    let (original, other) = (source.paths(of: item), profile.paths(of: item))
    if original.isEmpty && other.isEmpty { return nil }
    var result: [String: Difference] = [:]
    for (name, path) in original {
      result[name] = Self.compare(path, profile.path(of: name, in: item))
    }
    for (name, path) in other where source.path(of: name, in: item) == nil {
      result[name] = Self.compare(nil, path)
    }
    return result
  }

  private static func compare(_ source: URL?, _ profile: URL?) -> Difference? {
    guard let profile else { return .missing }
    let target = Target(profile)
    if target.isBroken { return .brokenLink }
    guard let source else { return .extra }
    if Target(source) == target { return nil }
    guard isSameContent(source, profile) else { return .different }
    return FileManager.default.existingFolder(source) == nil ? .copy : .folderCopy
  }

  static func isSameContent(_ first: URL, _ second: URL) -> Bool {
    let files = FileManager.default
    let paths = [first, second].map { $0.resolvingSymlinksInPath().path }
    // A hook needs its executable permission.
    return files.contentsEqual(atPath: paths[0], andPath: paths[1])
      && files.isExecutableFile(atPath: paths[0]) == files.isExecutableFile(atPath: paths[1])
  }

  /// The first rules for an instance. Leaves out an item that neither instance has.
  func observe() -> [String: SharingRule] {
    SetupItem.all.filter(\.canLink).reduce(into: [:]) { rules, item in
      guard var differences = differences(in: item) else { return }
      if item == .folder("skills") {
        // `skill install` adds this link. It does not show that the user shares the skills.
        differences[SkillInstaller.name] = nil
        let names = Set(source.paths(of: item).keys).union(profile.paths(of: item).keys)
        if names == [SkillInstaller.name] { return }
      }
      rules[item.name] = differences.isEmpty ? .shared : .undecided
    }
  }
}
