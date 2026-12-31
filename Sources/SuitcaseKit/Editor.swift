import AppKit

/// Changes registered suitcases. Each method returns a description of its changes.
/// With `dryRun`, a method makes the same checks but changes nothing.
public struct Editor {
  private typealias Edit = (launcher: Launcher, change: Launcher.Change)

  private let locations: Locations
  private let probe: SystemProbe
  private let actions: SystemActions
  private let program: URL?
  private let files = FileManager.default

  public init(
    locations: Locations, program: URL? = Creator.program(), probe: SystemProbe = .live,
    actions: SystemActions = .live
  ) {
    self.locations = locations
    self.probe = probe
    self.actions = actions
    self.program = program
  }

  // MARK: - Rename

  public func rename(_ name: String, to newLabel: String, dryRun: Bool = false) throws -> [String] {
    try Registry.withLock(on: locations.registry, unless: dryRun) {
      try change(name, to: newLabel, dryRun: dryRun)
    }
  }

  private func change(_ name: String, to newLabel: String, dryRun: Bool) throws -> [String] {
    var registry = try Registry.load(from: locations.registry)
    let index = try registry.index(of: name)
    let suitcase = registry.suitcases[index]
    let label = try registry.validLabel(newLabel, for: suitcase.id)
    if label == suitcase.label { return [] }

    var changes = ["Change the label from \(suitcase.label) to \(label)."]
    registry.suitcases[index].label = label
    var edits: [(kind: AgentApp, launcher: Launcher, name: String)] = []
    for instance in suitcase.instances {
      guard let launcher = launcher(instance) else { continue }
      let path = launcher.url.path
      let name = "\(instance.kind.name) \(label)"
      let target = launcher.url.deletingLastPathComponent().appending(path: "\(name).app")
      if let obstacle = launcher.obstacle {
        changes.append(
          "Keep the name of the launcher \(launcher.url.lastPathComponent), because \(obstacle).")
        continue
      }
      // A new name can differ only in case. Then the disk finds the original.
      if target.path.lowercased() != path.lowercased(), files.fileExists(atPath: target.path) {
        throw EditError.exists(target.path)
      }
      if registry.isLauncher(target, ofOtherThan: suitcase.id) {
        throw EditError.isShared(target.path)
      }
      try refuseShared(path, by: suitcase, [instance], in: registry)
      changes.append(
        "Rename the launcher \(launcher.url.lastPathComponent) to \(target.lastPathComponent).")
      edits.append((instance.kind, launcher, name))
    }
    if dryRun { return changes }
    try edit(edits.map { ($0.launcher, .init(name: $0.name)) }, of: suitcase) { results in
      for (edit, result) in zip(edits, results) {
        registry.suitcases[index][edit.kind]?.launcher = result.path
      }
      try registry.save(to: locations.registry)
    }
    return changes
  }

  /// Changes the launchers, then runs the last step. If one step fails, puts the originals back.
  private func edit(
    _ edits: [Edit], of suitcase: Suitcase,
    then finish: ([URL]) throws -> Void
  ) throws {
    let folder = locations.newBackup().appending(path: suitcase.id)
    var done: [(launcher: Launcher, result: URL, backup: URL)] = []
    do {
      for (launcher, change) in edits {
        let backup = folder.appending(path: launcher.url.lastPathComponent)
        let result = try launcher.edit(change, backup: backup)
        done.append((launcher, result, backup))
      }
      try finish(done.map(\.result))
    } catch {
      // One launcher that stays changed must not stop the others.
      let lost = done.reversed().filter {
        (try? $0.launcher.undo($0.result, backup: $0.backup)) == nil
      }
      if lost.isEmpty { throw error }
      throw Failure(
        "\(error) The tool could not put these launchers back. Copy them from the backup: \(lost.map(\.backup.path).joined(separator: ", "))."
      )
    }
  }

  // MARK: - Icon

  /// The apps that can get an icon. A default app without a launcher keeps its icon, and so does
  /// an app with a launcher that the tool cannot edit.
  public func iconApps(of suitcase: Suitcase) -> [AgentApp] {
    suitcase.instances.filter { instance in
      launcher(instance).map { $0.obstacle == nil } ?? (ownApp(instance) != nil)
    }.map(\.kind)
  }

