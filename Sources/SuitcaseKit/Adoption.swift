import Foundation

/// The result of a search, compared with the registry.
public struct Adoption: Sendable {
  /// The unconfirmed details of each new or changed suitcase, by ID.
  public private(set) var assumed: [String: [FoundInstance.Detail]] = [:]
  public private(set) var registry: Registry
  private let previous: Registry

  public var known: [Suitcase] { previous.suitcases }
  public var added: [Suitcase] {
    registry.suitcases.filter { suitcase in !known.contains { $0.id == suitcase.id } }
  }
  /// The known suitcases that get or lose an app, or get a missing path.
  public var changed: [Suitcase] {
    registry.suitcases.filter { suitcase in
      known.contains { $0.id == suitcase.id && $0 != suitcase }
    }
  }
  /// The known suitcases that have no app after `placeChatGPT`.
  public var emptied: [Suitcase] {
    known.filter { suitcase in !registry.suitcases.contains { $0.id == suitcase.id } }
  }
  public var isEmpty: Bool { registry == previous }

  /// Keeps the choices in each known instance. A second run cannot undo a changed label or rule.
  public init(found: [FoundInstance], registry previous: Registry) {
    self.previous = previous
    registry = previous
    let paths = Set(previous.instances.map(\.desktopData))
    // A command accepts an ID or a label. Thus, each name can belong to one suitcase only.
    var names = previous.suitcases.flatMap { [$0.id, $0.label.lowercased()] }
    // A rename can give a launcher the name of other data. It still opens its own suitcase.
    let launchers = previous.instances.compactMap(\.launcher)
    let copies = previous.instances.filter { !$0.isDefault }.compactMap(\.app)
    var found = found
    let defaults = found.map(\.instance).filter(\.isDefault)
    for index in found.indices
    where found[index].id == nil && found[index].instance.kind == .claude
      && found[index].instance.launcher != nil
    {
      // Another tool made this launcher, so only the label connects it to the ChatGPT launcher.
      let label = found[index].label.lowercased()
      let id = found.first { $0.instance.kind == .chatgpt && $0.label.lowercased() == label }?.id
      let isTaken = found.contains { $0.instance.kind == .claude && $0.id == id }
      if !isTaken { found[index].id = id }
    }
    fillMissingPaths(from: found)
    let foundIDs = found.compactMap(\.id)
    for original in found where !paths.contains(original.instance.desktopData) {
      var found = original
      let kind = found.instance.kind
      if let launcher = found.instance.launcher, launchers.contains(launcher) {
        found.instance.launcher = nil
        found.assumed.removeAll { $0 == .launcher }
      }
      // A copy has the name of its suitcase, but older data can have this name too.
      if !found.instance.isDefault, let app = found.instance.app, copies.contains(app),
        let defaultApp = defaults.first(where: { $0.kind == kind })?.app, app != defaultApp
      {
        found.instance.app = defaultApp
        found.assumed.append(.app)
      }
      // The record of a removed suitcase is exact. The search only guesses from the names.
      let kept = previous.removed?.first {
        $0[kind].map { PathWalk.isSame($0.desktopData, found.instance.desktopData) } == true
      }
      if let instance = kept?[kind] {
        // Without a folder in the record, a name alone proves nothing.
        let standard = defaults.first { $0.kind == kind }?.codeData
        found.instance.codeData =
          instance.codeData
          ?? (kind == .claude && found.instance.codeData == standard ? standard : nil)
        found.instance.sharing = instance.sharing
      }
      if let index = owner(of: found, kept: kept) {
        if kind == .chatgpt, found.instance.isDefault { found.assumed.append(.chatgpt) }
        registry.suitcases[index][kind] = found.instance
        assumed[registry.suitcases[index].id, default: []] += found.assumed
        continue
      }
      let otherIDs = foundIDs.filter { $0 != found.id }
      // A label must not block the ID of launchers that the loop did not reach yet.
      let label = Self.uniqueLabel(kept?.label ?? found.label, taken: names + otherIDs)
      // These IDs belong to other suitcases, also if the search did not reach them yet.
      let removedIDs = (previous.removed ?? []).map(\.id).filter { $0 != kept?.id }
      let reserved = removedIDs + otherIDs
      let id =
        [kept?.id, found.id].compactMap(\.self).first { !(names + reserved).contains($0) }
        ?? Self.uniqueID(label, taken: names + removedIDs + foundIDs)
      names += [id, label.lowercased()]
      registry.suitcases.append(Suitcase(id: id, label: label, found.instance))
      if !found.assumed.isEmpty { assumed[id] = found.assumed }
    }
    for instance in registry.instances where !paths.contains(instance.desktopData) {
      registry.forget(instance)
    }
  }

