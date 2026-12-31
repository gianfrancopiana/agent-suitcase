import AppKit

/// Creates a suitcase, or adds one more app to it. The app gets its own copy, launcher, and data folders.
public struct Creator {
  public struct Result: Sendable {
    public let suitcase: Suitcase
    public let changes: [String]
    /// The parts that did not finish, and the problems in earlier data.
    public var warnings: [String] = []
  }

  private let locations: Locations
  private let probe: SystemProbe
  private let actions: SystemActions
  private let program: URL?
  private let files = FileManager.default

  /// `program` is the `suitcase` command. Each launcher contains a copy of it.
  public init(
    locations: Locations, program: URL? = Self.program(), probe: SystemProbe = .live,
    actions: SystemActions = .live
  ) {
    self.locations = locations
    self.program = program
    self.probe = probe
    self.actions = actions
  }

  /// Finds the command that runs now, or the command next to the window app.
  public static func program() -> URL? {
    guard let current = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
    let folder = current.deletingLastPathComponent()
    return [
      current, folder.deletingLastPathComponent().appending(path: "Helpers/suitcase"),
      folder.appending(path: "suitcase"),
    ].first {
      $0.lastPathComponent == "suitcase" && FileManager.default.isExecutableFile(atPath: $0.path)
    }
  }

  /// Which suitcase `add` can select. `new` and `existing` do not stop at data that no suitcase had.
  /// They use new folders.
  public enum Choice {
    /// A suitcase that exists, or a new one if the label is free.
    case any
    /// Only a new suitcase. Do not use it with `reuseData`, which can select an old suitcase.
    case new
    /// Only the suitcase with the ID in `label`.
    case existing
  }

  static let hasNoProgram = Failure("The tool cannot find the `suitcase` command.")

  /// If the suitcase exists without this app, adds the app to it.
  /// `shared` holds the items to link to the default suitcase. Every other item stays separate, or
  /// keeps its rule if `reuseData` is true.
  /// With `dryRun`, makes the same checks but changes nothing.
  /// With a `choice`, the tool refuses to select a different kind of suitcase than the user sees.
  public func add(
    _ label: String, app: AgentApp = .claude, icon: IconDesign? = nil, shared: [String] = [],
    reuseData: Bool = false,
    dryRun: Bool = false,
    choice: Choice = .any
  ) throws -> Result {
    try Registry.withLock(on: locations.registry, unless: dryRun) {
      let registry = try Registry.load(from: locations.registry)
      switch choice {
      case .any: break
      case .new:
        if let position = try? registry.index(of: label.trimmed) {
          let other = registry.suitcases[position]
          if other.label.caseInsensitiveCompare(label.trimmed) == .orderedSame {
            throw EditError.labelInUse(other.label)
          }
          throw Failure("\(other.label) had the name \(label.trimmed) before. Choose a different name.")
        }
      case .existing:
        if !registry.suitcases.contains(where: { $0.id == label }) {
          throw Failure("The suitcase \(label) does not exist anymore.")
        }
      }
      return try create(
        label, app: app, icon: icon, shared: shared, reuseData: reuseData,
        avoidsData: choice != .any, dryRun: dryRun)
    }
  }