  /// The apps in the suitcase that have a copy of their own.
  public func copiedApps(of suitcase: Suitcase) -> [AgentApp] {
    suitcase.instances.filter { ownApp($0) != nil }.map(\.kind)
  }

  /// Changes the icon of each app in the suitcase, or only of `app`.
  public func setIcon(
    _ icon: IconDesign, of name: String, app: AgentApp? = nil, dryRun: Bool = false
  ) throws -> [String] {
    try Registry.withLock(on: locations.registry, unless: dryRun) {
      try change(icon, of: name, app: app, dryRun: dryRun)
    }
  }

  private func change(_ icon: IconDesign, of name: String, app: AgentApp?, dryRun: Bool) throws
    -> [String]
  {
    let registry = try Registry.load(from: locations.registry)
    let suitcase = try registry.suitcase(name)
    var changes: [String] = []
    var edits: [Edit] = []
    var copies: [(app: URL, icon: IconImage)] = []
    for instance in try suitcase.instances(app) {
      let image = try icon.image(
        label: suitcase.label, app: instance.kind, original: locations.original(instance.kind))
      if let launcher = launcher(instance) {
        let path = launcher.url.path
        if let obstacle = launcher.obstacle {
          throw EditError.cannotEditLauncher(path, reason: obstacle)
        }
        try refuseShared(path, by: suitcase, [instance], in: registry)
        changes.append("Change the icon of \(locations.display(path)).")
        edits.append((launcher, .init(icon: dryRun ? nil : try image.icns())))
      }
      if let copy = ownApp(instance) {
        try refuseShared(copy.path, by: suitcase, [instance], in: registry)
        changes.append("Change the icon of \(locations.display(copy.path)).")
        copies.append((copy, image))
      }
    }
    if changes.isEmpty { throw EditError.nothingToIcon(suitcase.label) }
    if dryRun { return changes }
    try edit(edits, of: suitcase) { _ in
      var changed: [(app: URL, icon: NSImage?)] = []
      do {
        for copy in copies {
          let previous = FinderIcon.current(of: copy.app)
          try FinderIcon.set(copy.icon.nsImage, of: copy.app)
          changed.append((copy.app, previous))
        }
      } catch {
        for copy in changed { try? FinderIcon.set(copy.icon, of: copy.app) }
        throw error
      }
    }
    return changes
  }

  // MARK: - Refresh

  /// Puts the current `suitcase` command in each old launcher, and makes a deleted launcher again.
  /// With a name, does this for one suitcase only.
  public func refresh(_ name: String? = nil, dryRun: Bool = false) throws -> [String] {
    try Registry.withLock(on: locations.registry, unless: dryRun) {
      var registry = try Registry.load(from: locations.registry)
      guard let program, let build = BuildID(contentsOf: program) else {
        throw Creator.hasNoProgram
      }
      var changes: [String] = []
      var work: [Refresh] = []
      // Check all of them first, so that a refusal changes nothing.
      for suitcase in try name.map({ [try registry.suitcase($0)] }) ?? registry.suitcases {
        var refresh = Refresh(old: suitcase, new: suitcase)
        for instance in suitcase.instances {
          if instance.hasStaleLauncherEntry, let path = instance.launcher {
            changes.append("Remove \(locations.display(path)) from the registry.")
            refresh.new[instance.kind]?.launcher = nil
          } else if let place = instance.lostLauncher(suitcase.label, locations) {
            try refuseShared(place.path, by: suitcase, [instance], in: registry)
            changes.append("Make the launcher \(locations.display(place.path)) again.")
            refresh.new[instance.kind]?.launcher = place.path
            refresh.lost.append((instance, place))
          } else if let launcher = launcher(instance), launcher.isOld(for: build, of: instance) {
            let path = launcher.url.path
            try refuseShared(path, by: suitcase, [instance], in: registry)
            changes.append("Update the program in \(locations.display(path)).")
            let new = Launcher.Program(
              command: program, configHome: locations.configHome, instance: instance)
            refresh.updates.append((launcher, .init(program: new)))
          }
        }
        work.append(refresh)
      }
      if dryRun { return changes }
      for refresh in work { try perform(refresh, program: program, in: &registry) }
      return changes
    }
  }

