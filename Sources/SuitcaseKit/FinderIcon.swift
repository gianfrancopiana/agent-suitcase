import AppKit

/// The custom icon of an app. It is Finder data, so the files that the maker signed stay as they are.
enum FinderIcon {
  /// AppKit can fail or stop the program if two threads set an icon at the same time.
  private static let lock = NSLock()

  /// Nil removes the custom icon.
  static func set(_ icon: NSImage?, of app: URL) throws {
    let icon = try icon.map { try IconImage($0).finderImage() }
    let isSet = lock.withLock { NSWorkspace.shared.setIcon(icon, forFile: app.path) }
    if !isSet { throw EditError.cannotSetIcon(app.path) }
  }

  static func current(of app: URL) -> NSImage? {
    exists(on: app) ? NSWorkspace.shared.icon(forFile: app.path) : nil
  }

  static func exists(on app: URL) -> Bool {
    // Finder keeps the flag for a custom icon in the ninth byte.
    var info = [UInt8](repeating: 0, count: 32)
    let count = getxattr(app.path, "com.apple.FinderInfo", &info, info.count, 0, 0)
    return count == 32 && info[8] & 0x04 != 0
      && FileManager.default.fileExists(atPath: app.appending(path: "Icon\r").path)
  }
}
