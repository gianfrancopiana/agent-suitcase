import ArgumentParser
import Foundation
import SuitcaseKit

/// Each launcher contains a copy of this program. There, it opens one suitcase.
@main @MainActor
enum Program {
  static func main() {
    if let launcher = LauncherApp() { launcher.run() }
    // macOS can also open the app of the watch for a link, without arguments.
    if Watch.isHost, CommandLine.arguments.count == 1 { Watch().runForOneLink() }
    SuitcaseCommand.main(Run.protect(Array(CommandLine.arguments.dropFirst())))
  }
}

struct SuitcaseCommand: ParsableCommand {
  /// The version of the window app, if this command is the one in it.
  private static var version: String {
    let app = Bundle.main.executableURL?.resolvingSymlinksInPath()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard let bundle = app.flatMap(Bundle.init(url:)),
      bundle.bundleIdentifier == "com.agentsuitcase.app",
      let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String
    else { return "development" }
    return version
  }

  static let configuration = CommandConfiguration(
    commandName: "suitcase",
    abstract: "Run your work and personal agents side by side.",
    version: version,
    subcommands: [
      Adopt.self, Add.self, Status.self, Examine.self, Open.self, Run.self, Rename.self, Icon.self,
      Rule.self, Refresh.self, WatchCommand.self, Remove.self, Forget.self, Skill.self,
    ])
}