  /// The user can install an app, or start an agent for the first time, after the first `adopt`.
  /// An earlier version also did not find each launcher and folder.
  private mutating func fillMissingPaths(from found: [FoundInstance]) {
    let standard = found.first { $0.instance.isDefault && $0.instance.kind == .claude }?
      .instance.codeData
    for index in registry.suitcases.indices {
      for instance in registry.suitcases[index].instances {
        guard
          let current = found.first(where: {
            $0.instance.isDefault == instance.isDefault && $0.instance.kind == instance.kind
              && $0.instance.desktopData == instance.desktopData
          })?.instance
        else { continue }
        var filled = instance
        filled.app = instance.app ?? current.app
        // For another instance, a name alone proves nothing. Only the search for conversations and
        // variables finds the default folder.
        if instance.isDefault || current.codeData == standard {
          filled.codeData = instance.codeData ?? current.codeData
        }
        // The default app opens without a launcher, so the user decides if it needs one.
        if !instance.isDefault, instance.launcher == nil, let launcher = current.launcher,
          !registry.instances.contains(where: { $0.launcher == launcher })
        {
          filled.launcher = launcher
        }
        registry.suitcases[index][instance.kind] = filled
      }
    }
  }

  /// The suitcase that gets this instance, or nil for a new suitcase.
  private func owner(of found: FoundInstance, kept: Suitcase?) -> Int? {
    let kind = found.instance.kind
    let free = registry.suitcases.indices.filter { registry.suitcases[$0][kind] == nil }
    // The launchers of one suitcase have the same ID.
    if let id = kept?.id ?? found.id { return free.first { registry.suitcases[$0].id == id } }
    guard kind == .chatgpt, found.instance.isDefault else { return nil }
    return free.first { registry.suitcases[$0].claude?.isDefault == true }
  }

  /// Puts the default ChatGPT app in this suitcase, also if a different one holds it now.
  public mutating func placeChatGPT(in name: String) throws {
    guard let source = registry.suitcases.firstIndex(where: { $0.chatgpt?.isDefault == true })
    else {
      throw Failure("The tool did not find the ChatGPT app. Open it once, then try again.")
    }
    let target = try registry.index(of: name)
    assumed[registry.suitcases[source].id]?.removeAll { $0 == .chatgpt }
    if source == target { return }
    guard registry.suitcases[target].chatgpt == nil else {
      throw Failure("\(registry.suitcases[target].label) already has a different ChatGPT app.")
    }
    registry.suitcases[target].chatgpt = registry.suitcases[source].chatgpt
    registry.suitcases[source].chatgpt = nil
    if registry.suitcases[source].instances.isEmpty { registry.suitcases.remove(at: source) }
  }

  /// Saves the new registry, unless another program changed the old one after the report.
  public func save(to file: URL) throws {
    try Registry.withLock(on: file) {
      guard try Registry.load(from: file) == previous else {
        throw Failure("The registry changed during this operation. Nothing changed. Try again.")
      }
      try registry.save(to: file)
    }
  }

  private static func uniqueLabel(_ label: String, taken: [String]) -> String {
    if !taken.contains(label.lowercased()) { return label }
    return (2...).lazy.map { "\(label) \($0)" }.first { !taken.contains($0.lowercased()) }!
  }

  static func uniqueID(_ label: String, taken: [String]) -> String {
    let words = label.lowercased().split { !($0.isLetter || $0.isNumber) }
    let base = words.isEmpty ? "profile" : words.joined(separator: "-")
    if !taken.contains(base) { return base }
    return (2...).lazy.map { "\(base)-\($0)" }.first { !taken.contains($0) }!
  }
}
