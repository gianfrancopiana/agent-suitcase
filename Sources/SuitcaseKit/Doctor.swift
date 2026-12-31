import Foundation
import os

/// Compares each suitcase with the registry and with the default instance. It only reads.
public struct Doctor {
  private let registry: Registry
  private var suitcases: [Suitcase] { registry.suitcases }
  private let locations: Locations
  private let probe: SystemProbe
  private let program: URL?
  private let files = FileManager.default

  /// `program` is the `suitcase` command, which each launcher contains.
  public init(
    registry: Registry, locations: Locations, program: URL? = Creator.program(),
    probe: SystemProbe = .live
  ) {
    self.registry = registry
    self.locations = locations
    self.probe = probe
    self.program = program
  }

  public func examine(only id: String? = nil) throws -> [Diagnosis] {
    let commands = try probe.commandLines()
    let selected = suitcases.filter { id == nil || $0.id == id }
    let signed = signedApps(selected.flatMap(\.instances))
    let chats = readCodexChats(selected)
    let build = program.flatMap(BuildID.init)
    let watch = WatchItem(locations: locations).state(commands, build: build)
    return selected.map { suitcase in
      let findings = suitcase.instances.flatMap { instance -> [Finding] in
        var found = folders(suitcase, instance) + launcherProgram(instance, build)
        found += app(suitcase, instance, commands: commands, signed: signed, watch: watch)
        found += separation(suitcase, instance, all: id != nil, chats: chats)
        found += setup(suitcase, instance)
        found += conversations(suitcase, instance)
        found += browserLinks(instance)
        return found.map {
          var finding = $0
          finding.app = instance.kind
          return finding
        }
      }
      return Diagnosis(
        id: suitcase.id, label: suitcase.label,
        apps: suitcase.instances.map { instance in
          let isOpen = commands.contains { instance.isMainProcess($0) }
          return .init(
            app: instance.kind, isOpen: isOpen, helper: isOpen ? nil : helper(of: instance, commands))
        },
        findings: findings + skill(suitcase))
    }
  }

  /// Throws if a process runs from the app copy, or uses the data of the suitcase.
  func refuseInUse(_ instance: Instance, of suitcase: Suitcase) throws {
    let commands = try probe.commandLines()
    guard commands.contains(where: { isUsed($0, by: instance) }) else { return }
    if let helper = helper(of: instance, commands) {
      throw EditError.hasHelper(suitcase.label, helper)
    }
    throw EditError.isOpen(suitcase.label)
  }

  private func isUsed(_ command: String, by instance: Instance) -> Bool {
    if let app = instance.app, app != locations.original(instance.kind).path,
      command.hasPrefix(app + "/")
    {
      return true
    }
    // The apps also start helper programs from their data folders.
    // ChatGPT also uses the folder of Codex for them.
    let folders = instance.kind == .claude ? [instance.desktopData] : instance.dataFolders
    return folders.contains { command.hasPrefix($0 + "/") } || uses(command, instance)
  }

  /// The program that still runs from the app copy while the app is closed. A browser with the Claude
  /// extension starts one, and keeps it open. Nil if the app itself or its data is in use.
  private func helper(of instance: Instance, _ commands: [String]) -> String? {
    guard instance.hasAppCopy(locations), let app = instance.app else { return nil }
    let folder = app + "/Contents/Helpers/"
    let used = commands.filter { isUsed($0, by: instance) }
    guard let first = used.first, used.allSatisfy({ $0.hasPrefix(folder) }) else { return nil }
    return first.dropFirst(folder.count).split(whereSeparator: { " /".contains($0) }).first
      .map(String.init)
  }

  /// True if another instance runs from the same app. macOS would show that one.
  func needsNewInstance(_ instance: Instance) throws -> Bool {
    guard let app = instance.app else { return false }
    return try probe.commandLines().contains {
      $0.hasPrefix(app + "/Contents/MacOS/") && !instance.isMainProcess($0)
    }
  }

  // MARK: - Folders

