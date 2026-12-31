import Foundation

extension Registry {
  /// Checks a new label. `id` is the suitcase that gets it, or nil for a new suitcase.
  func validLabel(_ newLabel: String, for id: String? = nil) throws -> String {
    let label = newLabel.trimmed
    guard !label.isEmpty, label.count <= 48, !label.hasPrefix("."),
      label.rangeOfCharacter(from: CharacterSet(charactersIn: "/:").union(.controlCharacters))
        == nil
    else { throw EditError.invalidLabel }
    let isTaken = suitcases.contains {
      $0.id != id && [$0.id, $0.label.lowercased()].contains(label.lowercased())
    }
    if isTaken { throw EditError.labelInUse(label) }
    return label
  }

  /// The data of ChatGPT that no active suitcase shows, but that has a login. Codex in the terminal
  /// uses the default folder, and a removed suitcase keeps its data.
  func hiddenChatGPT(_ locations: Locations) -> [Suitcase] {
    var hidden = (removed ?? []).filter { $0.chatgpt != nil }.map {
      Suitcase(id: "", label: "\($0.label) (removed)", chatgpt: $0.chatgpt)
    }
    if standard(.chatgpt) == nil {
      let original = Instance(
        .chatgpt, isDefault: true, app: nil, launcher: nil,
        desktopData: locations.defaultDesktopData(.chatgpt).path,
        codeData: locations.defaultCodeData(.chatgpt).path)
      hidden.append(Suitcase(id: "", label: "The default ChatGPT", chatgpt: original))
    }
    return hidden
  }

  /// The other suitcases with a login that Codex would use in this instance.
  func loginOwners(of instance: Instance, in suitcase: Suitcase, _ locations: Locations)
    -> [Suitcase]
  {
    (suitcases.filter { $0.id != suitcase.id } + hiddenChatGPT(locations))
      .filter { $0.chatgpt.map(instance.borrowsLogin) == true }
  }

  /// Stops if Codex would use the login of another suitcase. The owner of the login can start.
  func refuseBorrowedLogin(_ instance: Instance, of suitcase: Suitcase, _ locations: Locations)
    throws
  {
    if let owner = loginOwners(of: instance, in: suitcase, locations).first {
      throw Failure(
        "\(suitcase.label) uses the ChatGPT login of \(owner.label). Open Agent Suitcase, or run `suitcase doctor`.")
    }
  }

  /// Finds a suitcase by its ID first, then by its label.
  func index(of name: String) throws -> Int {
    if let index = suitcases.firstIndex(where: { $0.id == name.lowercased() }) { return index }
    let matches = suitcases.indices.filter {
      suitcases[$0].label.lowercased() == name.lowercased()
    }
    switch matches.count {
    case 1: return matches[0]
    case 0: throw RuleError.unknownSuitcase(name, known: suitcases.map(\.id))
    default: throw RuleError.ambiguousLabel(name, ids: matches.map { suitcases[$0].id })
    }
  }

  public func suitcase(_ name: String) throws -> Suitcase { suitcases[try index(of: name)] }

  /// Makes an ID for a new suitcase. A removed suitcase keeps its ID, because its data still exists.
  /// A new label can be equal to that ID. Then the removed suitcase gets a new ID when it returns,
  /// and keeps its folders. To refuse the label would stop a normal action.
  /// `isUsable` can refuse an ID.
  func freeID(
    _ label: String, preferred kept: Suitcase?, where isUsable: (String) throws -> Bool
  ) rethrows -> String {
    var names = suitcases.flatMap { [$0.id, $0.label.lowercased()] }
    if let kept, !names.contains(kept.id) { return kept.id }
    names += (removed ?? []).map(\.id)
    while true {
      let id = Adoption.uniqueID(label, taken: names)
      if try isUsable(id) { return id }
      names.append(id)
    }
  }

  /// A launcher can be missing for a time. Its path is still in use.
  func isLauncher(_ url: URL, ofOtherThan id: String? = nil) -> Bool {
    suitcases.contains {
      $0.id != id
        && $0.instances.contains { $0.launcher?.lowercased() == url.path.lowercased() }
    }
  }

  /// Finds a removed suitcase that has this app. Looks for its label first, because another one can
  /// have the same text as its ID.
  func removedSuitcase(_ name: String, with app: AgentApp) throws -> Suitcase? {
    let removed = (removed ?? []).filter { $0[app] != nil }
    let name = name.trimmed.lowercased()
    let matches = removed.filter { $0.label.lowercased() == name }
    let match = removed.first { $0.id == name }
    if matches.count < 2 { return matches.first ?? match }
    guard let match else { throw RuleError.ambiguousLabel(name, ids: matches.map(\.id)) }
    return match
  }

  /// Forgets each removed instance if the user deleted its data. A disk can also be disconnected.
  mutating func forgetDeletedData() {
    forgetRemoved { instance in
      instance.dataFolders.allSatisfy { Target.isConfirmedMissing(URL(filePath: $0)) }
    }
  }

  /// Forgets the removed instance that has the same data as this one.
  mutating func forget(_ instance: Instance) {
    forgetRemoved { PathWalk.isSame($0.desktopData, instance.desktopData) }
  }

  private mutating func forgetRemoved(where isForgotten: (Instance) -> Bool) {
    let others = (removed ?? []).compactMap { suitcase in
      var suitcase = suitcase
      for instance in suitcase.instances where isForgotten(instance) {
        suitcase[instance.kind] = nil
      }
      return suitcase.instances.isEmpty ? nil : suitcase
    }
    removed = others.isEmpty ? nil : others
  }

  @discardableResult
  public mutating func set(_ rule: SharingRule, for itemName: String, in name: String) throws
    -> SetupItem
  {
    let index = try index(of: name)
    guard let item = SetupItem.named(itemName) else { throw RuleError.unknownItem(itemName) }
    guard let claude = suitcases[index].claude else {
      throw RuleError.hasNoClaude(suitcases[index].label)
    }
    if claude.isDefault { throw RuleError.isDefault(suitcases[index].label) }
    if let standard = standard(.claude), claude.codeData != nil,
      claude.codeData == standard.claude?.codeData
    {
      throw RuleError.sharesFolder(suitcases[index].label, standard.label)
    }
    if rule == .shared && !item.canLink { throw RuleError.cannotLink(item.name) }
    suitcases[index].claude?.sharing[item.name] = rule
    return item
  }
}

public enum RuleError: Error, Equatable, CustomStringConvertible {
  case unknownSuitcase(String, known: [String])
  case ambiguousLabel(String, ids: [String])
  case unknownItem(String)
  case isDefault(String)
  case hasNoClaude(String)
  case cannotLink(String)
  case sharesFolder(String, String)

  public var description: String {
    switch self {
    case .unknownSuitcase(let name, let known):
      "No suitcase has the name \(name). Use one of these: \(known.joined(separator: ", "))."
    case .ambiguousLabel(let label, let ids):
      "More than one suitcase has the label \(label). Use an ID: \(ids.joined(separator: ", "))."
    case .unknownItem(let name):
      "\(name) is not an item. Use one of these: \(SetupItem.all.map(\.name).joined(separator: ", "))."
    case .isDefault(let label):
      "\(label) is the default suitcase. The others share from it, so set the rule on another suitcase."
    case .hasNoClaude(let label):
      "\(label) has no Claude app. The rules are only for Claude Code."
    case .sharesFolder(let label, let other):
      "\(label) and \(other) use the same Claude Code folder, so they have the same items. A rule has no effect."
    case .cannotLink(let item):
      "The tool cannot share \(item), because Claude stores them with other state. Add them in each instance."
    }
  }
}
