import ArgumentParser
import Foundation
import SuitcaseKit

/// Writes a message to stderr, so that stdout holds only the result.
func note(_ message: String, terminator: String = "\n") {
  // Keep the order of the output, even if stdout is a pipe.
  fflush(stdout)
  FileHandle.standardError.write(Data((message + terminator).utf8))
}

func printJSON(_ value: some Encodable) throws {
  print(String(decoding: try Registry.encoder.encode(value), as: UTF8.self))
}

/// Stops the command unless the user agrees.
func confirm(_ question: String, noInput: Bool) throws {
  guard !noInput, isatty(STDIN_FILENO) == 1 else {
    throw Failure("Confirmation is necessary. Add --yes to continue, or --dry-run to preview.")
  }
  note("\(question) [y/N] ", terminator: "")
  let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased()
  guard answer == "y" || answer == "yes" else {
    note("Nothing changed.")
    throw ExitCode.failure
  }
}

/// Loads a registry that has at least one suitcase.
func loadSuitcases(_ locations: Locations) throws -> Registry {
  let registry = try Registry.load(from: locations.registry)
  if registry.suitcases.isEmpty {
    throw Failure("No suitcase is registered. Run `suitcase adopt` first.")
  }
  return registry
}