  private func folders(_ suitcase: Suitcase, _ instance: Instance) -> [Finding] {
    let paths = [
      (Finding.launcher, instance.launcher), (Finding.desktopData, instance.desktopData),
      (Finding.codeData, instance.codeData),
    ]
    var findings = paths.compactMap { name, path -> Finding? in
      guard let path, files.existingFolder(URL(filePath: path)) == nil else { return nil }
      // An agent creates its default folder at its first start.
      if name == Finding.codeData, instance.isUnusedDefault(locations) { return nil }
      return Finding(
        .problem, name, "\(locations.display(path)) does not exist.",
        advice: name == Finding.launcher ? launcherAdvice(suitcase, instance) : nil)
    }
    if instance.launcher == nil && !instance.isDefault {
      findings.append(
        Finding(
          .notice, Finding.launcher,
          "No launcher is registered, so `suitcase open` cannot open \(suitcase.label).",
          advice: launcherAdvice(suitcase, instance)))
    }
    if instance.codeData == nil && !instance.isUnusedDefault(locations) {
      findings.append(
        Finding(
          .problem, Finding.codeData,
          "No folder is registered. \(instance.kind.agentName) possibly uses the folder of another suitcase.",
          advice: instance.isDefault ? "Run `suitcase adopt`." : addAgain(suitcase)))
    }
    return findings
  }

  /// `add` finds the folder that has the conversations.
  private func addAgain(_ suitcase: Suitcase) -> String {
    "Remove \(suitcase.label), which keeps its data. Then add it again with the same name. In the terminal, use `suitcase remove` and `suitcase add --reuse-data`."
  }

  /// `refresh` makes the launcher again, or removes it from the registry.
  private func launcherAdvice(_ suitcase: Suitcase, _ instance: Instance) -> String? {
    let isRepairable =
      instance.hasStaleLauncherEntry || instance.lostLauncher(suitcase.label, locations) != nil
    return isRepairable ? Finding.refreshAdvice : nil
  }

  private func launcherProgram(_ instance: Instance, _ build: BuildID?) -> [Finding] {
    guard let build, let path = instance.launcher,
      Launcher(url: URL(filePath: path), actions: .live).isOld(for: build, of: instance)
    else { return [] }
    return [
      Finding(
        .notice, Finding.launcherProgram, "The launcher has a different version of `suitcase`.",
        advice: Finding.refreshAdvice)
    ]
  }

  // MARK: - App

  private struct InstalledApp: Hashable {
    let path: String
    let kind: AgentApp
  }

  /// Checks the signatures at the same time, because each check reads the full app.
  private func signedApps(_ instances: [Instance]) -> Set<InstalledApp> {
    let apps = Array(
      Set(
        instances.compactMap { instance in
          instance.app.map { InstalledApp(path: $0, kind: instance.kind) }
        }))
    let probe = probe
    let signed = OSAllocatedUnfairLock(initialState: Set<InstalledApp>())
    DispatchQueue.concurrentPerform(iterations: apps.count) { index in
      let app = apps[index]
      if probe.isSigned(URL(filePath: app.path), app.kind) {
        signed.withLock { _ = $0.insert(app) }
      }
    }
    return signed.withLock { $0 }
  }

