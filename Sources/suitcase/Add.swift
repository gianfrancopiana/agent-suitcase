import ArgumentParser
import Foundation
import SuitcaseKit

struct Add: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Create a suitcase for one more account, or add an app to a suitcase.",
    discussion: """
      The command makes a copy of the app, a launcher in ~/Applications, and two empty data \
      folders. If the suitcase exists without this app, the command adds the app to it. It shares nothing, unless you add --share. It does not change your other suitcases. \
      You sign in when you open the suitcase for the first time.

      EXAMPLES
        suitcase add "Second Job" --dry-run
        suitcase add "Second Job" --color green
        suitcase add "Second Job" --share skills --share CLAUDE.md
        suitcase add "Second Job" --app chatgpt
      """)

  @Argument(help: "The label of the new suitcase, or a suitcase without this app.")
  var label: String

  @Option(help: "The app to add.")
  var app = AgentApp.claude

  @OptionGroup var logo: LogoOptions

  @Option(help: "Use this picture as the icon.", completion: .file())
  var picture: String?

  @Option(
    help: ArgumentHelp(
      "Link this item of Claude Code to the default suitcase. You can repeat the option.",
      discussion:
        "Items: \(SetupItem.all.filter(\.canLink).map(\.name).joined(separator: ", ")).",
      valueName: "item"))
  var share: [String] = []

  @Flag(help: "Use the data that `suitcase remove` kept for this label.")
  var reuseData = false

  @OptionGroup var dryRun: DryRun

  func validate() throws {
    if logo.design != nil && picture != nil {
      throw ValidationError("Use --picture, or use --color and --dark. Do not use both.")
    }
  }

  func run() throws {
    let locations = Locations.current()
    _ = try loadSuitcases(locations)
    // Read the picture first, so that a wrong path stops the command early.
    let image = try picture.map { try IconImage(contentsOf: URL(filePath: $0)) }
    let icon = image.map(IconDesign.picture) ?? logo.design
    let result = try Creator(locations: locations).add(
      label, app: app, icon: icon, shared: share, reuseData: reuseData, dryRun: dryRun.isOn)
    dryRun.report(result.changes)
    for warning in result.warnings { note("Warning: \(warning)") }
    if dryRun.isOn { return }
    note(
      """

      To open it, run `suitcase open \(result.suitcase.id) \(app.rawValue)`. Then sign in with the account for \(result.suitcase.label).
      Before you approve the login, check the email address in the browser.
      """)
    if let watch = try? Upkeep(locations: locations).watchState(), [.off, .stopped].contains(watch) {
      note("To keep each app on the right account, run `suitcase watch on`.")
    }
    if !result.warnings.isEmpty { throw ExitCode.failure }
  }
}