  private func create(
    _ newLabel: String, app kind: AgentApp, icon: IconDesign?, shared: [String],
    reuseData: Bool, avoidsData: Bool, dryRun: Bool
  ) throws -> Result {
    var registry = try Registry.load(from: locations.registry)
    registry.forgetDeletedData()
    // The items of Claude Code come from the default suitcase.
    let standard = registry.standard(.claude)
    if kind == .claude && standard == nil {
      throw Failure("The default Claude app is not registered. Run `suitcase adopt` first.")
    }
    if kind != .claude && !shared.isEmpty {
      throw Failure("The tool can only share items of Claude Code. Remove --share.")
    }
    var position = try? registry.index(of: newLabel.trimmed)
    var existing = position.map { registry.suitcases[$0] }.flatMap { $0[kind] == nil ? $0 : nil }
    // Without this check, a removed suitcase with the same name could select a different suitcase.
    if let position, existing == nil {
      throw EditError.labelInUse(registry.suitcases[position].label)
    }
    // Only the registry knows which data a label had. A rename does not change the folders.
    let record: Suitcase?
    if let existing {
      // The ID of a removed suitcase can be the label of this one. They are not the same account.
      let removed = (registry.removed ?? []).filter { $0[kind] != nil }
      let matches = removed.filter { record in
        if record.id == existing.id { return true }
        // The rest of the suitcase can have a new label. The record still belongs to it.
        return record.label.lowercased() == existing.label.lowercased()
          && !registry.suitcases.contains { $0.id == record.id }
      }
      // Each record can have a different account, so the user must choose. An exact ID is a choice.
      let choice = matches.first { $0.id == newLabel.trimmed }
      if choice == nil, matches.count > 1 {
        throw RuleError.ambiguousLabel(existing.label, ids: matches.map(\.id))
      }
      record = choice ?? matches.first
    } else {
      record = try registry.removedSuitcase(newLabel, with: kind)
      if reuseData, let record {
        // The ID of the record selects it, but a suitcase with its label can be there already.
        position = registry.suitcases.firstIndex {
          $0[kind] == nil
            && ($0.id == record.id || $0.label.lowercased() == record.label.lowercased())
        }
        existing = position.map { registry.suitcases[$0] }
      }
    }
    let kept = reuseData ? record : nil
    let keptInstance = kept?[kind]
    let label = try existing?.label ?? registry.validLabel(kept?.label ?? newLabel)
    if !reuseData, let record, record.label.lowercased() == label.lowercased() || existing != nil {
      throw Failure(ownerMessage("This Mac", record, kind, in: registry))
    }
    // The other app of a removed suitcase returns to the same ID later.
    let namesakes = (registry.removed ?? []).filter {
      $0.label.lowercased() == label.lowercased()
    }
    let namesake = namesakes.first { candidate in
      namesakes.allSatisfy { $0.id == candidate.id }
        // An app that was removed later can have the same ID, but a different label.
        && !(registry.removed ?? []).contains { $0.id == candidate.id && $0[kind] != nil }
    }
    // The Keychain has a login for each folder that Claude Code used.
    func hasLogin(_ folder: URL) throws -> Bool { try kind == .claude && probe.hasLogin(folder) }
    func isTaken(_ folder: URL) -> Bool {
      let removed = (registry.removed ?? []).filter { $0 != kept }.flatMap(\.instances)
      return (registry.instances + removed).contains {
        $0.codeData?.lowercased() == folder.path.lowercased()
      }
    }
    // `remove --delete-data` leaves the login of Claude Code in the Keychain. A new suitcase with
    // the same folder would use that account.
    let id =
      try existing?.id
      ?? registry.freeID(label, preferred: kept ?? namesake) {
        let folder = codeFolder($0, kind)
        // A suitcase can have a folder with the number of a different ID.
        if isTaken(folder) && !reuseData { return false }
        return try Target(folder) != .absent || !hasLogin(folder)
      }
    // Claude keeps its own settings in folders with this ending. A ChatGPT suitcase can get Claude
    // later, and its ID stays the same.
    if id == "3p" || id.hasSuffix("-3p") {
      throw Failure("Claude uses names that end in 3p. Use a different label.")
    }
    guard let program else { throw Self.hasNoProgram }
    let original = locations.original(kind)
    try AppCopy.checkOriginal(original, kind)
    guard probe.isSigned(original, kind) else {
      throw Failure("macOS cannot confirm that \(kind.maker) signed \(original.path).")
    }

    let app = appCopy("\(kind.name) \(label)", in: locations.appCopies(kind), registry)
    let launcher = locations.launcher(kind, label)
    for item in [app, launcher] where Target(item) != .absent { throw EditError.exists(item.path) }
    if registry.isLauncher(launcher) { throw EditError.isShared(launcher.path) }
    var desktop =
      keptInstance.map { URL(filePath: $0.desktopData) }
      ?? place("\(kind.name)-\(id)", in: locations.applicationSupport)
    // Both folders start with the same name, because `adopt` finds a pair by its name. If the code
    // folder has an old login, it gets one more number below.
    var name = id
    if keptInstance == nil && !reuseData {
      // `adopt` keeps the folders of an instance, so a different suitcase can own this name.
      var number = 2
      while isOwned(desktop, except: kept, kind, in: registry)
        || ((name != id || avoidsData)
          && (Target(desktop) != .absent || Target(codeFolder(name, kind)) != .absent))
      {
        name = "\(id)-\(number)"
        desktop = place("\(kind.name)-\(name)", in: locations.applicationSupport)
        number += 1
      }
    }
    var code = keptInstance?.codeData.map { URL(filePath: $0) } ?? codeFolder(name, kind)
    if keptInstance?.codeData == nil {
      // A removed suitcase without its own folder: an existing one belongs to something else.
      // An existing suitcase: its ID stays, so only a new folder avoids an old login.
      var isUsable = try Target(code) == .absent ? !hasLogin(code) : keptInstance == nil
      if isTaken(code) && (!reuseData || kept != nil) { isUsable = false }
      var number = 2
      while !isUsable {
        code = codeFolder("\(name)-\(number)", kind)
        isUsable = try Target(code) == .absent && !hasLogin(code) && !isTaken(code)
        number += 1
      }
    }
    // The app shows its earlier conversations only with the folder that has their messages. An app
    // from another tool can use the default folder of Claude Code.
    let standardCode = locations.defaultCodeData(.claude)
    let earlier = kept?[kind]?.codeData ?? code.path
    let sessions = kind == .claude && reuseData ? ClaudeSessions(desktopData: desktop.path) : nil
    let sharesCode =
      sessions != nil && keptInstance?.sharesCodeData(locations) == true
      || sessions?.belong(to: standardCode.path, not: earlier) == true
    if sharesCode { code = standardCode }
    try refuseOwned(desktop, except: kept, kind, in: registry)
    let hasDesktop = try holdsData(desktop, of: kind, reuseData: reuseData, isTrusted: kept != nil)
    if !sharesCode { try refuseOwned(code, except: kept, kind, in: registry) }
    // The app can have data before the first start of Claude Code.
    let isUnusedSetup =
      kind == .claude && kind.isDesktopData(desktop) && ClaudeDiscovery.isUnusedSetup(code)
    // The default folder can be a link, for example to a folder with dotfiles.
    let hasCode =
      try sharesCode && files.existingFolder(code) != nil
      || holdsData(code, of: kind, reuseData: reuseData, isTrusted: kept != nil || isUnusedSetup)
    let data = [(folder: desktop, isReused: hasDesktop), (folder: code, isReused: hasCode)]
    if reuseData && !hasDesktop && !hasCode {
      throw Failure("No data exists for \(label). Remove --reuse-data to create it.")
    }

    var instance = Instance(
      kind, isDefault: false, app: app.path, launcher: launcher.path, desktopData: desktop.path,
      codeData: code.path)
    // One folder has one set of items, so there is nothing to link.
    if kind == .claude, !sharesCode, let standard {
      instance.sharing = try rules(
        for: instance, shared: shared, from: standard, kept: keptInstance)
    }
    var suitcase = existing ?? Suitcase(id: id, label: label)
    suitcase[kind] = instance

    let links = instance.items(.shared)
    var changes = [
      "Copy \(original.lastPathComponent) to \(locations.display(app.path)).",
      "Create the launcher \(locations.display(launcher.path)).",
    ]
    changes += data.map {
      "\($0.isReused ? "Use the data in" : "Create") \(locations.display($0.folder.path))."
    }
    if sharesCode {
      changes.append(
        "Use one Claude Code folder for \(label) and \(standard?.label ?? ""), because the conversations of \(label) are there. Both have the same memory, settings, and skills."
      )
    }
    for (folder, count) in sessions?.lost(from: code.path, locations) ?? [] {
      changes.append(
        "Leave \(count.conversations) in \(locations.display(folder)). \(label) cannot open them.")
    }
    if !links.isEmpty {
      changes.append("Share with \(standard?.label ?? ""): \(links.joined(separator: ", ")).")
    }
    changes.append(
      existing == nil
        ? "Add \(label) to the registry." : "Add \(kind.name) to \(label) in the registry.")
    let design = icon ?? .standard(registry.instances.count)
    if existing != nil, let position {
      registry.suitcases[position] = suitcase
    } else {
      registry.suitcases.append(suitcase)
    }
    registry.forget(instance)
    // The other app of the removed suitcase must find this suitcase again after a rename.
    if existing == nil, let kept {
      registry.removed = registry.removed?.map {
        $0.id == kept.id
          ? Suitcase(id: suitcase.id, label: $0.label, claude: $0.claude, chatgpt: $0.chatgpt) : $0
      }
    }
    if dryRun {
      let missing = (hasDesktop ? [] : [Finding.desktopData]) + (hasCode ? [] : [Finding.codeData])
      return Result(
        suitcase: suitcase, changes: changes,
        warnings: try conflicts(
          suitcase, kind, in: registry, planned: [Finding.appSubject, Finding.launcher] + missing))
    }

    let icon = try design.image(label: label, app: kind, original: original)
    var created: [URL] = []
    var folders: [URL] = []
    do {
      for (folder, isReused) in data where !isReused {
        try files.createPrivateFolder(folder.deletingLastPathComponent())
        // This fails if another program made the folder after the check.
        try files.createDirectory(
          at: folder, withIntermediateDirectories: false,
          attributes: [.posixPermissions: 0o700])
        folders.append(folder)
      }
      let plan = LaunchPlan(
        id: id, kind: kind, original: original.path, app: app.path, desktopData: desktop.path,
        codeData: code.path, configHome: locations.configHome.path)
      try plan.copy(probe).prepare(icon: icon.nsImage)
      created.append(app)
      try Launcher(url: launcher, actions: actions).create(
        icon: icon.icns(), program: program, plan: plan)
      created.append(launcher)
      try registry.save(to: locations.registry)
    } catch {
      // Only this command wrote these items.
      for item in created.reversed() { try? files.removeItem(at: item) }
      // `rmdir` keeps a folder if another program put something in it.
      for folder in folders { rmdir(folder.path) }
      throw error
    }
    actions.register(launcher)
    return Result(
      suitcase: suitcase, changes: changes, warnings: link(suitcase, kind, in: registry))
  }

