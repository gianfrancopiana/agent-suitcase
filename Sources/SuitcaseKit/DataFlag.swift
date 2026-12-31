import Foundation

/// The flag that selects the data folder of an app.
enum DataFlag {
  static let name = "--user-data-dir="

  static func isPresent(in command: String) -> Bool { command.contains(" \(name)") }

  /// True if the command line selects this folder, in any spelling.
  static func selects(_ folder: String, in command: String) -> Bool {
    guard let start = command.range(of: " \(name)")?.upperBound else { return false }
    // `ps` puts spaces between the arguments, but a path can also contain a space.
    // The longest path that exists is the correct one.
    var path = String(command[start...])
    while !FileManager.default.fileExists(atPath: path), let space = path.lastIndex(of: " ") {
      path = String(path[..<space])
    }
    return PathWalk.isSame(path, folder)
  }
}
