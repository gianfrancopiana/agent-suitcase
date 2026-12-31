import Foundation

/// The chat folders of Codex and each link in them, at any depth. Codex uses a folder for each
/// day. The search does not go into a linked folder.
struct CodexChats {
  private var places: [PathWalk] = []
  /// False if the tool cannot read a folder or follow a link.
  private(set) var isComplete = true

  init(_ codeData: String) {
    for name in ["sessions", "archived_sessions"] {
      let folder = URL(filePath: codeData).appending(path: name)
      var links = [folder]
      do {
        // The search does not follow a link at the start.
        _ = try FileManager.default.firstLink(in: folder.resolvingSymlinksInPath()) {
          links.append($0)
          return false
        }
      } catch { isComplete = false }
      for link in links {
        let walk = PathWalk(link)
        if walk.end != nil {
          places.append(walk)
        } else if Target(link) != .absent {
          isComplete = false
        }
      }
    }
  }

  /// True if both use the same chats, or if a link leads to the chats of the other one.
  func overlaps(_ other: CodexChats) -> Bool {
    places.contains { mine in other.places.contains(where: mine.overlaps) }
  }
}