  /// The changes that `refresh` makes in one suitcase.
  private struct Refresh {
    let old: Suitcase
    var new: Suitcase
    var updates: [Edit] = []
    var lost: [(instance: Instance, place: URL)] = []
  }

  private func perform(_ refresh: Refresh, program: URL, in registry: inout Registry) throws {
    try edit(refresh.updates, of: refresh.old) { _ in
      var created: [URL] = []
      do {
        for (instance, place) in refresh.lost {
          try makeLauncher(at: place, for: instance, of: refresh.old, program, in: registry)
          created.append(place)
        }
        if refresh.new != refresh.old {
          registry.suitcases[try registry.index(of: refresh.old.id)] = refresh.new
          try registry.save(to: locations.registry)
        }
      } catch {
        for launcher in created { try? files.removeItem(at: launcher) }
        throw error
      }
      created.forEach(actions.register)
    }
  }

  private func makeLauncher(
    at place: URL, for instance: Instance, of suitcase: Suitcase, _ program: URL,
    in registry: Registry
  ) throws {
    guard let app = instance.app, let code = instance.codeData else { return }
    let original = locations.original(instance.kind)
    // The app copy still has the icon that the user chose.
    let icon =
      try ownApp(instance).flatMap(FinderIcon.current).map { try IconImage($0) }
      ?? IconDesign.standard(registry.instances.firstIndex(of: instance) ?? 0)
      .image(label: suitcase.label, app: instance.kind, original: original)
    let plan = LaunchPlan(
      id: suitcase.id, kind: instance.kind, original: original.path, app: app,
      desktopData: instance.desktopData, codeData: code, configHome: locations.configHome.path)
    try Launcher(url: place, actions: actions).create(
      icon: icon.icns(), program: program, plan: plan)
  }

  // MARK: - Remove

  /// Removes the suitcase, or only one app from it.
  /// `agreed` holds the changes that the user saw, and `agreedData` the data folders of the apps. If
  /// they are different now, nothing changes. A new app of the same kind has different folders.
  public func remove(
    _ name: String, app: AgentApp? = nil, deleteData: Bool, agreed: [String]? = nil,
    agreedData: [String]? = nil, dryRun: Bool = false
  ) throws -> [String] {
    try Registry.withLock(on: locations.registry, unless: dryRun) {
      if let agreedData {
        let suitcase = try Registry.load(from: locations.registry).suitcase(name)
        guard suitcase.instances.flatMap(\.dataFolders) == agreedData else {
          throw EditError.changed(suitcase.label)
        }
      }
      return try discard(name, app: app, deleteData: deleteData, agreed: agreed, dryRun: dryRun)
    }
  }

