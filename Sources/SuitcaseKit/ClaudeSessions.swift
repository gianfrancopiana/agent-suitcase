import Foundation

/// The Claude Code conversations that a Claude app shows. The app keeps only their list. Claude Code
/// keeps the messages in its own folder, so another folder shows the same list without messages.
struct ClaudeSessions {
  private let ids: Set<String>
  private let files = FileManager.default

  init(desktopData: String) {
    let folder = URL(filePath: desktopData).appending(path: "claude-code-sessions")
    let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    var ids: Set<String> = []
    while let item = items?.nextObject() as? URL {
      guard item.pathExtension == "json", item.lastPathComponent.hasPrefix("local_"),
        let id = Self.messageID(in: item)
      else { continue }
      ids.insert(id)
    }
    self.ids = ids
  }

  /// Reads only this value. One file can have hundreds of kilobytes, and there can be thousands.
  private static func messageID(in file: URL) -> String? {
    guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
      let key = data.range(of: Data(#""cliSessionId""#.utf8))
    else { return nil }
    let parts = data[key.upperBound...].prefix(200)
      .split(separator: UInt8(ascii: "\""), maxSplits: 2, omittingEmptySubsequences: false)
    // A colon, the value, and the rest of the file.
    guard parts.count == 3, String(decoding: parts[0], as: UTF8.self).trimmed == ":" else {
      return nil
    }
    return String(decoding: parts[1], as: UTF8.self)
  }

  /// The conversations with messages in this folder of Claude Code.
  func found(in codeData: String) -> Set<String> {
    if ids.isEmpty { return [] }
    let projects = URL(filePath: codeData).appending(path: "projects")
    let names = files.visibleContents(of: projects).flatMap(files.visibleContents)
      .filter { $0.pathExtension == "jsonl" }.map { $0.deletingPathExtension().lastPathComponent }
    return ids.intersection(names)
  }

  /// True if the app used the first folder and not the second one.
  func belong(to folder: String, not other: String?) -> Bool {
    let mine = other.map(found) ?? []
    return found(in: folder).subtracting(mine).count > mine.count
  }

  /// The number of conversations that have messages only in a different folder, by that folder.
  func lost(from codeData: String, _ locations: Locations) -> [(folder: String, count: Int)] {
    if ids.isEmpty { return [] }
    var known = found(in: codeData)
    // The first folder is the one that Claude Code uses without a variable.
    return locations.claudeFolders.filter { !PathWalk.isSame($0, codeData) }.compactMap { folder in
      let more = found(in: folder).subtracting(known)
      known.formUnion(more)
      return more.isEmpty ? nil : (folder, more.count)
    }
  }
}

extension Locations {
  /// The folders of Claude Code in the home folder.
  fileprivate var claudeFolders: [String] {
    let name = AgentApp.claude.codeFolder
    let files = FileManager.default
    return ((try? files.contentsOfDirectory(atPath: home.path)) ?? [])
      .filter { $0 == name || $0.hasPrefix(name + "-") }.sorted()
      .map { home.appending(path: $0) }
      .filter { files.existingFolder($0) != nil }.map(\.path)
  }
}

extension Int {
  /// For example, "1 conversation" or "2 conversations".
  var conversations: String { "\(self) conversation\(self == 1 ? "" : "s")" }
}
