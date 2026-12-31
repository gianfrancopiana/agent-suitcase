import ArgumentParser
import SuitcaseKit

struct Status: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Show if each suitcase is healthy.",
    discussion: "The command only reads. It exits with code 1 if it finds a problem.")

  @Flag(help: "Print the result as JSON.")
  var json = false

  func run() throws {
    let locations = Locations.current()
    let diagnoses = try Doctor(registry: loadSuitcases(locations), locations: locations).examine()
    if json {
      try printJSON(diagnoses)
    } else {
      let width = diagnoses.map(\.label.count).max() ?? 0
      let states = diagnoses.map(\.state.count).max() ?? 0
      for diagnosis in diagnoses {
        print(
          diagnosis.label.padded(to: width),
          diagnosis.state.padded(to: states),
          diagnosis.summary, separator: "  ")
      }
      if diagnoses.contains(where: { !$0.counts.isEmpty }) {
        note("\nFor details, run `suitcase doctor`.")
      }
    }
    if diagnoses.hasProblem { throw ExitCode.failure }
  }
}

extension Diagnosis {
  fileprivate var state: String { states.joined(separator: ", ") }

  var summary: String { counts.isEmpty ? "healthy" : counts.joined(separator: ", ") }
}

extension [Diagnosis] {
  var hasProblem: Bool { contains { $0.count(.problem) > 0 } }
}

extension String {
  func padded(to width: Int) -> String {
    self + String(repeating: " ", count: max(0, width - count))
  }
}