  private func discard(
    _ name: String, app: AgentApp?, deleteData: Bool, agreed: [String]?, dryRun: Bool
  ) throws -> [String] {
    var registry = try Registry.load(from: locations.registry)
    let index = try registry.index(of: name)
    let suitcase = registry.suitcases[index]
    let instances = try suitcase.instances(app)
    if let standard = instances.first(where: \.isDefault) {
      let other = instances.first { !$0.isDefault }
      throw EditError.isDefault(suitcase.label, standard.kind, removable: other?.kind)
    }
    let doctor = Doctor(registry: registry, locations: locations, probe: probe)
    for instance in instances {
      try doctor.refuseInUse(instance, of: suitcase)
      if deleteData, !instance.sharesCodeData(locations), try hasOpenSession(instance) {
        throw EditError.hasSession(suitcase.label, instance.kind)
      }
    }
    // Each Claude app without its own folder uses the default one, so it never goes to the Trash.
    let sharesCode = instances.contains { $0.sharesCodeData(locations) }
    let data = instances.flatMap {
      $0.sharesCodeData(locations) ? [$0.desktopData] : $0.dataFolders
    }
    let apps = instances.flatMap { [$0.launcher, ownApp($0)?.path].compactMap(\.self) }
    let items = (apps + (deleteData ? data : [])).filter { files.fileExists(atPath: $0) }
    for item in items { try refuseShared(item, by: suitcase, instances, in: registry) }
    if deleteData { try refuseLinks(into: data, by: suitcase, instances, in: registry) }

    var changes = items.map { "Move \(locations.display($0)) to the Trash." }
    // Without all of its apps, the suitcase stays.
    var rest = suitcase
    for instance in instances { rest[instance.kind] = nil }
    let isEmpty = rest.instances.isEmpty
    changes.append(
      isEmpty
        ? "Remove \(suitcase.label) from the registry."
        : "Remove \(instances.map(\.kind.name).joined()) from \(suitcase.label) in the registry.")
    if deleteData {
      let setup = sharesCode ? nil : instances.compactMap(\.setup).first
      if sharesCode {
        changes.append(
          "Keep \(locations.display(locations.defaultCodeData(.claude).path)), because it is the default folder of Claude Code."
        )
      }
      // Claude Code uses this file only if the Keychain refuses the login.
      if let file = setup?.folder.appending(path: ".credentials.json"),
        !files.fileExists(atPath: file.path)
      {
        changes.append("Keep the login of Claude Code in the macOS Keychain.")
      }
      for path in setup?.externalChats ?? [] {
        let place = PathWalk(URL(filePath: path))
        if !data.contains(where: { place.passes(through: PathWalk(URL(filePath: $0))) }) {
          changes.append("Keep the chats or memory in \(locations.display(path)).")
        }
      }
    } else {
      changes += instances.flatMap(\.dataFolders).map { "Keep \(locations.display($0))." }
    }
    // A copy writes its own path in these files when it starts. After the removal, that path is wrong.
    let original = locations.original(.claude)
    let copies = instances.filter { $0.kind == .claude }.compactMap(ownApp)
    let browserLinks = BrowserLink.all(locations).compactMap { link in
      copies.lazy.compactMap { link.replacement(for: $0, original: original) }.first
        .map { (link: link, program: $0) }
    }
    for item in browserLinks {
      changes.append(
        "Connect the Claude extension of \(item.link.browser) to \(locations.display(original.path)).")
    }
    for path in blockers(of: suitcase, instances, except: items) {
      changes.append(
        "Leave \(locations.display(path)). To add \(suitcase.label) again, move it first.")
    }
    var remaining = registry
    if isEmpty { remaining.suitcases.remove(at: index) } else { remaining.suitcases[index] = rest }
    if WatchItem(locations: locations, actions: actions).isUnused(in: remaining) {
      changes.append("Stop the watch, because no app copy needs it then.")
    }
    if let agreed, agreed != changes { throw EditError.changed(suitcase.label) }
    if dryRun { return changes }

    registry = remaining
    for instance in instances { registry.forget(instance) }
    if !deleteData {
      // An earlier record can have this ID, but a different account.
      let earlier = registry.removed ?? []
      let isTaken = earlier.contains { record in
        record.id == suitcase.id && instances.contains { record[$0.kind] != nil }
      }
      let names = (registry.suitcases + [suitcase]).flatMap { [$0.id, $0.label.lowercased()] }
      let id =
        isTaken
        ? Adoption.uniqueID(suitcase.id, taken: names + earlier.map(\.id)) : suitcase.id
      var record = Suitcase(id: id, label: suitcase.label)
      for instance in instances { record[instance.kind] = instance }
      registry.removed = (registry.removed ?? []) + [record]
    }
    try discard(items.map { URL(filePath: $0) }) { try registry.save(to: locations.registry) }
    // The suitcase is already removed, and Claude writes the file again at its next start.
    for item in browserLinks { try? item.link.change(to: item.program) }
    if !deleteData, let folder = instances.compactMap(\.setup).first?.folder {
      // The suitcase is already removed. A link that stays does no damage.
      try? SkillInstaller(registry: registry, locations: locations).unlink(folder: folder)
    }
    return changes
  }

