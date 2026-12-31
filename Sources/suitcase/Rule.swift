import ArgumentParser
import SuitcaseKit

extension SharingRule: ExpressibleByArgument {}

struct Rule: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Choose if a suitcase shares an item of Claude Code with the default suitcase.",
    discussion: """
      The command writes only the registry. To create the links, run `suitcase doctor --fix`.

      Items: \(SetupItem.all.map(\.name).joined(separator: ", ")).

      EXAMPLES
        suitcase rule work CLAUDE.md shared
        suitcase rule work settings.json separate
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @Argument(help: "The item.")
  var item: String

  @Argument(help: "The rule: shared, separate, or undecided.")
  var rule: SharingRule

  func run() throws {
    let locations = Locations.current()
    _ = try loadSuitcases(locations)
    let changed = try Registry.update(locations.registry) {
      try $0.set(rule, for: item, in: suitcase)
    }
    note("The rule for \(changed.name) is now \(rule.rawValue).")
    if rule == .separate {
      note("Existing links stay. To see them, run `suitcase doctor`.")
    }
    if rule == .shared { note("To create the links, run `suitcase doctor --fix`.") }
  }
}
