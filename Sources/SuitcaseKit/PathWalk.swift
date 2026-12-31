import Foundation

/// Follows a path one step at a time, because a link can lead to another link.
struct PathWalk {
  /// The disk and the number of an item. Two spellings of one path have the same identity.
  struct Identity: Hashable {
    let disk: dev_t
    let number: ino_t
  }

  /// Each real location on the way, in order. It includes the links.
  private(set) var visited: [String] = []
  private(set) var identities: Set<Identity> = []
  /// The item at the end, or nil if a step failed.
  private(set) var end: Identity?
  /// The path without links.
  private(set) var realPath = "/"
  /// The error of the step that failed.
  private(set) var error: Int32?

  init(_ url: URL) {
    var current = "/"
    var rest = url.pathComponents
    var links = 0
    while !rest.isEmpty {
      let name = rest.removeFirst()
      if name == "/" || name == "." { continue }
      if name == ".." {
        current = (current as NSString).deletingLastPathComponent
        continue
      }
      let path = (current as NSString).appendingPathComponent(name)
      visited.append(path)
      guard let identity = Self.identity(path) else {
        error = errno
        return
      }
      identities.insert(identity)
      guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else {
        current = path
        continue
      }
      links += 1
      if links > 32 {
        error = ELOOP
        return
      }
      rest = (target as NSString).pathComponents + rest
      if target.hasPrefix("/") { current = "/" }
    }
    end = Self.identity(current)
    realPath = current
  }

  /// True if the path goes to the folder, or through it.
  func passes(through folder: PathWalk) -> Bool { folder.end.map(identities.contains) ?? false }

  /// True if one path goes to the other, or through it.
  func overlaps(_ other: PathWalk) -> Bool {
    passes(through: other) || other.passes(through: self)
  }

  static func isSame(_ first: String, _ second: String) -> Bool {
    let end = PathWalk(URL(filePath: first)).end
    return first == second || end != nil && end == PathWalk(URL(filePath: second)).end
  }

  private static func identity(_ path: String) -> Identity? {
    var info = stat()
    return lstat(path, &info) == 0 ? Identity(disk: info.st_dev, number: info.st_ino) : nil
  }
}
