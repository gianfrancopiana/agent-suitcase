import Foundation

/// Finds the Claude instances on this Mac. It only reads.
struct ClaudeDiscovery {
  /// The bundle IDs of another tool that makes launchers. You can rename its apps, so only the ID
  /// shows which data each one opens.
  enum LauncherBundleID {
    static let original = "local.claudeprofiles.original"
    static let second = "local.claudeprofiles.second"
    static let secondSuffix = "Second"
  }

  private struct App {
    let url: URL
    let bundleID: String?
    /// Only a launcher of this tool states what it opens.
    let plan: LaunchPlan?
    /// The file name without `.app` and without the `Claude ` prefix.
    let name: String

    func isNamed(_ other: String) -> Bool { name.lowercased() == other.lowercased() }

    func opens(_ data: URL) -> Bool {
      plan.map { PathWalk.isSame($0.desktopData, data.path) } == true
    }
  }

  private let locations: Locations
  private let files = FileManager.default

  init(locations: Locations) { self.locations = locations }

  /// The default instance comes first. The others follow in alphabetical order.
  func find() -> [FoundInstance] {
    let folders = files.visibleContents(of: locations.applicationSupport)
      .filter { $0.lastPathComponent.lowercased().hasPrefix("claude") }
    let copies = folders.flatMap(claudeApps).filter { $0.bundleID == AgentApp.claude.bundleID }
    let sharedApp = files.existingFolder(locations.original(.claude))
    let defaultCode = files.existingFolder(locations.defaultCodeData(.claude))

    var launchers = findLaunchers()
    let original = launchers.first { $0.bundleID == LauncherBundleID.original }
    // The user of `claude-launchers` can select a different folder. Then the name finds the data.
    let hasUsualFolder = folders.contains {
      profileSuffix($0) == LauncherBundleID.secondSuffix && AgentApp.claude.isDesktopData($0)
    }
    let second =
      hasUsualFolder ? launchers.first { $0.bundleID == LauncherBundleID.second } : nil
    let planned = launchers.filter { $0.plan?.isUsual(.claude, in: locations) == true }
    launchers.removeAll {
      $0.plan != nil || $0.bundleID == LauncherBundleID.original
        || $0.bundleID == LauncherBundleID.second && hasUsualFolder
    }

    var others: [FoundInstance] = []
    for data in folders {
      // A new suitcase has an empty data folder until its first start.
      let isPlanned = planned.contains { $0.opens(data) }
      guard let suffix = profileSuffix(data), isPlanned || AgentApp.claude.isDesktopData(data)
      else {
        continue
      }
      var launcher = planned.first { $0.opens(data) }
      if launcher == nil, suffix == LauncherBundleID.secondSuffix { launcher = second }
      if launcher == nil, let index = launchers.firstIndex(where: { $0.isNamed(suffix) }) {
        launcher = launchers.remove(at: index)
      }
      let label = launcher?.name ?? suffix
      let plan = launcher?.plan
      let copy = copies.first { copy in
        !planned.contains { $0.plan?.app == copy.url.path }
          && (copy.isNamed(suffix) || copy.isNamed(label))
      }
      // The launcher makes a missing copy again, so its plan is correct without the copy.
      let app = plan?.app ?? copy?.url.path
      let names = [suffix.lowercased(), suffix].map {
        locations.home.appending(path: ".claude-\($0)")
      }
      let code =
        plan?.codeData
        ?? codeData(
          of: data, named: names.lazy.compactMap(files.existingFolder).first, launcher: launcher)
      var sharing: [String: SharingRule] = [:]
      if let defaultCode, let code, code != defaultCode.path {
        sharing = Sharing(
          source: ClaudeSetup(folder: defaultCode, isDefault: true),
          profile: ClaudeSetup(folder: URL(filePath: code), isDefault: false)
        ).observe()
      }
      others.append(
        FoundInstance(
          id: plan?.id, label: label,
          instance: Instance(
            isDefault: false, app: app ?? sharedApp?.path, launcher: launcher?.url.path,
            desktopData: data.path, codeData: code, sharing: sharing),
          assumed: app == nil && sharedApp != nil ? [.app] : []))
    }

    let defaultData = locations.defaultDesktopData(.claude)
    guard AgentApp.claude.isDesktopData(defaultData) else { return others }
    // One launcher that fits no other instance probably opens the default instance.
    let guess = original == nil && launchers.count == 1 ? launchers.first : nil
    let launcher = original ?? guess
    let standard = FoundInstance(
      label: launcher?.name ?? "Default",
      instance: Instance(
        isDefault: true, app: sharedApp?.path, launcher: launcher?.url.path,
        desktopData: defaultData.path, codeData: locations.defaultCodeData(.claude).path),
      assumed: guess == nil ? [] : [.launcher])
    return [standard] + others
  }

