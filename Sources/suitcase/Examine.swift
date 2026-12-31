import ArgumentParser
import Foundation
import SuitcaseKit

/// The `doctor` command. `SuitcaseKit` already has a type with the name `Doctor`.
struct Examine: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "doctor",
    abstract: "Explain each problem, and repair the safe ones.",
    discussion: """
      Without --fix, the command only reads. With --fix, it creates missing links for shared \
      items. If a broken link or an identical file is in the way, it moves that item to a backup \
      folder first. It never replaces a file with different content.

      The command exits with code 1 if a problem remains.

      EXAMPLES
        suitcase doctor                    Show all findings.
        suitcase doctor --fix --dry-run    Show the repairs and change nothing.
        suitcase doctor --fix              Repair the safe problems.
      """)

  @Flag(help: "Repair the safe problems.")
  var fix = false

  @Flag(name: [.customShort("n"), .long], help: "With --fix, show the repairs and change nothing.")
  var dryRun = false

  @Flag(help: "Print the result as JSON.")
  var json = false

  func validate() throws {
    if dryRun && !fix { throw ValidationError("Use --dry-run with --fix.") }
  }

  func run() throws {
    let locations = Locations.current()
    let doctor = Doctor(registry: try loadSuitcases(locations), locations: locations)
    var diagnoses = try doctor.examine()
    let repairs = fix ? diagnoses.flatMap(\.repairs) : []

    var results: [Result] = []
    if dryRun {
      results = repairs.map { Result($0, .planned) }
    } else if !repairs.isEmpty {
      let backups = locations.newBackup()
      results = repairs.map { repair in
        do {
          return Result(repair, .done, backup: try repair.perform(backups: backups)?.path)
        } catch {
          return Result(repair, .failed, error: "\(error)")
        }
      }
      diagnoses = try doctor.examine()
    }

    if json {
      try printJSON(Output(repairs: results, suitcases: diagnoses))
    } else {
      for result in results { note(describe(result, locations)) }
      if fix && results.isEmpty { note("There is nothing to repair.") }
      if dryRun { note("Dry run. Nothing changed.") }
      if fix { note("") }
      print(diagnoses.map { describe($0) }.joined(separator: "\n\n"))
    }
    if diagnoses.hasProblem || results.contains(where: { $0.status == .failed }) {
      throw ExitCode.failure
    }
  }

  private func describe(_ result: Result, _ locations: Locations) -> String {
    let link = locations.display(result.link)
    let backup = result.backup.map { "\n  Backup: \(locations.display($0))" } ?? ""
    return switch result.status {
    case .planned: "Would link \(link) to \(locations.display(result.target))"
    case .done: "Linked \(link)\(backup)"
    case .failed: "Error: \(link): \(result.error ?? "")"
    }
  }

  private func describe(_ diagnosis: Diagnosis) -> String {
    let titles: [(Finding.Level, String)] = [
      (.problem, "Problem"), (.decision, "Decide"), (.notice, "Note"),
    ]
    let lines = titles.flatMap { level, title in
      diagnosis.findings.filter { $0.level == level }.flatMap { finding in
        ["  \(title.padded(to: 7))  \(finding.title): \(finding.message)"]
          + (finding.advice.map { ["           \($0)"] } ?? [])
      }
    }
    return (["\(diagnosis.label): \(diagnosis.summary)"] + lines).joined(separator: "\n")
  }

  private struct Result: Encodable {
    enum Status: String, Encodable { case planned, done, failed }

    let suitcase: String
    let link: String
    let target: String
    let status: Status
    let backup: String?
    let error: String?

    init(_ repair: Repair, _ status: Status, backup: String? = nil, error: String? = nil) {
      suitcase = repair.suitcase
      link = repair.link
      target = repair.target
      self.status = status
      self.backup = backup
      self.error = error
    }
  }

  private struct Output: Encodable {
    let repairs: [Result]
    let suitcases: [Diagnosis]
  }
}
