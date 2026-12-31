import Foundation

/// Explains the differences in one item, and finds the safe repairs.
struct Comparison {
  let suitcase: Suitcase
  let standard: Suitcase
  let item: SetupItem
  var differences: [String: Sharing.Difference]
  let source: ClaudeSetup
  let profile: ClaudeSetup

  /// In a shared folder, an instance can have more entries than the default instance.
  var sharedFinding: Finding? {
    if case .folder = item {
      var required = self
      required.differences = differences.filter { $0.value != .extra }
      return required.strictFinding
    }
    return strictFinding
  }

  private var strictFinding: Finding? {
    if differences.isEmpty { return nil }
    let results = differences.keys.sorted().map { (name: $0, repair: repair($0)) }
    let repairs = results.compactMap(\.repair)
    if case .file(let name) = item,
      Repair.isDamaged(source.folder.appending(path: name), name: name)
    {
      return Finding(
        .problem, item.name, summary,
        advice: "First correct the file in \(standard.label). Then run `suitcase doctor --fix`.")
    }
    if case .folder(let name) = item,
      FileManager.default.isLink(profile.folder.appending(path: name))
    {
      return Finding(
        .problem, item.name, summary,
        advice:
          "This folder is a link to a different folder, so the tool does not write there. Set the rule to `separate`, or replace the link with a folder."
      )
    }
    let manual = results.filter { $0.repair == nil }.map(\.name)
    return Finding(
      .problem, item.name, summary,
      advice: [
        repairs.isEmpty ? nil : "Run `suitcase doctor --fix`.",
        manual.isEmpty
          ? nil
          : "Not automatic: \(manual.joined(separator: ", ")). Keep one version in \(standard.label), remove the other, then run `suitcase doctor --fix`.",
      ].compactMap(\.self).joined(separator: " "),
      repairs: repairs, manual: manual)
  }

  var undecidedFinding: Finding? {
    if differences.isEmpty { return nil }
    let command = "`suitcase rule \(suitcase.id) \(item.name)"
    return Finding(
      .decision, item.name, summary,
      advice: item.canLink
        ? "Run \(command) shared` or \(command) separate`."
        : "Add what you need in \(suitcase.label), then run \(command) separate`.")
  }

  private var summary: String {
    if case .file = item, let difference = differences.values.first {
      return switch difference {
      case .missing: "\(standard.label) has this file. \(suitcase.label) does not."
      case .brokenLink: "The link is broken."
      case .copy, .folderCopy:
        "\(suitcase.label) has a copy. An edit to one file does not change the other."
      case .different: "The files differ."
      case .extra: "\(suitcase.label) has this file. \(standard.label) does not."
      }
    }
    let groups: [(Sharing.Difference, String)] = [
      (.missing, "Only in \(standard.label)"), (.extra, "Only in \(suitcase.label)"),
      (.brokenLink, "Broken links"), (.copy, "Copies"), (.folderCopy, "Copied folders"),
      (.different, "Different"),
    ]
    return groups.compactMap { difference, title in
      let names = differences.filter { $0.value == difference }.keys.sorted()
      return names.isEmpty ? nil : "\(title): \(names.joined(separator: ", "))."
    }.joined(separator: " ")
  }

  private func repair(_ name: String) -> Repair? {
    let obstacle: Repair.Obstacle
    switch differences[name] {
    case .missing: obstacle = .none
    case .brokenLink:
      guard let link = profile.path(of: name, in: item), Target.isConfirmedMissing(link) else {
        return nil
      }
      obstacle = .brokenLink
    case .copy: obstacle = .copy
    case .folderCopy, .different, .extra, nil: return nil
    }
    let path: String
    switch item {
    case .file: path = name
    case .folder(let folder):
      path = "\(folder)/\(name)"
    case .plugins, .mcpServers: return nil
    }
    let target = source.folder.appending(path: path)
    guard case .file = Target(target), !Repair.isDamaged(target, name: path) else { return nil }
    return Repair(
      suitcase: suitcase.id, name: path, link: profile.folder.appending(path: path).path,
      target: target.path, obstacle: obstacle)
  }
}
