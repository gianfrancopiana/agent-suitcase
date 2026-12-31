import ArgumentParser
import SuitcaseKit

struct WatchCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "watch",
    abstract: "Correct wrong starts, and send each login to the correct Claude app.",
    discussion: """
      After a restart, macOS can open an app copy without its launcher. The app then uses the data \
      and the login of the default suitcase. The same can occur after an update of the copy.

      `on` installs a small background item that starts at each login. If a copy starts without its \
      data folder, the item quits the copy and opens its launcher. It never forces the copy to \
      quit.

      The item also receives `claude://` links, such as the link of a login. If two Claude apps are \
      open, it asks which one gets the link.

      macOS shows the item as "Agent Suitcase Links" in System Settings > General > Login Items.

      EXAMPLES
        suitcase watch on --dry-run    Show the changes, but make none.
        suitcase watch on              Install or update the background item.
        suitcase watch off             Remove it. The window installs it again if an app needs it.
      """,
    subcommands: [On.self, Off.self, Run.self])

  struct On: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Install or update the background item, and start it.")

    @OptionGroup var dryRun: DryRun

    func run() throws {
      let locations = Locations.current()
      _ = try loadSuitcases(locations)
      dryRun.report(try WatchItem(locations: locations).turnOn(dryRun: dryRun.isOn))
    }
  }

  struct Off: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Stop the background item and remove it.")

    @OptionGroup var dryRun: DryRun

    func run() throws {
      dryRun.report(try WatchItem(locations: .current()).turnOff(dryRun: dryRun.isOn))
    }
  }

  struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Watch the apps. macOS runs this command.", shouldDisplay: false)

    func run() throws {
      // `launchd` starts the command on the main thread.
      MainActor.assumeIsolated { Watch().run() }
    }
  }
}
