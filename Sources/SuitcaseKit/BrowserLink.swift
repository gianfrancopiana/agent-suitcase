import Foundation

/// The file that tells a browser which program connects its Claude extension to the Claude app.
/// Each Claude app writes the path of its own program when it starts. Thus, the file leads into the app
/// copy of a suitcase if that one started last.
struct BrowserLink {
  static let subject = "Browser extension"
  /// Claude writes the file only for these browsers and two for companies.
  private static let browsers = [
    ("Google Chrome", "Google/Chrome"), ("Microsoft Edge", "Microsoft Edge"),
  ]

  let browser: String
  let file: URL
  /// The program that the browser starts.
  let program: String

  /// The files of all browsers on this Mac.
  static func all(_ locations: Locations) -> [BrowserLink] {
    browsers.compactMap { name, folder in
      let file = locations.applicationSupport.appending(
        path: "\(folder)/NativeMessagingHosts/com.anthropic.claude_browser_extension.json")
      guard let program = ClaudeSetup.json(file)?["path"] as? String else { return nil }
      return BrowserLink(browser: name, file: file, program: program)
    }
  }

  /// The same program in the original app. Nil if this link does not lead into the copy, or if the
  /// original does not have the program.
  func replacement(for copy: URL, original: URL) -> String? {
    guard program.hasPrefix(copy.path + "/") else { return nil }
    let path = original.path + program.dropFirst(copy.path.count)
    return FileManager.default.isExecutableFile(atPath: path) ? path : nil
  }

  func change(to path: String) throws {
    guard var values = ClaudeSetup.json(file), values["path"] as? String == program else { return }
    values["path"] = path
    try JSONSerialization.data(
      withJSONObject: values, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    ).write(to: file.resolvingSymlinksInPath(), options: .atomic)
  }
}