  private func app(
    _ suitcase: Suitcase, _ instance: Instance, commands: [String], signed: Set<InstalledApp>,
    watch: WatchItem.State
  ) -> [Finding] {
    let kind = instance.kind
    guard let path = instance.app, files.existingFolder(URL(filePath: path)) != nil else {
      return [
        Finding(
          .problem, Finding.appSubject, "The app does not exist.",
          advice: "Install \(kind.name) again.")
      ]
    }
    var findings: [Finding] = []
    if !signed.contains(InstalledApp(path: path, kind: kind)) {
      findings.append(
        Finding(
          .problem, Finding.appSubject,
          "macOS cannot confirm that \(kind.maker) signed \(locations.display(path)).",
          advice: "Do not open it. Install \(kind.name) again, or let the launcher make a new copy."
        ))
    }
    // A helper program has the same flag, but its path is different.
    if commands.contains(where: { command in
      !command.hasPrefix(path + "/") && uses(command, instance)
        && command.components(separatedBy: " --")[0].hasSuffix(".app/Contents/MacOS/\(kind.name)")
    }) {
      findings.append(
        Finding(
          .problem, Finding.appSubject,
          "A different \(kind.name) app is open with the data of this suitcase.",
          advice: "Quit it, then open \(suitcase.label) with its launcher."))
    }
    let standard = locations.original(kind)
    if instance.isDefault || path == standard.path { return findings }

    // The path of a copy has no meaning to the app. Only the flag selects the data.
    if commands.contains(where: {
      $0.hasPrefix(path + "/Contents/MacOS/") && !instance.isMainProcess($0)
    }) {
      findings.append(
        Finding(
          .problem, Finding.appSubject, "The app is open with the data of another instance.",
          advice: "Quit it, then open it with its launcher."))
    }
    if let copy = AppCopy.version(URL(filePath: path)),
      let original = AppCopy.newestVersion(standard, kind), copy != original
    {
      let isOlder = copy.compare(original, options: .numeric) == .orderedAscending
      findings.append(
        Finding(
          .notice, Finding.appSubject,
          "The copy has version \(copy). \(standard.lastPathComponent) has version \(original), which is \(isOlder ? "newer" : "older")."
        ))
    }
    return findings + self.watch(watch, instance)
  }

  /// Without the watch, a start by macOS or by an update opens the copy with the default data.
  private func watch(_ state: WatchItem.State, _ instance: Instance) -> [Finding] {
    let advice = "Run `suitcase watch on`."
    switch state {
    case .on: return []
    case .old:
      return [
        Finding(
          .notice, WatchItem.subject, "The watch has a different version of `suitcase`.",
          advice: advice)
      ]
    case .stopped:
      return [
        Finding(
          .problem, WatchItem.subject,
          "The watch does not run, so macOS can open the copy with the default data.",
          advice: advice)
      ]
    case .off:
      let canUpdate = instance.kind == .claude && !blocksUpdates(instance)
      return [
        Finding(
          .notice, WatchItem.subject,
          "After a restart\(canUpdate ? " or an update" : ""), macOS can open the copy with the default data.",
          advice: advice)
      ]
    }
  }

  private func uses(_ command: String, _ instance: Instance) -> Bool {
    DataFlag.selects(instance.desktopData, in: command)
  }

  /// Claude reads this setting from a folder next to the data folder.
  private func blocksUpdates(_ instance: Instance) -> Bool {
    let library = URL(filePath: instance.desktopData + "-3p/configLibrary")
    guard let id = ClaudeSetup.json(library.appending(path: "_meta.json"))?["appliedId"] as? String
    else { return false }
    return ClaudeSetup.json(library.appending(path: "\(id).json"))?["disableAutoUpdates"] as? Bool
      == true
  }

  // MARK: - Skill

  private var installer: SkillInstaller {
    SkillInstaller(registry: registry, locations: locations)
  }

  /// Reports an old skill once, because all links lead to the same copy.
  private func skill(_ suitcase: Suitcase) -> [Finding] {
    guard suitcase.id == suitcases.first?.id, installer.isInstalled, !installer.isCurrent else {
      return []
    }
    return [
      Finding(
        .problem, SkillInstaller.subject, "The installed `suitcase` skill is from another version.",
        advice: "Run `suitcase skill install`.")
    ]
  }

  // MARK: - Separation

  /// Reads the chat folders of each ChatGPT instance once, because each pair needs them.
  private func readCodexChats(_ selected: [Suitcase]) -> [String: CodexChats] {
    guard selected.contains(where: { $0.chatgpt != nil }) else { return [:] }
    let folders = (suitcases + registry.hiddenChatGPT(locations)).compactMap(\.chatgpt?.codeData)
    return Dictionary(uniqueKeysWithValues: Set(folders).map { ($0, CodexChats($0)) })
  }

  /// `start` is the first part of the sentence, which names the folder.
  private func unreadableChats(_ start: String) -> Finding {
    Finding(
      .problem, "Memory", "\(start) or follow a link in it, so a check is not complete.",
      advice: "Check the permissions and the links in `sessions` and `archived_sessions`.")
  }

