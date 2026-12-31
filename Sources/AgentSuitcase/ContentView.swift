import Combine
import SuitcaseKit
import SwiftUI

struct ContentView: View {
  /// The view that the user is in.
  enum Place: Hashable {
    /// The settings of a suitcase. Nil for the one that is most important now.
    case suitcase(String?)
    case new
    case addition(String, AgentApp)
    /// The question about the background item, before the next steps for these apps.
    case allow(String, [AgentApp])
    /// The next steps for the apps that the suitcase with this label gets.
    case ready(String, [AgentApp])
    /// An agent does the first setup, and there is no new suitcase yet.
    case waiting
  }

  /// Who does the first setup now.
  enum Setup: String { case none, user, agent }

  @Bindable var model: Model
  @State private var place = Place.suitcase(nil)
  @State private var draft = AddView.Draft()
  /// What the user entered in a view, if the tool could not add it.
  @State private var drafts: [Place: AddView.Draft] = [:]
  /// True while the user does the steps of the first setup here, also in the last step.
  @State private var isGuided = false
  /// The first setup, until there is a second suitcase. The user can close the window before that.
  @AppStorage("setup") private var setup = Setup.none
  @State private var card: CGFloat = 0
  @State private var notice: CGFloat = 0

  /// A Claude or ChatGPT app opened or closed, or the user returned to the window. A refresh checks
  /// the signature of each app copy, so other apps must not start it.
  private static let changes = Publishers.Merge(
    Publishers.Merge(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didLaunchApplicationNotification),
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didTerminateApplicationNotification)
    ).filter {
      let app = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      return AgentApp.allCases.contains { $0.bundleID == app?.bundleIdentifier }
    },
    NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
  ).receive(on: DispatchQueue.main)

  /// The user left the window.
  private static let departures = NotificationCenter.default
    .publisher(for: NSApplication.didResignActiveNotification).receive(on: DispatchQueue.main)

  var body: some View {
    ZStack {
      Theme.back
      current.environment(\.hasNotice, model.error != nil).padding(.bottom, noticeSpace)
    }
    .onPreferenceChange(CardHeight.self) { height in
      MainActor.assumeIsolated { card = height }
    }
    .overlay(alignment: .bottom) {
      if let error = model.error {
        Notice(text: error.forWindow) { model.error = nil }
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notice = $0 }
          .transition(.opacity)
      }
    }
    .ignoresSafeArea()
    .frame(width: Grid.width, height: height)
    .animation(.settle, value: model.error)
    .animation(.settle, value: model.diagnoses.map(\.id))
    .animation(.settle, value: model.found == nil)
    .onChange(
      of: model.diagnoses.map {
        [$0.id, $0.label] + $0.apps.map(\.app.rawValue)
          + model.unopened[$0.id, default: []].map(\.rawValue)
      }
    ) { follow() }
    .onChange(of: model.watch) { _, watch in
      if case .allow(let label, let apps) = place, watch == .on { show(.ready(label, apps)) }
    }
    // The window is not visible yet.
    .onAppear {
      model.prepare()
      follow()
    }
    // The window can now show what an agent made in the meantime.
    .onReceive(Self.departures) { _ in follow() }
    .task {
      model.refresh()
    }
    .onReceive(Self.changes) { _ in
      model.refresh()
      Task { await model.loadSamples() }
    }
  }

  /// The space that an error needs in addition to the line with the actions, which it covers.
  private var noticeSpace: CGFloat {
    model.error == nil ? 0 : max(0, notice - Grid.foot)
  }

  private var height: CGFloat {
    let page = Grid.head + Grid.dock + card + Grid.foot - Grid.titleBar
    let screen = NSApp.mainWindow?.screen ?? NSScreen.main
    let limit = (screen?.visibleFrame.height ?? .infinity) - Grid.titleBar
    return min(max(Grid.height, page) + noticeSpace, limit)
  }

  @ViewBuilder private var current: some View {
    if let found = model.found {
      FoundView(adoption: found, model: model) {
        // With two suitcases, the user already knows how this works.
        if model.diagnoses.count == 1 { guide() }
        model.found = nil
      }
      .transition(.opacity)
    } else if model.isEmpty, model.newSuitcases.isEmpty {
      StartView(model: model) { setup = .agent }.transition(.opacity)
    } else {
      Stage(title: title, dock: bar) { ZStack { page } }.transition(.opacity)
    }
  }

  /// The suitcase that needs the user, or else the first one.
  private var first: Diagnosis? {
    model.diagnoses.first(where: \.isBroken) ?? model.diagnoses.first(where: \.needsUser)
      ?? model.diagnoses.first
  }

  private var title: Text {
    switch place {
    case .new where isGuided: Step.second.title
    case .allow: Step.allow.title
    case .ready: isGuided ? Step.ready.title : Text(Step.ready.name)
    case .new, .suitcase, .addition, .waiting: Text(verbatim: "")
    }
  }

  private var bar: Dock {
    Dock(
      groups: groups, current: currentID(in: groups),
      select: isGuided
        ? nil
        : { id in
          // A click in the Dock keeps what the user entered. "Cancel" does not.
          if place == .new { drafts[.new] = draft }
          // Two suitcases have almost the same rows, and a transition would look like a flash.
          if case .suitcase = place { start(.suitcase(id)) } else { show(.suitcase(id)) }
        },
      add: isGuided || place == .new || place == .waiting || model.isAdding
        ? nil : { show(.new) },
      canAdd: model.isLoaded)
  }

  private var groups: [Dock.Group] {
    let new = AgentApp.allCases.filter(draft.apps.contains).map { app in
      Dock.App(app: app, icon: draft.designs[app].flatMap { model.sample(of: $0, app) })
    }
    switch place {
    case .new:
      // The addition starts a moment before the next view, and it is already in the Dock.
      if model.isAdding { return model.dock }
      let name = draft.label.trimmingCharacters(in: .whitespaces)
      return model.dock + [.init(id: Dock.newID, label: name.isEmpty ? "New" : name, apps: new)]
    case .addition(let id, let app):
      return model.dock.map {
        var group = $0
        if group.id == id, !group.apps.contains(where: { $0.app == app }) { group.apps += new }
        return group
      }
    case .suitcase, .allow, .ready, .waiting: return model.dock
    }
  }

  private func currentID(in groups: [Dock.Group]) -> String? {
    switch place {
    case .suitcase(let id): id ?? first?.id ?? groups.first?.id
    case .new: Dock.newID
    case .addition(let id, _): id
    case .allow(let label, _), .ready(let label, _): model.diagnosis(label: label)?.id ?? Dock.newID
    case .waiting: nil
    }
  }

  @ViewBuilder private var page: some View {
    switch place {
    case .suitcase(let id): settings(id)
    case .addition(let id, let app):
      if let diagnosis = model.diagnosis(id), !diagnosis.has(app) {
        add(to: (diagnosis, app))
      } else {
        settings(id)
      }
    case .new: add()
    case .allow(let label, let apps):
      AllowView(model: model) { show(.ready(label, apps)) }.transition(.opacity)
    case .ready(let label, let apps):
      ReadyView(label: label, apps: apps, model: model) {
        let id = model.diagnosis(label: label)?.id
        markSeen()
        // An agent can make more than one suitcase.
        show(unopened ?? .suitcase(id))
      }
      .id(label).transition(.opacity)
    case .waiting:
      WaitingView { withAnimation(.settle) { guide() } }.transition(.opacity)
    }
  }

  @ViewBuilder private func settings(_ id: String?) -> some View {
    if let diagnosis = id.flatMap({ model.diagnosis($0) }) ?? first {
      SettingsView(diagnosis: diagnosis, model: model) {
        show(.addition(diagnosis.id, $0))
      }
      .id(diagnosis.id).transition(.opacity)
    } else if let suitcase = model.dock.first(where: { $0.id == id }) ?? model.dock.first {
      LoadingView(suitcase: suitcase).id(suitcase.id).transition(.opacity)
    }
  }

  private func add(to target: AddView.Target? = nil) -> some View {
    let this = place
    return AddView(model: model, target: target, draft: $draft, isGuided: isGuided) {
      drafts[this] = nil
      show(.suitcase(target?.suitcase.id ?? first?.id))
    } added: { label, result in
      let entered = draft
      drafts[this] = nil
      let apps = AgentApp.allCases.filter(entered.apps.contains)
      let next = model.asksForWatch ? Place.allow(label, apps) : .ready(label, apps)
      show(next)
      Task {
        if await result.value { return }
        drafts[this] = entered
        // The user can already be in a different view.
        if place == next || place == .ready(label, apps) { show(this) }
      }
    }
    .transition(.opacity)
  }

  /// The first suitcase with apps that nobody opened yet. An agent can make them, or the user closed
  /// the window before the last step.
  private var unopened: Place? {
    for suitcase in model.diagnoses {
      let apps = unopened(in: suitcase)
      if !apps.isEmpty { return .ready(suitcase.label, apps) }
    }
    return nil
  }

  private func unopened(in suitcase: Diagnosis) -> [AgentApp] {
    model.unopened[suitcase.id, default: []].filter {
      suitcase.has($0) && !seen.contains(Self.key(suitcase.id, $0))
    }
  }

  /// The new apps that the user already saw. The window must not ask for them again.
  private var seen: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "seen") ?? []) }
    nonmutating set { UserDefaults.standard.set(newValue.sorted(), forKey: "seen") }
  }

  private static func key(_ id: String, _ app: AgentApp) -> String { "\(id)/\(app.rawValue)" }

  private func markSeen() {
    guard case .ready(let label, let apps) = place, let id = model.diagnosis(label: label)?.id
    else { return }
    seen.formUnion(apps.map { Self.key(id, $0) })
  }

  /// The user adds the second suitcase in this window.
  private func guide() {
    setup = .user
    isGuided = true
    start(.new)
  }

  /// The suitcases changed, here or in a different program.
  private func follow() {
    if model.diagnoses.count > 1 { setup = .none }
    // A new suitcase can get the ID of a removed one.
    if !model.diagnoses.isEmpty {
      seen.formIntersection(
        model.diagnoses.flatMap { suitcase in
          AgentApp.allCases.map { Self.key(suitcase.id, $0) }
        })
    }
    switch place {
    case .suitcase(let id):
      let isSelected = id.flatMap { model.diagnosis($0) } != nil
      // The user can write a name now, so the window changes the view only in the background.
      if let unopened, !isSelected || !NSApp.isActive {
        place = unopened
      } else if !isSelected {
        // Without an ID, the window did not show a suitcase yet. It continues the first setup if the
        // user closed the window before its end.
        let isAlone = model.diagnoses.count == 1
        if isAlone, model.isSetUpByAgent || id == nil && setup == .agent {
          setup = .agent
          place = .waiting
        } else if isAlone, id == nil, setup == .user {
          guide()
        } else {
          // The first one can be a different one later, so the view must keep the one that it shows.
          // A later suitcase with the same ID must not open it.
          place = .suitcase(first?.id)
        }
      }
    case .addition(let id, let app):
      if let diagnosis = model.diagnosis(id) {
        // A different program can add the app while this view is open.
        if diagnosis.has(app) { place = .suitcase(id) }
      } else {
        place = .suitcase(first?.id)
      }
    case .allow(let label, let apps):
      if apps.contains(where: { model.isAdding($0, label: label) }) { return }
      if model.diagnosis(label: label) == nil { place = .suitcase(first?.id) }
    case .ready(let label, let apps):
      if apps.contains(where: { model.isAdding($0, label: label) }) { return }
      if let suitcase = model.diagnosis(label: label) {
        let new = unopened(in: suitcase)
        place = .ready(label, AgentApp.allCases.filter { apps.contains($0) || new.contains($0) })
      } else {
        place = unopened ?? .suitcase(first?.id)
      }
    case .waiting:
      if let unopened {
        place = unopened
      } else if model.diagnoses.count != 1 {
        // The agent registered only what the user already had.
        place = .suitcase(first?.id)
      }
    case .new: break
    }
  }

  /// Goes to a view, with the draft for it.
  private func start(_ new: Place) {
    markSeen()
    model.leaveAgentSetup()
    // Outside the steps, the background item starts without a question.
    if new == .new { model.asksForWatch = isGuided && model.addsWatch }
    switch new {
    case .new: draft = drafts[new] ?? .init(model, target: nil)
    case .addition(let id, let app):
      draft = drafts[new] ?? .init(model, target: model.diagnosis(id).map { ($0, app) })
    case .suitcase:
      isGuided = false
      setup = .none
      model.asksForWatch = false
    case .ready: model.asksForWatch = false
    case .allow, .waiting: break
    }
    place = new
  }

  private func show(_ new: Place) { withAnimation(.settle) { start(new) } }
}

/// An error takes the place of the line with the actions.
private struct Notice: View {
  let text: String
  let close: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Theme.attention.frame(height: 1)
      HStack(alignment: .top, spacing: Grid.margin) {
        // Only a report of many lines scrolls, so that the button is always in the window.
        ViewThatFits(in: .vertical) {
          message
          ScrollView { message }
        }
        Button("OK", action: close).buttonStyle(.mainKey).keyboardShortcut(.defaultAction)
          .background {
            Button("Close", action: close).keyboardShortcut(.cancelAction)
              .opacity(0).accessibilityHidden(true)
          }
      }
      .padding(.leading, Grid.inset)
      // The button covers the place of the one below it.
      .padding(.top, 11).padding(.bottom, Grid.margin)
    }
    .padding(.horizontal, Grid.margin)
    .frame(minHeight: Grid.foot, maxHeight: 320, alignment: .top)
    .wraps()
    .background(Theme.back)
    .accessibilityAddTraits(.isModal)
  }

  private var message: some View {
    Text(report: text).text(Theme.ink).textSelection(.enabled)
      .wraps()
      .padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
  }
}