  /// The items that would stop `add` with the same name, for example a launcher from another tool.
  private func blockers(of suitcase: Suitcase, _ instances: [Instance], except items: [String])
    -> [String]
  {
    instances.flatMap { instance in
      let copies = locations.appCopies(instance.kind)
      return [
        locations.launcher(instance.kind, suitcase.label),
        copies.appending(path: "\(instance.kind.name) \(suitcase.label).app"),
      ].filter { place in
        Target(place) != .absent && !items.contains { PathWalk.isSame($0, place.path) }
      }.map(\.path)
    }
  }

  // MARK: - Forget

  /// Takes a suitcase from `adopt` out of the registry. The apps and the data stay as they are.
  public func forget(_ name: String, dryRun: Bool = false) throws -> [String] {
    try Registry.withLock(on: locations.registry, unless: dryRun) {
      var registry = try Registry.load(from: locations.registry)
      let index = try registry.index(of: name)
      let suitcase = registry.suitcases.remove(at: index)
      // Without the registry, nothing would keep these apps on the correct account.
      let isOwn = suitcase.instances.contains { instance in
        instance.launcher.map { LaunchPlan(info: LaunchPlan.info(of: URL(filePath: $0))) != nil }
          == true
      }
      if isOwn {
        throw Failure(
          "This tool made an app of \(suitcase.label). Run `suitcase remove \(suitcase.id)`, which keeps the data."
        )
      }
      if suitcase.claude?.isDefault == true,
        let other = registry.suitcases.first(where: { $0.claude != nil })
      {
        throw Failure(
          "\(other.label) needs the default suitcase. Remove or forget \(other.label) first.")
      }
      var changes = [
        "Remove \(suitcase.label) from the registry. Its apps, launchers, and data stay as they are."
      ]
      if WatchItem(locations: locations, actions: actions).isUnused(in: registry) {
        changes.append("Stop the watch, because no app copy needs it then.")
      }
      if dryRun { return changes }
      try registry.save(to: locations.registry)
      if let folder = suitcase.claude?.setup?.folder {
        // The suitcase is already out of the registry. A link that stays does no damage.
        try? SkillInstaller(registry: registry, locations: locations).unlink(folder: folder)
      }
      return changes
    }
  }

  /// True if the agent runs in the terminal with the folder of this instance.
  private func hasOpenSession(_ instance: Instance) throws -> Bool {
    if let setup = instance.setup { return try setup.hasOpenSession() }
    guard let code = instance.codeData else { return false }
    let folder = PathWalk(URL(filePath: code)).realPath + "/"
    return try probe.codexFiles().contains { $0.hasPrefix(folder) }
  }

  /// Moves the items to the Trash, then runs the last step. If one step fails, it moves them back.
  private func discard(_ items: [URL], then finish: () throws -> Void) throws {
    var moved: [(original: URL, trashed: URL?)] = []
    do {
      for item in items { moved.append((item, try actions.discard(item))) }
      try finish()
    } catch {
      let lost = moved.reversed().filter { item in
        guard let trashed = item.trashed else { return true }
        return (try? files.moveItem(at: trashed, to: item.original)) == nil
      }
      if lost.isEmpty { throw error }
      throw EditError.notRestored(lost.map(\.original.path), cause: "\(error)")
    }
  }

  // MARK: - Open

  /// Opens each app in the suitcase, or only `app`.
  public func open(_ name: String, app: AgentApp? = nil) throws {
    let registry = try Registry.load(from: locations.registry)
    let suitcase = try registry.suitcase(name)
    let instances = try suitcase.instances(app)
    // One app that cannot open must not stop the other one.
    var failures: [any Error] = []
    for instance in instances {
      do { try open(instance, of: suitcase, in: registry) } catch { failures.append(error) }
    }
    if instances.count > 1, !failures.isEmpty {
      throw Failure(failures.map { "\($0)" }.joined(separator: "\n"))
    }
    if let failure = failures.first { throw failure }
  }

