import ArgumentParser
import SuitcaseKit

struct Skill: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Teach your agents to use this command.",
    discussion: """
      The skill is part of this program. `install` writes one copy and links it into each \
      registered suitcase and into `~/.agents/skills`, which Codex reads.
      """,
    subcommands: [Install.self, Uninstall.self, Print.self])

  struct Install: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Install or update the skill, and link it into each agent.")

    @OptionGroup var dryRun: DryRun

    func run() throws {
      let locations = Locations.current()
      let installer = SkillInstaller(registry: try loadSuitcases(locations), locations: locations)
      if installer.isInstalled && !installer.isCurrent {
        note(
          "The installed skill is different. The command replaces it, and keeps the old one in \(locations.display(locations.backups.path))."
        )
      }
      let places = try installer.install(dryRun: dryRun.isOn)
      for place in places {
        let state =
          place.failure.map { "not linked: \($0)" }
          ?? (place.state == .linked ? "linked" : "will be linked")
        let link = place.link.map { " (\(locations.display($0)))" } ?? ""
        print("\(place.agent): \(state)\(link)")
      }
      if dryRun.isOn { note("Dry run. Nothing changed.") }
      if places.contains(where: \.isError) { throw ExitCode.failure }
    }
  }

  struct Uninstall: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Remove the skill and its links.")

    @OptionGroup var dryRun: DryRun

    func run() throws {
      let locations = Locations.current()
      let removed = try SkillInstaller(
        registry: Registry.load(from: locations.registry), locations: locations
      ).uninstall(dryRun: dryRun.isOn)
      print(
        removed.isEmpty
          ? "No link to remove."
          : removed.map { "\(dryRun.isOn ? "Remove" : "Removed") \(locations.display($0))" }.joined(
            separator: "\n"))
      if dryRun.isOn { note("Dry run. Nothing changed.") }
    }
  }

  struct Print: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print the skill.")

    func run() { print(SkillInstaller.text, terminator: "") }
  }
}
