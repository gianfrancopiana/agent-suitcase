import AppKit
import Observation
import SuitcaseKit
import SwiftUI
import os

/// Runs the same operations as the `suitcase` command, away from the main thread.
@MainActor @Observable
final class Model {
  private(set) var diagnoses: [Diagnosis] = []
  private var registry = Registry()
  /// The suitcases that hold a default app. The tool cannot remove them.
  var defaultIDs: Set<String> { Set(registry.suitcases.filter(\.isDefault).map(\.id)) }
  /// The name of the suitcase with the original Claude app.
  var defaultClaude: String? { registry.standard(.claude)?.label }
  /// The apps with a copy of their own, by the ID of the suitcase. Only a copy has its own icon in
  /// the Dock.
  private var copies: [String: [AgentApp]] = [:]
  private(set) var icons: [String: [AgentApp: NSImage]] = [:]
  /// The icons that stay in the Dock when the user selects a different one.
  private(set) var fixedIcons: [String: [AgentApp: NSImage]] = [:]
  /// The apps of each suitcase that can get a different icon.
  private(set) var iconApps: [String: [AgentApp]] = [:]
  /// True when the window has the state of the suitcases.
  private(set) var isLoaded = false
  /// True while a change runs. A refresh does not count, because it must not disable a button.
  var isChanging: Bool { changes > 0 }
  private var changes = 0
  @ObservationIgnored private var pending = 0
  @ObservationIgnored private var needsRefresh = false
  @ObservationIgnored private var last: Task<Void, Never>?
  /// The apps that the tool adds now.
  private(set) var additions: [Addition] = []
  struct Addition: Equatable {
    /// Nil for a new suitcase.
    let id: String?
    let label: String
    /// The icon of each new app.
    let designs: [AgentApp: IconDesign]
    var fill = IconFill(start: .now)
  }
  /// The additions that are ready, while their icons become bright.
  private var arrivals: [Addition] = []
  var error: String?
  /// The instances that wait for the agreement of the user.
  var found: Adoption? { didSet { if found == nil { isAdopting = false } } }
  /// True from the agreement until the window leaves the found apps.
  private var isAdopting = false
  /// True if a different program did the first setup, until the user leaves its steps.
  private(set) var isSetUpByAgent = false
  /// False if the registry was not readable. The window then does not know if there are suitcases.
  @ObservationIgnored private var hasRegistry = false
  /// The apps that nobody opened yet, by the ID of the suitcase.
  private(set) var unopened: [String: [AgentApp]] = [:]
  /// An original app that the user installed after the setup.
  private(set) var newcomer: Adoption?
  private(set) var watch = WatchItem.State.off
  /// True if the background item is off in System Settings.
  private(set) var isWatchBlocked = false
  /// True until the first setup asked the user for the background item. It must not start before.
  var asksForWatch = false
  /// True if the background item had its chance to start.
  var triedWatch: Bool { attempted.contains(.watch) }
  /// The automatic work that already ran. If it failed, the window shows a button instead.
  private var attempted: Set<Upkeep.Work> = []
  private(set) var isFinding = false
  /// True if the last search found no app.
  private(set) var foundNothing = false
  /// If an agent of the found apps can read the skill.
  private(set) var canInstallSkill = false
  /// If the original Claude app has skills that a new suitcase can share.
  private(set) var hasSkills = false

  private var drawn: [AgentApp: Samples] = [:]
  /// A small picture of each icon that the window offers, in the order of `IconDesign.offered`.
  var samples: [AgentApp: [NSImage]] { drawn.mapValues { $0.pictures.map(\.image) } }
  /// The results of `currentDesign`, because a view asks for them at each key press.
  @ObservationIgnored private var matches: [[String]: (icon: NSImage, design: IconDesign?)] = [:]
  @ObservationIgnored private var isFinishing = false

  private let locations = Locations.current()
  /// The first content of the window. The tool reads it while macOS makes the window.
  @ObservationIgnored private let preparation: Preparation
  @ObservationIgnored private var registryWatch: RegistryWatch?

  init() {
    registry = (try? Registry.load(from: locations.registry)) ?? Registry()
    preparation = Preparation(locations)
    registryWatch = RegistryWatch(locations.registry) { [weak self] in self?.readRegistry() }
  }