  private func separation(
    _ suitcase: Suitcase, _ instance: Instance, all: Bool, chats: [String: CodexChats]
  ) -> [Finding] {
    func codexChats(_ instance: Instance) -> CodexChats? {
      instance.kind == .chatgpt ? instance.codeData.flatMap { chats[$0] } : nil
    }
    func sharesChats(with other: Instance) -> Bool {
      if let mine = codexChats(instance), let theirs = codexChats(other) {
        return mine.overlaps(theirs)
      }
      guard let mine = instance.setup, let theirs = other.setup else { return false }
      return !mine.chatFolders.isDisjoint(with: theirs.chatFolders)
    }
    var findings: [Finding] = []
    // A full report shows each pair once, at the later suitcase.
    var others =
      all
      ? suitcases.filter { $0.id != suitcase.id } : Array(suitcases.prefix { $0.id != suitcase.id })
    if instance.kind == .chatgpt {
      others += registry.hiddenChatGPT(locations)
    }
    for other in others {
      guard let otherInstance = other[instance.kind] else { continue }
      func share(_ path: (Instance) -> String?) -> Bool {
        guard let mine = path(instance), let theirs = path(otherInstance) else {
          return false
        }
        return PathWalk.isSame(mine, theirs)
      }
      if share(\.desktopData) {
        findings.append(
          Finding(.problem, Finding.desktopData, "\(other.label) uses the same folder."))
      }
      let selects = [(instance, otherInstance), (otherInstance, instance)].contains {
        first, second in
        guard let folder = first.setup?.configuredFolder, let code = second.codeData
        else { return false }
        return PathWalk.isSame(folder.path, code)
      }
      if selects {
        findings.append(
          Finding(
            .problem, Finding.codeData,
            "`CLAUDE_CONFIG_DIR` in a `settings.json` file mixes this suitcase with \(other.label).",
            advice: "Remove `CLAUDE_CONFIG_DIR` from the file."))
      }
      if share(\.codeData) {
        // `borrowedLogins` reports this for ChatGPT.
        if instance.kind == .claude {
          // That is how each Claude app works without this tool, so nothing is broken.
          let isUsual = instance.sharesCodeData(locations) || otherInstance.sharesCodeData(locations)
          findings.append(
            isUsual
              ? Finding(
                .notice, Finding.codeData,
                "\(other.label) uses the same Claude Code folder, so both have the same memory, settings, and skills."
              ) : Finding(.problem, Finding.codeData, "\(other.label) uses the same folder."))
        }
      } else if sharesChats(with: otherInstance) {
        findings.append(
          Finding(.problem, "Memory", "\(other.label) uses the same folder for chats and memory."))
      }
      if !share(\.codeData), let account = instance.setup?.account,
        account == otherInstance.setup?.account
      {
        findings.append(
          Finding(
            .problem, "Account", "Claude Code uses the same account as \(other.label).",
            advice: "If this is an error, sign out in one instance and sign in again."))
      }
    }
    if codexChats(instance)?.isComplete == false {
      findings.append(unreadableChats("The tool cannot read a chat folder"))
    }
    return findings + hiddenChats(suitcase, instance, all: all, chats: chats)
      + borrowedLogins(suitcase, instance)
  }

  /// A removed suitcase and an unregistered default folder have no diagnosis of their own.
  /// A full report shows them once, at the first suitcase with ChatGPT. A report of one suitcase
  /// (`all`) always shows them.
  private func hiddenChats(
    _ suitcase: Suitcase, _ instance: Instance, all: Bool, chats: [String: CodexChats]
  ) -> [Finding] {
    guard instance.kind == .chatgpt,
      all || suitcases.first(where: { $0.chatgpt != nil })?.id == suitcase.id
    else { return [] }
    // The suitcases in this report already cover their own folders.
    var covered = (all ? [suitcase] : suitcases).compactMap(\.chatgpt?.codeData)
    return registry.hiddenChatGPT(locations).compactMap { other in
      guard let folder = other.chatgpt?.codeData, chats[folder]?.isComplete == false,
        !covered.contains(where: { PathWalk.isSame($0, folder) })
      else { return nil }
      covered.append(folder)
      return unreadableChats(
        "\(other.label): the tool cannot read a chat folder in \(locations.display(folder))")
    }
  }

