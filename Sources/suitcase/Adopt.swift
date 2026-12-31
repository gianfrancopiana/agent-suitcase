import ArgumentParser
import Foundation
import SuitcaseKit

struct Adopt: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Register the Claude and ChatGPT apps that are already on this Mac.",
    discussion: """
      The command finds each instance and shows what it found. After you agree, it writes one \
      registry file. It does not change an app, a launcher, a login, or a data folder.

      EXAMPLES
        suitcase adopt --dry-run    Show the result and write nothing.
        suitcase adopt              Show the result, then ask.
        suitcase adopt --yes        Write the registry without a question.
        suitcase adopt --chatgpt personal
                                    Put the default ChatGPT app in this suitcase.
      """)

  @Flag(name: [.customShort("n"), .long], help: "Show the result and write nothing.")
  var dryRun = false

  @Flag(name: .shortAndLong, help: "Write the registry without a question.")
  var yes = false

  @Flag(help: "Never ask a question. Without --yes or --dry-run, the command stops.")
  var noInput = false

  @Flag(help: "Print the result as JSON. Use it with --yes or --dry-run.")
  var json = false

  @Option(
    help: ArgumentHelp(
      "Put the default ChatGPT app in this suitcase, also if a different one has it now.",
      valueName: "suitcase"))
  var chatgpt: String?

  func validate() throws {
    if dryRun && yes { throw ValidationError("Use --dry-run or --yes, not both.") }
    if json && !dryRun && !yes { throw ValidationError("Use --json with --yes or --dry-run.") }
  }

  func run() throws {
    let locations = Locations.current()
    let file = locations.registry
    let registry = try Registry.load(from: file)
    var adoption = Adoption(found: Discovery(locations: locations).find(), registry: registry)
    if let chatgpt { try adoption.placeChatGPT(in: chatgpt) }

    if adoption.known.isEmpty && adoption.added.isEmpty {
      throw Failure("No app found. Install Claude or ChatGPT, open it once, then try again.")
    }
    if !json { print(Report(adoption: adoption, locations: locations).text) }

    var wrote = false
    if !adoption.isEmpty && !dryRun {
      if !yes { try confirm("Write these changes?", noInput: noInput) }
      try adoption.save(to: file)
      wrote = true
    }

    if json {
      let output = Output(
        registry: file.path, wrote: wrote, added: adoption.added,
        changed: adoption.changed, emptied: adoption.emptied.map(\.id),
        assumed: adoption.assumed, known: adoption.known)
      try printJSON(output)
    } else if wrote {
      note("Wrote \(locations.display(file.path)).")
    } else if dryRun {
      note("Dry run. Nothing changed.")
    }
  }

  private struct Output: Encodable {
    let registry: String
    let wrote: Bool
    let added: [Suitcase]
    let changed: [Suitcase]
    let emptied: [String]
    let assumed: [String: [FoundInstance.Detail]]
    let known: [Suitcase]
  }
}
