import Foundation
import SuitcaseKit

struct Report {
  let adoption: Adoption
  let locations: Locations

  var text: String {
    var lines: [String] = []
    if !adoption.known.isEmpty {
      lines += ["Already registered: " + adoption.known.map(\.id).joined(separator: ", "), ""]
    }
    if adoption.isEmpty {
      lines.append("Nothing new to register.")
      return lines.joined(separator: "\n")
    }
    func section(_ title: String, _ suitcases: [Suitcase]) {
      if suitcases.isEmpty { return }
      lines += ["\(title):", ""]
      for suitcase in suitcases { lines += describe(suitcase) + [""] }
    }
    section("New", adoption.added)
    section("Changed", adoption.changed)
    if !adoption.emptied.isEmpty {
      let labels = adoption.emptied.map(\.label).joined(separator: ", ")
      lines += ["Removed, because it has no app now: \(labels)", ""]
    }
    let assumed = adoption.assumed.values.flatMap(\.self)
    if !assumed.isEmpty {
      lines += ["Check each item marked (assumed). No name confirms it.", ""]
    }
    if assumed.contains(.chatgpt) {
      lines += [
        "ChatGPT possibly has a different account. To put it in another suitcase, add `--chatgpt <suitcase>`.",
        "",
      ]
    }
    let backup = Registry.backup(of: locations.registry).path
    lines += [
      "The command writes only \(locations.display(locations.registry.path))"
        + (adoption.known.isEmpty
          ? "." : "\nand keeps the previous version as \(locations.display(backup))."),
      "Your apps, launchers, logins, and data stay as they are.",
    ]
    return lines.joined(separator: "\n")
  }

  private func describe(_ suitcase: Suitcase) -> [String] {
    ["  \(suitcase.id)", "    " + "Label".padded(to: 14) + suitcase.label]
      + suitcase.instances.flatMap { describe($0, in: suitcase) }
  }

  private func describe(_ instance: Instance, in suitcase: Suitcase) -> [String] {
    func mark(_ detail: FoundInstance.Detail) -> String {
      adoption.assumed[suitcase.id]?.contains(detail) == true ? " (assumed)" : ""
    }
    let isChatGPT = instance.kind == .chatgpt
    var rows: [(String, String)] = [
      ("App", path(instance.app) + (isChatGPT ? "" : mark(.app))),
      ("Launcher", path(instance.launcher) + (isChatGPT ? "" : mark(.launcher))),
      ("Desktop data", path(instance.desktopData)),
      ("Code data", path(instance.codeData, missing: "no separate folder found")),
    ]
    let shared = instance.items(.shared)
    let undecided = instance.items(.undecided)
    if !shared.isEmpty { rows.append(("Shared", shared.joined(separator: ", "))) }
    if !undecided.isEmpty { rows.append(("Undecided", undecided.joined(separator: ", "))) }
    let title =
      instance.kind.name + (instance.isDefault ? " (default)" : "")
      + (isChatGPT ? mark(.chatgpt) : "")
    return ["    \(title)"] + rows.map { "      " + $0.0.padded(to: 14) + $0.1 }
  }

  private func path(_ value: String?, missing: String = "not found") -> String {
    value.map(locations.display) ?? missing
  }
}