  /// A rename does not change the name of an app copy. Another suitcase can thus use this name.
  private func appCopy(_ name: String, in folder: URL, _ registry: Registry) -> URL {
    let used = registry.instances.compactMap { $0.app?.lowercased() }
    var app = folder.appending(path: "\(name).app")
    var number = 2
    while used.contains(app.path.lowercased()) {
      app = folder.appending(path: "\(name) \(number).app")
      number += 1
    }
    return app
  }

  private func codeFolder(_ id: String, _ app: AgentApp) -> URL {
    place("\(app.codeFolder)-\(id)", in: locations.home)
  }

  /// Uses the spelling on the disk, because `adopt` compares the paths.
  private func place(_ name: String, in folder: URL) -> URL {
    let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
    let existing =
      names.contains(name) ? name : names.first { $0.lowercased() == name.lowercased() }
    return folder.appending(path: existing ?? name)
  }

  private func isOwned(
    _ folder: URL, except kept: Suitcase?, _ app: AgentApp, in registry: Registry
  ) -> Bool {
    (try? refuseOwned(folder, except: kept, app, in: registry)) == nil
  }

  private func refuseOwned(
    _ folder: URL, except kept: Suitcase?, _ app: AgentApp, in registry: Registry
  ) throws {
    if registry.instances.contains(where: { $0.owns(folder) }) {
      throw EditError.isShared(folder.path)
    }
    if let owner = registry.removed?.first(where: { $0 != kept && $0[app]?.owns(folder) == true }) {
      throw Failure(ownerMessage(locations.display(folder.path), owner, app, in: registry))
    }
  }