  /// Each suitcase shows its own error here, because only the suitcase with the link cannot start.
  /// The account of Codex is only in the file with its login. The tool does not read that file.
  private func borrowedLogins(_ suitcase: Suitcase, _ instance: Instance) -> [Finding] {
    registry.loginOwners(of: instance, in: suitcase, locations).compactMap { other in
      guard let owner = other.chatgpt, let mine = instance.codexLogin, let theirs = owner.codexLogin
      else { return nil }
      if let folder = instance.codeData, let ownerFolder = owner.codeData,
        PathWalk.isSame(folder, ownerFolder)
      {
        return Finding(.problem, Finding.codeData, "\(other.label) uses the same folder.")
      }
      let paths = (locations.display(mine), locations.display(theirs))
      return Finding(
        .problem, "Account", "\(other.label) uses the same login file.",
        // The other file is the real login. Without it, both instances are signed out.
        advice: files.isLink(URL(filePath: mine))
          ? "Remove the link `\(paths.0)`, then sign in again."
          : "Compare `\(paths.0)` and `\(paths.1)`.")
    }
  }

  // MARK: - Conversations

  /// The app lists a conversation also if its messages are in a different folder of Claude Code. Then
  /// it cannot open the conversation.
  private func conversations(_ suitcase: Suitcase, _ instance: Instance) -> [Finding] {
    guard instance.kind == .claude, !instance.isDefault, let folder = instance.codeData else {
      return []
    }
    let sessions = ClaudeSessions(desktopData: instance.desktopData)
    let standard = locations.defaultCodeData(.claude).path
    // Then `add` selects the default folder.
    let isRepairable =
      !instance.sharesCodeData(locations) && sessions.belong(to: standard, not: folder)
    return sessions.lost(from: folder, locations).map { place, count in
      Finding(
        isRepairable && place == standard ? .problem : .notice, "Conversations",
        "Claude cannot open \(count.conversations), because the messages are in \(locations.display(place)).",
        advice: isRepairable && place == standard
          ? addAgain(suitcase)
          : "To open them, copy their files to `projects` in \(locations.display(folder)).")
    }
  }

  /// The default app reports these files, because no suitcase owns them.
  private func browserLinks(_ instance: Instance) -> [Finding] {
    guard instance.kind == .claude, instance.isDefault else { return [] }
    return BrowserLink.all(locations).filter {
      Target.isConfirmedMissing(URL(filePath: $0.program))
    }.map {
      Finding(
        .notice, BrowserLink.subject,
        "\($0.browser) cannot connect its Claude extension, because \(locations.display($0.program)) does not exist.",
        advice: "Quit Claude, then open it again.")
    }
  }

  // MARK: - Setup

