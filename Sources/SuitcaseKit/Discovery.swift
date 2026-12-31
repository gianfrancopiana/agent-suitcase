import Foundation

/// An instance on this Mac that the search found.
public struct FoundInstance: Equatable, Sendable {
  public enum Detail: String, Encodable, Sendable {
    case app, launcher
    /// The suitcase that gets the default ChatGPT app. Only the user knows which account it has.
    case chatgpt
  }

  /// The ID in the launcher, or nil if the tool did not make the launcher.
  var id: String?
  public var label: String
  public var instance: Instance
  /// The details that no name or bundle ID confirms. The user must check them.
  public var assumed: [Detail]
}

/// Finds the agent apps on this Mac and their data. It only reads.
public struct Discovery {
  private let locations: Locations
  private let files = FileManager.default

  public init(locations: Locations) { self.locations = locations }

  public func find() -> [FoundInstance] {
    ClaudeDiscovery(locations: locations).find() + findChatGPT()
  }

  /// Finds each instance with a launcher from `suitcase add`, and the default instance. No other
  /// name shows which data a ChatGPT app opens.
  private func findChatGPT() -> [FoundInstance] {
    let app = AgentApp.chatgpt
    var found: [FoundInstance] = []
    var used: [String] = []
    for url in [locations.userApplications, locations.applications]
      .flatMap(files.visibleContents)
    {
      let name = url.deletingPathExtension().lastPathComponent
      guard url.pathExtension == "app", name.hasPrefix("\(app.name) "),
        let plan = LaunchPlan(info: LaunchPlan.info(of: url)), plan.isUsual(app, in: locations),
        // One folder is sufficient. `doctor` reports the other one.
        let folder = [plan.desktopData, plan.codeData].lazy
          .compactMap({ files.existingFolder(URL(filePath: $0)) }).first,
        !used.contains(where: { PathWalk.isSame($0, folder.path) })
      else { continue }
      used.append(folder.path)
      found.append(
        FoundInstance(
          id: plan.id, label: String(name.dropFirst(app.name.count + 1)),
          instance: Instance(
            app, isDefault: false, app: plan.app, launcher: url.path,
            desktopData: plan.desktopData, codeData: plan.codeData),
          assumed: []))
    }
    // The instances with a launcher come first, because they already belong to a suitcase.
    let data = locations.defaultDesktopData(app)
    if app.isDesktopData(data) {
      let original = locations.original(app)
      let isInstalled = app.presence(at: original) == .installed
      found.append(
        FoundInstance(
          label: app.name,
          instance: Instance(
            app, isDefault: true, app: isInstalled ? original.path : nil, launcher: nil,
            desktopData: data.path,
            codeData: locations.defaultCodeData(app).path),
          assumed: []))
    }
    return found
  }
}

extension LaunchPlan {
  /// `remove` deletes these items. Accept only the places that `suitcase add` uses. A launcher with
  /// other paths does not open what the registry would show, so no suitcase gets it.
  func isUsual(_ kind: AgentApp, in locations: Locations) -> Bool {
    let app = URL(filePath: app).standardizedFileURL
    let code = URL(filePath: codeData).standardizedFileURL
    let desktop = URL(filePath: desktopData).standardizedFileURL
    let folder = app.deletingLastPathComponent()
    return self.kind == kind && app.pathExtension == "app"
      && folder.lastPathComponent == locations.appCopies(kind).lastPathComponent
      && PathWalk.isSame(folder.deletingLastPathComponent().path, locations.applicationSupport.path)
      && desktop.lastPathComponent.lowercased().hasPrefix("\(kind.name)-".lowercased())
      && PathWalk.isSame(
        desktop.deletingLastPathComponent().path, locations.applicationSupport.path)
      // `remove` never deletes the default folder of Claude Code.
      && (code.lastPathComponent.lowercased().hasPrefix(kind.codeFolder + "-")
        || kind == .claude && code.lastPathComponent == kind.codeFolder)
      && PathWalk.isSame(code.deletingLastPathComponent().path, locations.home.path)
  }
}
