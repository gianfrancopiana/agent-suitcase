import Foundation

/// The work that the window does without a question: the launchers get the current program, the
/// watch runs while an app copy needs it, and each shared item gets its link.
public struct Upkeep {
  public enum Work: Hashable, Sendable {
    /// Put the current program in the launchers of this suitcase.
    case launchers(String)
    /// Start the watch, or put the current program in it. An app copy always needs it.
    case watch
    /// Make these missing links for the items that this suitcase shares.
    case links(String, [String])
    /// Add the paths of an app that the user installed or started after the setup.
    case paths
    case skill
  }

  private let locations: Locations
  private let program: URL?
  private let probe: SystemProbe
  private let actions: SystemActions

  public init(
    locations: Locations, program: URL? = Creator.program(), probe: SystemProbe = .live,
    actions: SystemActions = .live
  ) {
    self.locations = locations
    self.program = program
    self.probe = probe
    self.actions = actions
  }

  /// The state of the watch, compared with the current program.
  public func watchState() throws -> WatchItem.State {
    WatchItem(locations: locations, actions: actions)
      .state(try probe.commandLines(), build: program.flatMap(BuildID.init))
  }

  /// The known apps and the original ones, if the registry does not know them completely. A new
  /// suitcase for each other data folder would bring back the ones that the user removed.
  public func originals(_ registry: Registry) -> Adoption {
    let known = registry.suitcases.flatMap(\.instances).map(\.desktopData)
    let found = Discovery(locations: locations).find().filter {
      $0.instance.isDefault || known.contains($0.instance.desktopData)
    }
    return Adoption(found: found, registry: registry)
  }

  public func due(
    _ diagnoses: [Diagnosis], watch: WatchItem.State, originals: Adoption
  ) -> [Work] {
    var work: [Work] = []
    for diagnosis in diagnoses {
      let findings = diagnosis.findings
      // `refresh` would also make a launcher again that the user deleted.
      if findings.contains(where: { $0.subject == Finding.launcherProgram }),
        !findings.contains(where: \.isLostLauncher)
      {
        work.append(.launchers(diagnosis.id))
      }
      let links = diagnosis.addedLinks.map(\.link)
      if !links.isEmpty { work.append(.links(diagnosis.id, links)) }
      if findings.contains(where: { $0.subject == SkillInstaller.subject }),
        !work.contains(.skill)
      {
        work.append(.skill)
      }
    }
    if watch != .on, WatchItem.isNecessary(for: originals.registry) { work.append(.watch) }
    if originals.onlyFillsPaths { work.append(.paths) }
    return work
  }

  public func perform(_ work: Work) throws {
    switch work {
    case .launchers(let id):
      _ = try Editor(locations: locations, program: program, probe: probe, actions: actions)
        .refresh(id)
    case .watch:
      // A new watch needs a moment to start, and a different program can change it in the meantime.
      guard try watchState() != .on,
        WatchItem.isNecessary(for: try Registry.load(from: locations.registry))
      else { return }
      _ = try WatchItem(locations: locations, actions: actions).turnOn(program: program)
      // The next examination must see it.
      for _ in 0..<10 where try watchState() == .stopped { Thread.sleep(forTimeInterval: 0.1) }
    case .links(let id, let links):
      // Examine again, because a rule can change in the meantime.
      let doctor = Doctor(
        registry: try Registry.load(from: locations.registry), locations: locations,
        program: program, probe: probe)
      let backups = locations.newBackup()
      for repair in try doctor.examine(only: id).flatMap(\.addedLinks)
      where links.contains(repair.link) {
        try repair.perform(backups: backups)
      }
    case .paths:
      let adoption = originals(try Registry.load(from: locations.registry))
      if adoption.onlyFillsPaths { try adoption.save(to: locations.registry) }
    case .skill:
      _ = try SkillInstaller(
        registry: try Registry.load(from: locations.registry), locations: locations
      ).install()
    }
  }
}

extension Diagnosis {
  /// The repairs that only add a link. The others move a file of the user, so they need a click.
  fileprivate var addedLinks: [Repair] { repairs.filter { $0.obstacle == .none } }
}

extension Adoption {
  /// The known suitcases that get an app.
  public var gained: [Suitcase] {
    changed.filter { suitcase in
      let old = known.first { $0.id == suitcase.id }
      return suitcase.instances.count > (old?.instances.count ?? 0)
    }
  }

  fileprivate var onlyFillsPaths: Bool {
    !isEmpty && !changed.isEmpty && added.isEmpty && emptied.isEmpty && gained.isEmpty
  }
}