  /// The folder of Claude Code for an app that another tool set up. Without the variable for it, each
  /// Claude app uses the default folder.
  private func codeData(of data: URL, named: URL?, launcher: App?) -> String? {
    guard let standard = files.existingFolder(locations.defaultCodeData(.claude)) else {
      return named?.path
    }
    // A folder with the correct name can belong to the terminal only. The conversations show it.
    if ClaudeSessions(desktopData: data.path).belong(to: standard.path, not: named?.path) {
      return standard.path
    }
    if let named { return named.path }
    guard let launcher, !contains(AgentApp.claude.codeVariable, in: launcher) else { return nil }
    return standard.path
  }

  /// `Claude-Personal` gives `Personal`. Claude uses the `-3p` folders for its own settings.
  private func profileSuffix(_ folder: URL) -> String? {
    let name = folder.lastPathComponent
    guard name.hasPrefix("Claude-"), !name.hasSuffix("-3p") else { return nil }
    let suffix = String(name.dropFirst("Claude-".count))
    return suffix.isEmpty ? nil : suffix
  }

  /// Claude Code creates its own file at the first start. Before that, only the links from this tool
  /// can be there.
  static func isUnusedSetup(_ folder: URL) -> Bool {
    let files = FileManager.default
    func entries(_ folder: URL) -> [URL]? {
      (try? files.contentsOfDirectory(atPath: folder.path))?.map { folder.appending(path: $0) }
    }
    return entries(folder)?.allSatisfy { item in
      guard SetupItem.named(item.lastPathComponent)?.canLink == true else { return false }
      return files.isLink(item) || entries(item)?.allSatisfy(files.isLink) == true
    } == true
  }

  /// Prefers the launcher in the home folder if two launchers have the same name.
  private func findLaunchers() -> [App] {
    var names: Set<String> = []
    return [locations.userApplications, locations.applications].flatMap(claudeApps)
      .filter { isLauncher($0) && names.insert($0.name.lowercased()).inserted }
  }

  private func isLauncher(_ app: App) -> Bool {
    app.bundleID?.hasPrefix(AgentApp.claude.makerID) != true && contains("user-data-dir", in: app)
  }

  /// True if the program of a launcher contains this text.
  private func contains(_ text: String, in app: App) -> Bool {
    let contents = app.url.appending(path: "Contents")
    let programs =
      files.visibleContents(of: contents.appending(path: "MacOS"))
      + [contents.appending(path: "Resources/Scripts/main.scpt")]
    // A compiled AppleScript can store its text as UTF-16.
    let texts = [String.Encoding.utf8, .utf16BigEndian, .utf16LittleEndian]
      .compactMap { text.data(using: $0) }
    return programs.contains { program in
      guard let bytes = try? Data(contentsOf: program, options: .mappedIfSafe) else { return false }
      return texts.contains { bytes.range(of: $0) != nil }
    }
  }

  /// Returns the apps with a name that starts with `Claude `.
  private func claudeApps(in folder: URL) -> [App] {
    files.visibleContents(of: folder).compactMap { url in
      let name = url.deletingPathExtension().lastPathComponent
      guard url.pathExtension == "app", name.hasPrefix("Claude ") else { return nil }
      let info = LaunchPlan.info(of: url)
      return App(
        url: url, bundleID: info["CFBundleIdentifier"] as? String,
        plan: LaunchPlan(info: info),
        name: String(name.dropFirst("Claude ".count)))
    }
  }
}