  /// Returns true if the folder holds earlier data that the user wants to use.
  private func holdsData(_ folder: URL, of app: AgentApp, reuseData: Bool, isTrusted: Bool) throws
    -> Bool
  {
    if Target(folder) == .absent { return false }
    if !reuseData {
      throw Failure(
        "\(locations.display(folder.path)) already exists. To use its data, add --reuse-data. If not, use a different label."
      )
    }
    if files.isLink(folder) || files.existingFolder(folder) == nil {
      throw Failure("\(folder.path) is not a folder. Nothing changed.")
    }
    // Without a record, the content must show that the app used the folder.
    if !isTrusted, !app.isEmptyOrData(folder) {
      throw Failure("\(folder.path) does not contain data from \(app.name). Use a different label.")
    }
    return true
  }

  private func ownerMessage(
    _ place: String, _ owner: Suitcase, _ app: AgentApp, in registry: Registry
  ) -> String {
    // The rest of the suitcase can have a new label.
    let name = registry.suitcases.first { $0.id == owner.id }?.label ?? owner.label
    let option = app == .claude ? "" : " --app \(app.rawValue)"
    return
      "\(place) holds the data of \(owner.label), which you removed. To bring it back, run `suitcase add \"\(name)\"\(option) --reuse-data`. If not, use a different label."
  }

