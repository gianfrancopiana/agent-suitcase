import ArgumentParser
import SuitcaseKit

struct Refresh: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Update the launchers, or make a deleted launcher again.",
    discussion: """
      Each launcher contains a copy of this program. After you update suitcase, the launchers \
      still have the old copy. This command replaces it, and keeps the old launchers in a backup \
      folder.

      If you deleted a launcher, the command makes it again with the icon of the app copy. A \
      default app opens without a launcher, so the command only removes its deleted launcher from \
      the registry.

      The command does not change an app, a login, or data, and an app can stay open. It changes \
      only the launchers that this tool made.

      EXAMPLES
        suitcase refresh --dry-run    Show the changes, but make none.
        suitcase refresh              Update all of them.
        suitcase refresh personal     Update only the launchers of this suitcase.
      """)

  @Argument(help: "The ID or label of the suitcase. Without it, the command updates all of them.")
  var suitcase: String?

  @OptionGroup var dryRun: DryRun

  func run() throws {
    let locations = Locations.current()
    _ = try loadSuitcases(locations)
    dryRun.report(try Editor(locations: locations).refresh(suitcase, dryRun: dryRun.isOn))
  }
}
