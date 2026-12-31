import AppKit

/// The changes that macOS makes for the tool. Tests replace them.
public struct SystemActions: Sendable {
  /// Moves an item to the Trash. Returns its new location.
  public var discard: @Sendable (URL) throws -> URL?
  /// Opens an app, or shows it if it is open. If the second value is true, always starts a new
  /// instance. Returns false if macOS refuses.
  public var open: @Sendable (URL, Bool) -> Bool
  /// Signs a new or changed launcher for this Mac only.
  public var sign: @Sendable (URL) throws -> Void
  /// Tells Finder, Spotlight, and the Dock about a new or changed launcher.
  public var register: @Sendable (URL) -> Void
  /// Stops the background item with this label, then starts the one in the file, if there is one.
  public var load: @Sendable (String, URL?) -> Bool
  /// Sends the links with this scheme to an app.
  public var sendLinks: @Sendable (String, URL) -> Void

  public init(
    discard: @escaping @Sendable (URL) throws -> URL?,
    open: @escaping @Sendable (URL, Bool) -> Bool,
    sign: @escaping @Sendable (URL) throws -> Void,
    register: @escaping @Sendable (URL) -> Void,
    load: @escaping @Sendable (String, URL?) -> Bool = { _, _ in true },
    sendLinks: @escaping @Sendable (String, URL) -> Void = { _, _ in }
  ) {
    self.discard = discard
    self.open = open
    self.sign = sign
    self.register = register
    self.load = load
    self.sendLinks = sendLinks
  }

  public static let live = SystemActions(
    discard: { item in
      var result: NSURL?
      try FileManager.default.trashItem(at: item, resultingItemURL: &result)
      return result as URL?
    },
    open: { app, isNew in
      AccountVariables.clear()
      return isNew ? run("/usr/bin/open", "-n", app.path) : NSWorkspace.shared.open(app)
    },
    sign: { app in
      guard run("/usr/bin/codesign", "--force", "--sign", "-", app.path) else {
        throw EditError.cannotSign(app.path)
      }
    },
    register: { LSRegisterURL($0 as CFURL, true) },
    load: { label, file in
      let domain = "gui/\(getuid())"
      let isLoaded = { run("/bin/launchctl", "print", "\(domain)/\(label)") }
      if isLoaded() {
        _ = run("/bin/launchctl", "bootout", "\(domain)/\(label)")
        // `bootout` can return before the program ends.
        let limit = Date(timeIntervalSinceNow: 10)
        while isLoaded() {
          if Date() > limit { return false }
          usleep(100_000)
        }
      }
      guard let file else { return true }
      return run("/bin/launchctl", "bootstrap", domain, file.path)
    },
    sendLinks: { scheme, app in
      let end = DispatchSemaphore(value: 0)
      NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { _ in
        end.signal()
      }
      _ = end.wait(timeout: .now() + 5)
    })

  private static func run(_ program: String, _ arguments: String...) -> Bool {
    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    guard (try? process.runToEnd()) != nil else { return false }
    return process.terminationStatus == 0
  }
}