  private func rules(
    for claude: Instance, shared: [String], from standard: Suitcase, kept: Instance?
  ) throws -> [String: SharingRule] {
    var rules = Dictionary(
      uniqueKeysWithValues: SetupItem.all.map { ($0.name, SharingRule.separate) })
    let source = standard.claude?.existingSetup
    // Earlier data can already have links or copies.
    if let kept {
      rules.merge(kept.sharing) { $1 }
    } else if let source, let profile = claude.setup {
      let observed = Sharing(source: source, profile: profile).observe()
      for item in SetupItem.all where !profile.paths(of: item).isEmpty {
        rules[item.name] = observed[item.name] ?? .separate
      }
    }
    for name in shared {
      guard let item = SetupItem.named(name) else { throw RuleError.unknownItem(name) }
      if !item.canLink { throw RuleError.cannotLink(item.name) }
      guard let source else {
        throw Failure("\(standard.label) has no Claude Code folder, so it has nothing to share.")
      }
      if !source.canRead(item) {
        throw Failure("The tool cannot read \(item.name) in \(standard.label).")
      }
      if case .file(let file) = item {
        if source.paths(of: item).isEmpty {
          throw Failure("\(standard.label) has no \(file) to share.")
        }
        let original = source.folder.appending(path: file)
        if !files.isReadableFile(atPath: original.path) {
          throw Failure("\(original.path) is a broken link, or macOS does not let you read it.")
        }
        if Repair.isDamaged(original, name: file) {
          throw Failure("\(file) in \(standard.label) is not readable as JSON. Correct it first.")
        }
        let names = ClaudeSetup.accountSettings(in: original)
        if !names.isEmpty {
          throw Failure(
            "The tool cannot share \(file), because it contains \(ClaudeSetup.accountSettingKinds): \(names.joined(separator: ", "))."
          )
        }
      }
      rules[item.name] = .shared
    }
    return rules
  }

  /// All Codex instances read one folder.
  private func skillFolder(_ instance: Instance?) -> URL? {
    instance?.kind == .chatgpt ? locations.codexSkills : instance?.setup?.folder
  }

  /// Links the skill of this tool and the shared items. Returns the failures.
  private func link(_ suitcase: Suitcase, _ app: AgentApp, in registry: Registry) -> [String] {
    var warnings: [String] = []
    if let folder = skillFolder(suitcase[app]) {
      do {
        try SkillInstaller(registry: registry, locations: locations).link(folder: folder)
      } catch { warnings.append("The `suitcase` skill is not linked: \(error)") }
    }
    do {
      var found = try findings(of: suitcase, app, in: registry)
      let repairs = found.flatMap(\.repairs)
      let backups = locations.newBackup()
      for repair in repairs {
        do { try repair.perform(backups: backups) } catch {
          warnings.append("\(repair.name) is not linked: \(error)")
        }
      }
      if !repairs.isEmpty { found = try findings(of: suitcase, app, in: registry) }
      // Earlier data can also hold a link to the login of another suitcase, or a different file.
      // The watch is not a part of the new app. The caller starts it, or tells the user.
      warnings += found.filter { $0.level == .problem && $0.subject != WatchItem.subject }
        .map(describe)
    } catch { warnings.append("The shared items are not linked: \(error)") }
    return warnings
  }

  /// The problems in earlier data that `add` cannot repair. It creates the `planned` items itself.
  private func conflicts(
    _ suitcase: Suitcase, _ app: AgentApp, in registry: Registry, planned: [String]
  ) throws -> [String] {
    let skill = skillFolder(suitcase[app]).flatMap {
      SkillInstaller(registry: registry, locations: locations).conflict(folder: $0)
    }
    // A new suitcase has no folder yet, so `Doctor` cannot compare these items.
    let source = registry.standard(.claude)?.claude?.setup
    let broken = (suitcase[app]?.items(.shared) ?? []).compactMap { name -> String? in
      guard let item = SetupItem.named(name), let source else { return nil }
      let names = source.brokenNames(of: item)
      return names.isEmpty
        ? nil : "\(name): These links are broken: \(names.joined(separator: ", "))."
    }
    return try [skill].compactMap(\.self) + broken
      + findings(of: suitcase, app, in: registry).filter {
        $0.level == .problem && !planned.contains($0.subject)
          && ($0.repairs.isEmpty || !$0.manual.isEmpty)
      }.map(describe)
  }

  private func findings(of suitcase: Suitcase, _ app: AgentApp, in registry: Registry) throws
    -> [Finding]
  {
    try Doctor(registry: registry, locations: locations, probe: probe)
      .examine(only: suitcase.id).flatMap(\.findings).filter { $0.app == app }
  }

  private func describe(_ finding: Finding) -> String {
    [finding.title + ": " + finding.message, finding.advice].compactMap(\.self)
      .joined(separator: " ")
  }
}

extension String {
  var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