  /// The changes of this window also come here. They are already visible, so they need no refresh.
  private func readRegistry() {
    let last = last
    Task {
      await last?.value
      if let saved = try? Registry.load(from: locations.registry), saved != registry { refresh() }
    }
  }

  func leaveAgentSetup() { isSetUpByAgent = false }

  /// Waits for the first content, so that the window opens with it. On a slow Mac, the window opens
  /// without it, and shows only the names until it is ready.
  func prepare() {
    let isReady = preparation.group.wait(timeout: .now() + .milliseconds(400)) == .success
    // One part can be ready before the others.
    showPreparation()
    if !isReady {
      preparation.group.notify(queue: .main) { MainActor.assumeIsolated { self.showPreparation() } }
    }
  }

  private func showPreparation() {
    drawn.merge(preparation.samples.withLock { $0 }) { shown, _ in shown }
    // A complete examination can be faster if the disk is slow. An error shows after that one.
    guard let state = preparation.state.withLock({ $0.take() }), !isLoaded else { return }
    // Without a transition, because the user did not see the window before it.
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      show(.success(state))
      isLoaded = true
    }
  }

  private struct Preparation: Sendable {
    let group = DispatchGroup()
    let state = OSAllocatedUnfairLock<State?>(initialState: nil)
    let samples = OSAllocatedUnfairLock<[AgentApp: Samples]>(initialState: [:])

    init(_ locations: Locations) {
      let (state, samples) = (state, samples)
      let queue = DispatchQueue.global(qos: .userInteractive)
      queue.async(group: group) {
        let result = try? State(locations, probe: .quick)
        state.withLock { $0 = result }
      }
      for app in AgentApp.allCases {
        queue.async(group: group) {
          let drawn = Samples(app, locations)
          samples.withLock { $0[app] = drawn }
        }
      }
    }
  }

  /// The suitcases before the window has their state. It knows only their names.
  var unexamined: [Suitcase] { isLoaded ? [] : registry.suitcases }
  var isEmpty: Bool { isLoaded ? diagnoses.isEmpty : registry.suitcases.isEmpty }

  /// The data folders of all apps in the suitcase.
  func dataFolders(_ id: String) -> [String] {
    suitcase(id)?.instances.flatMap(\.dataFolders) ?? []
  }

  /// The name of the app in macOS. An original app does not have the name of the suitcase.
  func appName(_ id: String, _ app: AgentApp) -> String {
    suitcase(id)?[app]?.appName ?? app.name
  }

  private func suitcase(_ id: String) -> Suitcase? {
    registry.suitcases.first { $0.id == id }
  }

  func isOpen(_ id: String, _ app: AgentApp) -> Bool {
    diagnosis(id)?.apps.contains { $0.app == app && $0.isOpen } == true
  }

  /// The app that the user installed, and not a copy. Its launcher can have a different icon.
  func isOriginal(_ id: String, _ app: AgentApp) -> Bool { suitcase(id)?[app]?.isDefault == true }

  func hasCopy(_ id: String, _ app: AgentApp) -> Bool { copies[id]?.contains(app) == true }

  func diagnosis(_ id: String) -> Diagnosis? { diagnoses.first { $0.id == id } }

  func diagnosis(label: String) -> Diagnosis? {
    diagnoses.first { $0.label.lowercased() == label.lowercased() }
  }

  /// The paths of the apps that stay in the Dock of the user. Nil if they are not known.
  private var docked: Set<String>?

  /// If the Dock has all apps of the suitcase. Nil if it is not known.
  func isInDock(_ id: String) -> Bool? {
    docked.map { paths in
      (suitcase(id)?.instances ?? []).allSatisfy { instance in
        // The user can also have the launcher of an original app there.
        let places = [instance.dockApp, instance.launcher].compactMap(\.self)
        return places.isEmpty
          || places.contains { paths.contains(URL(filePath: $0).standardizedFileURL.path) }
      }
    }
  }

  func addToDock(_ id: String) {
    let apps = suitcase(id)?.instances.compactMap(\.dockApp).map { URL(filePath: $0) } ?? []
    perform { try DockEditor(locations: $0).add(apps) }
  }

  func open(_ id: String, _ app: AgentApp) {
    perform { try Self.editor(of: id, $0).open(id, app: app) }
  }

  // MARK: - Automatic work

  /// True if the next new app also turns on the watch.
  var addsWatch: Bool { watch == .off }

  /// For the button of the finding. Unlike the automatic start, this shows why it does not start.
  func startWatch() {
    if isWatchBlocked { return WatchItem.openSettings() }
    perform { _ = try WatchItem(locations: $0).turnOn() }
  }

  /// The user agreed to it in the first setup.
  func allowWatch() {
    asksForWatch = false
    attempted.insert(.watch)
    guard isInstalledApp else { return }
    perform {
      do { try Upkeep(locations: $0).perform(.watch) } catch {
        // The step then shows what to do in System Settings.
        if !WatchItem(locations: $0).isBlocked { throw error }
      }
    }
  }

  /// A program from the build folder must not go into the launchers or the watch of the user.
  private var isInstalledApp: Bool { Bundle.main.bundleIdentifier == "com.agentsuitcase.app" }

  private func keepUp(_ due: [Upkeep.Work]) {
    guard isInstalledApp, !isFinishing else { return }
    let work = due.filter { work in
      if work == .watch, asksForWatch { return false }
      // The user can edit the skill. Only a new version of this app replaces it.
      if work == .skill, UserDefaults.standard.string(forKey: "skill") == SkillInstaller.text {
        return false
      }
      return attempted.insert(work).inserted
    }
    if work.isEmpty { return }
    if work.contains(.skill) { UserDefaults.standard.set(SkillInstaller.text, forKey: "skill") }
    perform(isChange: false) { locations in
      let upkeep = Upkeep(locations: locations)
      // Without a message. If the watch does not run, its finding has a button for it.
      for work in work { try? upkeep.perform(work) }
    }
  }

  /// The apps that get their earlier data back.
  func keptApps(_ label: String, id: String?) -> [AgentApp] { registry.keptApps(label, id: id) }

  /// Moves the original ChatGPT app to the suitcase that the user selects.
  func placeChatGPT(in id: String) {
    do { try found?.placeChatGPT(in: id) } catch { self.error = "\(error)" }
  }

  /// While an operation runs, one refresh waits. The operation can miss an app that closes now.
  func refresh() {
    if isFinishing { return }
    if pending > 0 { needsRefresh = true } else { perform(isChange: false) { _ in } }
  }

  func findInstances() {
    if isFinding { return }
    isFinding = true
    foundNothing = false
    let locations = locations
    Task {
      defer { isFinding = false }
      do {
        let (adoption, places) = try await Task.detached {
          let registry = try Registry.load(from: locations.registry)
          // After the setup, only a new original app is of interest.
          let adoption =
            registry.suitcases.isEmpty
            ? Adoption(found: Discovery(locations: locations).find(), registry: registry)
            : Upkeep(locations: locations).originals(registry)
          let skill = SkillInstaller(registry: adoption.registry, locations: locations)
          return (adoption, skill.places())
        }.value
        canInstallSkill = places.contains { $0.state != .unavailable }
        if adoption.added.isEmpty, adoption.gained.isEmpty {
          foundNothing = true
        } else {
          found = adoption
        }
      } catch { self.error = "\(error)" }
    }
  }

  /// The found apps stay visible until the suitcases are ready. Without this, a second search could
  /// start in the meantime and find nothing.
  /// `names` holds the new names by the ID of the suitcase.
  func adopt(_ adoption: Adoption, names: [String: String], installsSkill: Bool) async {
    isAdopting = true
    _ = await perform {
      try adoption.save(to: $0.registry)
      for (id, name) in names { _ = try Self.editor(of: id, $0).rename(id, to: name) }
      guard installsSkill else { return }
      // Without the skill, the suitcases are still complete.
      do { try Self.installSkill($0) } catch {
        throw Failure("Your apps are ready, but the skill is not complete.\n\(error)")
      }
    }.value
  }

  /// A new Claude app needs the default one.
  func canAdd(_ app: AgentApp) -> Bool { app != .claude || defaultClaude != nil }

  /// If a new suitcase can get the app now. The app counts as installed until this is known.
  func isAvailable(_ app: AgentApp) -> Bool {
    canAdd(app) && (drawn[app]?.presence ?? .installed) == .installed
  }

  /// The user has only the older ChatGPT app, which has no Codex.
  var hasOldChatGPT: Bool { drawn[.chatgpt]?.presence == .different }

  /// The apps that the suitcase can get.
  func missingApps(_ diagnosis: Diagnosis) -> [AgentApp] {
    AgentApp.allCases.filter { canAdd($0) && !diagnosis.has($0) }
  }

  /// Adds apps to the suitcase with this ID, or makes a new suitcase. The result is false if no app
  /// is ready. The addition starts before this returns, so that a view can show it immediately.
  func add(
    _ label: String, to id: String?, apps: [(app: AgentApp, icon: IconDesign)], sharesSkills: Bool
  ) -> Task<Bool, Never> {
    let isReady = OSAllocatedUnfairLock(initialState: false)
    let addition = Addition(
      id: id, label: label,
      designs: Dictionary(uniqueKeysWithValues: apps.map { ($0.app, $0.icon) }))
    additions.append(addition)
    let kept = keptApps(label, id: id)
    let turnsOnWatch = isInstalledApp && !asksForWatch
    let work = perform {
      // The label can change while the window is open. The ID never changes.
      var id = id
      var warnings: [String] = []
      for (app, icon) in apps {
        do {
          let result = try Creator(locations: $0).add(
            id ?? label, app: app, icon: icon,
            shared: sharesSkills && app == .claude && !kept.contains(app) ? ["skills"] : [],
            reuseData: kept.contains(app),
            choice: id == nil ? .new : .existing)
          id = result.suitcase.id
          isReady.withLock { $0 = true }
          warnings += result.warnings
        } catch  where app != apps[0].app {
          // The first app is ready, so the error of the second one is not the full result.
          let cause = "\(error)".replacingOccurrences(of: " Nothing changed.", with: "")
          warnings.append("\(label) is ready, but without \(app.name). \(cause)")
        }
      }
      // Without the watch, a login can go to the wrong app. If this fails, `keepUp` can try once.
      if turnsOnWatch, isReady.withLock({ $0 }) { try? Upkeep(locations: $0).perform(.watch) }
      if !warnings.isEmpty { throw Failure(warnings.joined(separator: "\n")) }
    }
    return Task {
      _ = await work.value
      if let index = additions.firstIndex(of: addition) { additions.remove(at: index) }
      arrive(addition)
      return isReady.withLock { $0 }
    }
  }

  private func arrive(_ addition: Addition) {
    var arrival = addition
    arrival.fill.end = .now
    arrivals.append(arrival)
    Task { [arrival] in
      try? await Task.sleep(for: .seconds(IconFill.ending))
      arrivals.removeAll { $0 == arrival }
    }
  }

  /// How far this new app is. Nil for an app that was already there.
  func fill(_ app: AgentApp, of diagnosis: Diagnosis) -> IconFill? {
    (additions + arrivals).first {
      $0.designs[app] != nil && ($0.id ?? diagnosis.id) == diagnosis.id
        && ($0.id != nil || $0.label.lowercased() == diagnosis.label.lowercased())
    }?.fill
  }

  /// The user can make one suitcase at a time, so that an error always returns to its own form.
  var isAdding: Bool { additions.contains { $0.id == nil } }

  func isAdding(_ app: AgentApp, to id: String) -> Bool {
    additions.contains { $0.id == id && $0.designs[app] != nil }
  }

  func isAdding(_ app: AgentApp, label: String) -> Bool {
    additions.contains { $0.label == label && $0.designs[app] != nil }
  }

  /// The suitcases that are not ready yet.
  var newSuitcases: [Addition] {
    additions.filter { addition in
      // The suitcase replaces this row when it is ready.
      addition.id == nil
        && !diagnoses.contains { $0.label.lowercased() == addition.label.lowercased() }
    }
  }

  /// Returns the label after the change, which is the old one if the change failed.
  func rename(_ id: String, to label: String) async -> String? {
    _ = await perform { _ = try Self.editor(of: id, $0).rename(id, to: label) }.value
    return diagnosis(id)?.label
  }

  func setIcon(_ id: String, _ icon: IconDesign, app: AgentApp) async -> Bool {
    // Show it immediately. After the change, the window reads the real icon.
    let (old, sample) = (icons[id]?[app], sample(of: icon, app))
    if let sample { icons[id]?[app] = sample }
    let isChanged =
      await perform { _ = try Self.editor(of: id, $0).setIcon(icon, of: id, app: app) }.value
    // Without a readable registry, the preview is still here. A later choice stays.
    if !isChanged, let sample, icons[id]?[app] === sample { icons[id]?[app] = old }
    return isChanged
  }

  func sample(of icon: IconDesign, _ app: AgentApp) -> NSImage? {
    let index = IconDesign.offered.firstIndex { $0.design == icon }
    return index.flatMap { drawn[app]?.pictures[$0].image }
  }

  /// Waits until all changes are complete.
  func finish() async {
    isFinishing = true
    while pending > 0 {
      await last?.value
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  /// Draws the samples again if the user installed the app later, because the logo comes from the app.
  func loadSamples() async {
    await withTaskGroup(of: Void.self) { group in
      for app in AgentApp.allCases { group.addTask { await self.loadSamples(of: app) } }
    }
  }

  private func loadSamples(of app: AgentApp) async {
    let locations = locations
    // Before the first content is ready, the tool already draws them.
    guard let shown = drawn[app]?.presence else { return }
    let samples = await Task.detached {
      app.presence(at: locations.original(app)) == shown ? nil : Samples(app, locations)
    }.value
    guard let samples else { return }
    drawn[app] = samples
    matches = [:]
  }

  private struct Samples: Sendable {
    /// The state of the app when the tool drew the pictures.
    let presence: AgentApp.Presence
    let pictures: [(image: NSImage, colors: [CGFloat])]

    /// Draws all pictures at the same time, because each one takes about 50 ms.
    init(_ app: AgentApp, _ locations: Locations) {
      presence = app.presence(at: locations.original(app))
      let designs = IconDesign.offered.map(\.design)
      let drawn = OSAllocatedUnfairLock<[Int: (image: NSImage, colors: [CGFloat])]>(
        initialState: [:])
      DispatchQueue.concurrentPerform(iterations: designs.count) { index in
        // Only an app without a usable logo gets a letter. The window then shows the one of the app.
        let picture = designs[index].preview(label: app.name, app: app, locations: locations)
        let image = picture?.filled() ?? NSImage()
        let colors = image.colors()
        drawn.withLock { $0[index] = (image, colors) }
      }
      pictures = drawn.withLock { drawn in designs.indices.compactMap { drawn[$0] } }
    }
  }

  /// The offered icon that the app has now. The registry does not record it, so this compares them.
  func currentDesign(_ id: String, _ app: AgentApp) -> IconDesign? {
    guard let icon = icons[id]?[app], let drawn = drawn[app] else { return nil }
    let key = [id, app.rawValue]
    if let match = matches[key], match.icon === icon { return match.design }
    let design = closest(to: icon, in: drawn.pictures.map(\.colors))
    matches[key] = (icon, design)
    return design
  }

  private func closest(to icon: NSImage, in samples: [[CGFloat]]) -> IconDesign? {
    let colors = icon.colors()
    let scores = samples.map { sample -> CGFloat in
      guard !colors.isEmpty, sample.count == colors.count else { return 1 }
      return zip(colors, sample).reduce(0) { $0 + abs($1.0 - $1.1) } / CGFloat(colors.count)
    }
    guard let best = scores.min(), best < 0.045, let index = scores.firstIndex(of: best)
    else { return nil }
    return IconDesign.offered[index].design
  }

  func setRule(_ rule: SharingRule, for item: String, in id: String) {
    perform {
      _ = try Registry.update($0.registry) { try $0.set(rule, for: item, in: id) }
      // The links are the purpose of this rule, so they need no second click.
      guard rule == .shared else { return }
      try Self.repair(id, $0) { $0.name == item || $0.name.hasPrefix(item + "/") }
    }
  }

  /// Repairs only what this finding shows, because the user did not read the others.
  func repair(_ finding: Finding, in id: String) {
    let agreed = finding.repairs
    perform { try Self.repair(id, $0) { agreed.contains($0) } }
  }

  nonisolated private static func repair(
    _ id: String, _ locations: Locations, where isAgreed: (Repair) -> Bool
  ) throws {
    // Examine again, because a rule can change after the window shows it.
    let registry = try Registry.load(from: locations.registry)
    let current = try Doctor(registry: registry, locations: locations).examine(only: id)
    let backups = locations.newBackup()
    var failures: [String] = []
    for repair in current.flatMap(\.repairs) where isAgreed(repair) {
      do { try repair.perform(backups: backups) } catch { failures.append("\(error)") }
    }
    if !failures.isEmpty { throw Failure(failures.joined(separator: "\n")) }
  }

  func refreshLaunchers(_ id: String) {
    perform { _ = try Self.editor(of: id, $0).refresh(id) }
  }

  func updateSkill() {
    perform { try Self.installSkill($0) }
  }

  nonisolated private static func installSkill(_ locations: Locations) throws {
    let registry = try Registry.load(from: locations.registry)
    let failures = try SkillInstaller(registry: registry, locations: locations).install()
      .filter(\.isError)
      .compactMap { place in place.failure.map { "\(place.agent): \($0)." } }
    if !failures.isEmpty { throw Failure(failures.joined(separator: "\n")) }
  }

  /// `data` holds the data folders that `dataFolders` had when the user agreed. Without this check,
  /// the removal could also remove an app that a different operation added in the meantime.
  func remove(_ id: String, data: [String]) async {
    _ = await perform {
      let suitcase = try Registry.load(from: $0.registry).suitcases.first { $0.id == id }
      let items = suitcase.map(DockEditor.Items.init)
      _ = try Self.editor(of: id, $0).remove(id, deleteData: false, agreedData: data)
      // The last copy is gone, so nothing needs the watch.
      let watch = WatchItem(locations: $0)
      if watch.isUnused { _ = try watch.turnOff() }
      if let items { try DockEditor(locations: $0).remove(items) }
    }.value
  }

  /// The editor also accepts a label. Without this check, it could change a different suitcase that
  /// has the ID of a removed one as its label.
  nonisolated private static func editor(of id: String, _ locations: Locations) throws -> Editor {
    guard try Registry.load(from: locations.registry).suitcases.contains(where: { $0.id == id })
    else { throw Failure("This suitcase does not exist anymore.") }
    return Editor(locations: locations)
  }

  /// Runs the operations in order, so that no click is lost.
  /// The result is false if the operation failed.
  @discardableResult private func perform(
    isChange: Bool = true, _ operation: @escaping @Sendable (Locations) throws -> Void
  ) -> Task<Bool, Never> {
    let (locations, previous) = (locations, last)
    pending += 1
    if isChange { changes += 1 }
    let work = Task {
      await previous?.value
      let (message, state) = await Task.detached {
        () -> (String?, Result<State, Error>) in
        var message: String?
        do { try operation(locations) } catch { message = "\(error)" }
        return (
          message,
          Result { try State(locations, probe: .live) }
        )
      }.value
      show(state)
      if let message { error = message }
      isLoaded = true
      pending -= 1
      if isChange { changes -= 1 }
      if pending == 0, needsRefresh {
        needsRefresh = false
        refresh()
      } else if pending == 0, case .success(let state) = state {
        keepUp(state.due)
      }
      return message == nil
    }
    last = Task { _ = await work.value }
    return work
  }

  private struct State: Sendable {
    let registry: Registry
    let diagnoses: [Diagnosis]
    let watch: WatchItem.State
    let isWatchBlocked: Bool
    let docked: Set<String>?
    let newcomer: Adoption?
    let due: [Upkeep.Work]
    let iconApps: [String: [AgentApp]]
    let copies: [String: [AgentApp]]
    let icons: [String: [AgentApp: NSImage]]
    let fixedIcons: [String: [AgentApp: NSImage]]
    let hasSkills: Bool
    let unopened: [String: [AgentApp]]

    init(_ locations: Locations, probe: SystemProbe) throws {
      let registry = try Registry.load(from: locations.registry)
      let editor = Editor(locations: locations)
      func apps(_ find: (Suitcase) -> [AgentApp]) -> [String: [AgentApp]] {
        Dictionary(uniqueKeysWithValues: registry.suitcases.map { ($0.id, find($0)) })
      }
      let (iconApps, copies) = (apps(editor.iconApps), apps(editor.copiedApps))
      // The watch is an app of the user, so the quick list has it.
      let upkeep = Upkeep(locations: locations, probe: .quick)
      let originals = upkeep.originals(registry)
      let isKnown = originals.added.isEmpty && originals.gained.isEmpty
      self.registry = registry
      diagnoses = try Doctor(registry: registry, locations: locations, probe: probe).examine()
      // After the examination, because a new watch needs a moment to start.
      watch = try upkeep.watchState()
      isWatchBlocked = WatchItem(locations: locations).isBlocked
      docked = DockEditor(locations: locations).paths()
      newcomer = registry.suitcases.isEmpty || isKnown ? nil : originals
      due = upkeep.due(diagnoses, watch: watch, originals: originals)
      hasSkills =
        registry.standard(.claude)?.claude?.codeData.map(SkillInstaller.hasOtherSkills) ?? false
      unopened = apps { $0.instances.filter(\.isUnopened).map(\.kind) }
      self.iconApps = iconApps
      self.copies = copies
      icons = registry.suitcases.icons
      // Without a launcher, `icons` already has the icon of the app.
      fixedIcons = registry.suitcases.icons { suitcase, instance in
        let canChange = [iconApps, copies].allSatisfy {
          $0[suitcase.id, default: []].contains(instance.kind)
        }
        return canChange || instance.launcher == nil ? nil : instance.app
      }
    }
  }

  private func show(_ state: Result<State, Error>) {
    switch state {
    case .success(let state):
      if !isAdopting {
        if hasRegistry, registry.suitcases.isEmpty, !state.registry.suitcases.isEmpty {
          isSetUpByAgent = true
        }
        // A different program did it in the meantime, so the window must not offer it again.
        if let found, found.known != state.registry.suitcases { self.found = nil }
      }
      registry = state.registry
      hasRegistry = true
      hasSkills = state.hasSkills
      unopened = state.unopened
      diagnoses = state.diagnoses
      watch = state.watch
      // If something stops it later, or the user allows it in System Settings, it can start again.
      if watch == .on || isWatchBlocked && !state.isWatchBlocked { attempted.remove(.watch) }
      isWatchBlocked = state.isWatchBlocked
      docked = state.docked
      newcomer = state.newcomer
      iconApps = state.iconApps
      copies = state.copies
      fixedIcons = state.fixedIcons
      // A later change already shows its icon.
      icons = pending == 1 ? state.icons : state.icons.merging(icons) { $1 }
    case .failure(let failure):
      hasRegistry = false
      error = "\(failure)"
    }
  }
}

extension [Suitcase] {
  /// The icon of each app, by the ID of its suitcase.
  nonisolated var icons: [String: [AgentApp: NSImage]] {
    icons { _, instance in
      // The registry can still have a launcher that the user deleted.
      let launcher = instance.launcher.flatMap {
        FileManager.default.fileExists(atPath: $0) ? $0 : nil
      }
      return launcher ?? instance.app
    }
  }

  /// The icons of the files at `path`. It reads and draws many pictures at the same time, so do not
  /// use it on the main thread.
  nonisolated func icons(
    of path: (Suitcase, Instance) -> String?
  ) -> [String: [AgentApp: NSImage]] {
    let files = flatMap { suitcase in
      suitcase.instances.compactMap { instance in
        path(suitcase, instance).map { (id: suitcase.id, app: instance.kind, path: $0) }
      }
    }
    let icons = OSAllocatedUnfairLock<[String: [AgentApp: NSImage]]>(initialState: [:])
    DispatchQueue.concurrentPerform(iterations: files.count) { index in
      let file = files[index]
      let icon = NSWorkspace.shared.icon(forFile: file.path).filled()
      icons.withLock { $0[file.id, default: [:]][file.app] = icon }
    }
    return icons.withLock { $0 }
  }
}