  private func open(_ instance: Instance, of suitcase: Suitcase, in registry: Registry) throws {
    var isNew = false
    var path = instance.launcher
    if instance.isDefault, path == nil || instance.hasStaleLauncherEntry {
      // Without a launcher, the app selects the default data. Only this instance can use that.
      path = instance.app
      isNew = try Doctor(registry: registry, locations: locations, probe: probe)
        .needsNewInstance(instance)
    }
    guard let path, files.fileExists(atPath: path) else {
      throw EditError.noLauncher(suitcase.label, instance.kind)
    }
    try registry.refuseBorrowedLogin(instance, of: suitcase, locations)
    // Another app from the same maker can take the place of the original.
    if path == instance.app, !probe.isSigned(URL(filePath: path), instance.kind) {
      throw Failure(
        "\(path) is not the \(instance.kind.name) app that \(instance.kind.maker) signed.")
    }
    // macOS only reports that the launcher started. Find the common errors before that.
    let plan = LaunchPlan(info: LaunchPlan.info(of: URL(filePath: path)))
    // Another app at this place opens the default data. Other tools only make Claude launchers.
    if plan == nil, instance.kind == .chatgpt, !instance.isDefault {
      throw Failure("\(path) is not a launcher of this tool. Nothing opened.")
    }
    if let plan {
      if !plan.opens(instance) {
        throw Failure(
          "The launcher \(path) opens the data of a different suitcase. Nothing opened.")
      }
      switch plan.step(open: try probe.commandLines()) {
      case .show: break
      case .quitFirst: throw LaunchPlan.isOpenElsewhere
      case .start:
        try plan.checkFolders()
        try plan.copy(probe).check()
      }
    }
    if !actions.open(URL(filePath: path), isNew) { throw EditError.cannotOpen(path) }
  }

  // MARK: - Helpers

  private func launcher(_ instance: Instance) -> Launcher? {
    guard let path = instance.launcher, files.fileExists(atPath: path) else { return nil }
    return Launcher(url: URL(filePath: path), actions: actions)
  }

  /// The app copy of this instance only. Never the app that all suitcases can use.
  private func ownApp(_ instance: Instance) -> URL? {
    guard instance.hasAppCopy(locations), let path = instance.app, files.fileExists(atPath: path)
    else { return nil }
    return URL(filePath: path)
  }

  private func refuseShared(
    _ path: String, by suitcase: Suitcase, _ owners: [Instance], in registry: Registry
  ) throws {
    for other in others(than: owners, of: suitcase, in: registry) {
      if overlaps(other, path) { throw EditError.isShared(path) }
    }
  }

  /// Two entries can have equal paths. Thus, only the ID and the app identify an instance.
  private func others(than owners: [Instance], of suitcase: Suitcase, in registry: Registry)
    -> [Instance]
  {
    registry.suitcases.flatMap { other in
      other.instances.filter { instance in
        other.id != suitcase.id || !owners.contains { $0.kind == instance.kind }
      }
    }
  }

  /// Another suitcase can hold a link to these folders at any depth, for example for its chats.
  private func refuseLinks(
    into folders: [String], by suitcase: Suitcase, _ owners: [Instance], in registry: Registry
  )
    throws
  {
    let roots = folders.map { PathWalk(URL(filePath: $0)) }
    // A link can go through these folders and end in a different place.
    func leadsInside(_ link: URL) -> Bool {
      let walk = PathWalk(link)
      return roots.contains(where: walk.passes)
    }
    // Codex reads these folders, also if the registry does not have the default ChatGPT app.
    var folders = [
      locations.codexSkills.appending(path: "skills"), locations.defaultCodeData(.chatgpt),
      locations.defaultDesktopData(.chatgpt),
    ]
    // The data of a removed suitcase can return, so its links must stay correct.
    let removed = (registry.removed ?? []).flatMap(\.instances)
    for other in others(than: owners, of: suitcase, in: registry) + removed {
      folders += other.dataFolders.map { URL(filePath: $0) }
      let setup = other.setup
      let files = [setup?.stateFile, setup?.memoryFolder, setup?.configuredFolder]
      if let file = files.compactMap(\.self).first(where: leadsInside) {
        throw EditError.isLinked(file.path)
      }
    }
    // The search does not go into a linked folder, except at the start.
    folders += folders.map { $0.appending(path: "skills") }
    var paths: Set<String> = []
    for folder in folders
    where paths.insert(folder.path).inserted && files.existingFolder(folder) != nil {
      if leadsInside(folder) { throw EditError.isLinked(folder.path) }
      // The search does not follow a link at the start.
      let start = folder.resolvingSymlinksInPath()
      if let link = try files.firstLink(in: start, where: leadsInside) {
        throw EditError.isLinked(link.path)
      }
    }
  }