  private func setup(_ suitcase: Suitcase, _ instance: Instance) -> [Finding] {
    guard let profile = instance.setup, files.existingFolder(profile.folder) != nil else {
      return []
    }
    var findings = profile.damagedFiles.map {
      Finding(
        .problem, $0.lastPathComponent, "\(locations.display($0.path)) is not readable as JSON.")
    }
    let brokenLinks = profile.brokenChatLinks.map { locations.display($0.path) }
    if !brokenLinks.isEmpty {
      findings.append(
        Finding(
          .problem, "Memory",
          "These links to chats or memory are broken: \(brokenLinks.joined(separator: ", ")).",
          advice: "If the folder is on another disk, connect the disk."))
    }
    // A repair here would also change the other suitcase. `separation` reports the problem.
    let isSharedFolder = suitcases.contains {
      $0.id != suitcase.id
        && $0.claude?.setup.map { PathWalk.isSame($0.folder.path, profile.folder.path) } == true
    }
    if isSharedFolder, !instance.isDefault { return findings }
    let standard = suitcases.first { $0.claude?.isDefault == true && $0.id != suitcase.id }
    let source = standard?.claude?.existingSetup
    if source == nil && !instance.isDefault && !instance.items(.shared).isEmpty {
      findings.append(
        Finding(
          .problem, "Sharing",
          "The tool cannot check the shared items, because it cannot find the default suitcase."))
    }
    return findings
      + SetupItem.all.flatMap { item -> [Finding] in
        guard profile.canRead(item) else {
          return [Finding(.problem, item.name, "The tool cannot read this folder.")]
        }
        let rule = instance.sharing[item.name] ?? .undecided
        let broken = profile.brokenNames(of: item)
        let brokenLinks =
          broken.isEmpty
          ? nil
          : Finding(
            .problem, item.name, "Broken links: \(broken.joined(separator: ", ")).",
            advice:
              "Make the original files available again. If you do not need them, delete the links.")
        guard let standard, let source else { return [brokenLinks].compactMap(\.self) }

        if let finding = accountSettings(item, rule, profile, from: source, of: standard) {
          return [finding]
        }
        if rule == .separate {
          return [brokenLinks, stillLinked(item, profile, to: source, of: standard)]
            .compactMap(\.self)
        }
        guard source.canRead(item) else {
          return [
            Finding(
              .problem, item.name, "The tool cannot read this folder in \(standard.label).")
          ]
        }
        let comparison = Sharing(source: source, profile: profile).differences(in: item).map {
          Comparison(
            suitcase: suitcase, standard: standard, item: item, differences: $0, source: source,
            profile: profile)
        }
        let finding =
          rule == .shared ? comparison?.sharedFinding : brokenLinks ?? comparison?.undecidedFinding
        return [finding].compactMap(\.self)
      }
  }

  /// These settings select an account or a memory folder. A shared file mixes the accounts.
  private func accountSettings(
    _ item: SetupItem, _ rule: SharingRule, _ profile: ClaudeSetup, from source: ClaudeSetup,
    of standard: Suitcase
  ) -> Finding? {
    guard case .file(let name) = item else { return nil }
    let original = source.folder.appending(path: name)
    let names = ClaudeSetup.accountSettings(in: original)
    let isLinked = PathWalk.isSame(profile.folder.appending(path: name).path, original.path)
    if names.isEmpty || !(isLinked || rule == .shared) { return nil }
    return Finding(
      .problem, item.name,
      "Do not share this file. In \(standard.label), it contains \(ClaudeSetup.accountSettingKinds): \(names.joined(separator: ", ")).",
      advice: isLinked
        ? "Replace the link with a copy that does not contain these settings. Then set the rule to `separate`."
        : "Set the rule to `separate`.")
  }

  /// The rule does not remove a link, so an edit can still change the default suitcase.
  private func stillLinked(
    _ item: SetupItem, _ profile: ClaudeSetup, to source: ClaudeSetup, of standard: Suitcase
  ) -> Finding? {
    let advice = "An edit changes both suitcases. To separate them, replace each link with a copy."
    if case .folder(let name) = item,
      PathWalk.isSame(
        profile.folder.appending(path: name).path, source.folder.appending(path: name).path)
    {
      return Finding(
        .notice, item.name, "The folder is still linked to \(standard.label).", advice: advice)
    }
    // The names can differ, because the user can rename a link.
    if let mine = profile.stateFile(of: item), let theirs = source.stateFile(of: item),
      PathWalk.isSame(mine.path, theirs.path)
    {
      return Finding(
        .notice, item.name, "Still linked to \(standard.label).",
        advice: "A change in one suitcase also changes the other.")
    }
    var originals = Set(source.paths(of: item).values.compactMap { PathWalk($0).end })
    // The tool links its own skill into each suitcase. The user did not share it.
    if let own = PathWalk(installer.source).end { originals.remove(own) }
    let names = profile.paths(of: item)
      .filter { PathWalk($0.value).end.map(originals.contains) == true }.keys.sorted()
    if names.isEmpty { return nil }
    return Finding(
      .notice, item.name, "Still linked to \(standard.label): \(names.joined(separator: ", ")).",
      advice: advice)
  }
}