  /// True if the paths are equal, or if one contains the other.
  private func overlaps(_ instance: Instance, _ path: String) -> Bool {
    let walk = PathWalk(URL(filePath: path))
    return [instance.app, instance.launcher, instance.desktopData, instance.codeData].compactMap(
      \.self
    )
    .contains { $0 == path || walk.overlaps(PathWalk(URL(filePath: $0))) }
  }
}

extension Suitcase {
  /// All instances, or only the one of this app. Throws if the suitcase does not have it.
  func instances(_ app: AgentApp?) throws -> [Instance] {
    guard let app else { return instances }
    guard let instance = self[app] else { throw EditError.hasNoApp(label, app) }
    return [instance]
  }
}

public enum EditError: Error, Equatable, CustomStringConvertible {
  case invalidLabel
  case labelInUse(String)
  case exists(String)
  case cannotSign(String)
  case cannotEditLauncher(String, reason: String)
  case notAnImage(String)
  case cannotMakeIcon
  case cannotSetIcon(String)
  case nothingToIcon(String)
  case hasNoApp(String, AgentApp)
  /// `removable` is another app in the suitcase that is not the default one.
  case isDefault(String, AgentApp, removable: AgentApp?)
  case isOpen(String)
  /// The app is closed, but this program from its copy runs.
  case hasHelper(String, String)
  case hasSession(String, AgentApp)
  case isShared(String)
  /// A link in another suitcase leads to the data.
  case isLinked(String)
  case changed(String)
  case notRestored([String], cause: String)
  case noLauncher(String, AgentApp)
  case cannotOpen(String)

  public var description: String {
    switch self {
    case .invalidLabel:
      "Use a label of 1 to 48 characters. Do not use a slash, a colon, or a period at the start."
    case .labelInUse(let label): "Another suitcase already uses the name \(label)."
    case .exists(let path):
      "\(path) already exists. Move it, or use a different name. Nothing changed."
    case .cannotSign(let path): "macOS could not sign \(path)."
    case .cannotEditLauncher(let path, let reason):
      "The tool cannot change \(path), because \(reason)."
    case .notAnImage(let path): "\(path) is not a picture that macOS can read."
    case .cannotMakeIcon: "macOS could not make the icon."
    case .cannotSetIcon(let path): "macOS could not set the icon of \(path)."
    case .nothingToIcon(let label):
      "\(label) has no launcher and no app copy, so it has no icon to change."
    case .hasNoApp(let label, let app): "\(label) has no \(app.name) app."
    case .isDefault(let label, let app, let removable):
      "\(label) holds the default \(app.name) app. The tool cannot remove it."
        + (removable.map { " To remove only \($0.name), add `--app \($0.rawValue)`." } ?? "")
    case .isOpen(let label): "\(label) is open. Quit it, then try again."
    case .hasHelper(let label, let program):
      "\(label) is closed, but `\(program)` from its app still runs. "
        + (program == "chrome-native-host"
          ? "A browser with the Claude extension started it. Quit the browser, then try again."
          : "Quit the program that uses it, then try again.")
    case .hasSession(let label, let app):
      "\(app.agentName) is open in \(label). End each session, then try again."
    case .isShared(let path): "Another suitcase also uses \(path). Nothing changed."
    case .isLinked(let path):
      "\(path) leads to this data, and another suitcase or agent uses it. Nothing changed."
    case .changed(let label): "\(label) changed during this command. Nothing changed. Try again."
    case .notRestored(let paths, let cause):
      "\(cause) These items are in the Trash, and the tool could not put them back: \(paths.joined(separator: ", "))."
    case .noLauncher(let label, let app): "\(label) has no launcher for \(app.name)."
    case .cannotOpen(let path): "macOS could not open \(path)."
    }
  }
}
