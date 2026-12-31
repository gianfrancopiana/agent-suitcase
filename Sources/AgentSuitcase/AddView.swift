import SuitcaseKit
import SwiftUI

/// Makes a new suitcase, or adds one app to a suitcase. The Dock above it shows the result.
struct AddView: View {
  let model: Model
  /// The suitcase that gets an app. Nil for a new suitcase.
  var target: Target?
  @Binding var draft: Draft
  /// True if this is a step of the first setup.
  var isGuided = false
  let close: () -> Void
  /// With the name, and the result of the addition.
  let added: (String, Task<Bool, Never>) -> Void

  typealias Target = (suitcase: Diagnosis, app: AgentApp)

  struct Draft {
    var label = ""
    var apps: Set<AgentApp> = [.claude]
    var designs: [AgentApp: IconDesign] = [:]
    var sharesSkills = false

    init() {}

    @MainActor init(_ model: Model, target: Target?) {
      // The second suitcase already has a name and the same apps as the first one, so that the user
      // can only agree.
      let only = target == nil && model.diagnoses.count == 1 ? model.diagnoses.first : nil
      let same = only?.apps.map(\.app).filter(model.isAvailable) ?? []
      if let target {
        apps = [target.app]
      } else if let only, !same.isEmpty {
        let name = only.label.lowercased() == "work" ? "Personal" : "Work"
        // This name would bring back the account that the user removed.
        if model.keptApps(name, id: nil).isEmpty { label = name }
        apps = Set(same)
      } else if !model.canAdd(.claude) {
        apps = [.chatgpt]
      }
      if only != nil {
        designs = [.claude: .second, .chatgpt: .second]
      } else {
        // A different icon for each suitcase, so that you can recognize them in the Dock.
        // The original app keeps its icon there, also if its launcher has a different one.
        let used = [.original] + model.diagnoses.compactMap { model.currentDesign($0.id, .claude) }
        let free = IconDesign.offered.map(\.design).first { !used.contains($0) }
        designs = [.claude: free ?? .dark(nil), .chatgpt: .dark(nil)]
      }
    }
  }

  /// The apps that only a name selected, not the user.
  @State private var suggested: Set<AgentApp> = []
  @FocusState private var isNaming: Bool

  private var name: String { draft.label.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    Page(hint: hint) {
      if let target {
        SettingRow {
          Text(target.app.name).name()
        } content: {
          choices(target.app)
        }
      } else {
        NameRow(prompt: "Such as Work", label: $draft.label, isFocused: $isNaming)
        ForEach(AgentApp.allCases, id: \.self) { app in
          SettingRow {
            Toggle(app.name, isOn: isPacked(app)).toggleStyle(CheckStyle())
              .disabled(!model.isAvailable(app) && !draft.apps.contains(app))
          } content: {
            if model.isAvailable(app) {
              choices(app)
            } else {
              Text(reason(app)).text()
              Spacer(minLength: Grid.unit)
              // The row of an app that is not installed turns on without a click.
              if !model.canAdd(app) {
                Button("Find it", action: model.findInstances).buttonStyle(.key)
                  .disabled(model.isFinding)
              }
            }
          }
        }
      }
      if hasSkillRow { skillRow }
    } foot: {
      BackKey(isGuided ? "Add it later" : "Cancel", action: close)
        .help(isGuided ? "Click Add in this window when you need another account." : "")
      if !kept.isEmpty {
        Text("Brings back its earlier data").text(Theme.ink)
      } else if model.addsWatch, hint == nil {
        Text("Also adds a background item for logins").text().lineLimit(1)
          .help("It sends each login to the right app.")
      }
      Spacer(minLength: 0)
      Button(
        target.map { "Add \($0.app.name)" } ?? (isGuided ? "Add account" : "Add suitcase"),
        action: finish
      )
        .buttonStyle(.mainKey)
        // An error has its own button, which takes Return.
        .keyboardShortcut(model.error == nil ? .defaultAction : nil)
        .disabled(target == nil && name.isEmpty || draft.apps.isEmpty)
    }
    // A removed suitcase returns with all its apps. A different name takes them away again.
    .onChange(of: returning) { _, returning in
      guard target == nil else { return }
      draft.apps.subtract(suggested.subtracting(returning))
      suggested.formIntersection(returning)
      suggested.formUnion(Set(returning).subtracting(draft.apps))
      draft.apps.formUnion(returning)
    }
    .task {
      // macOS gives the focus only to a field that is already in the window.
      try? await Task.sleep(for: .milliseconds(50))
      isNaming = target == nil
    }
  }

  /// Why the suitcase cannot get this app now.
  private func reason(_ app: AgentApp) -> String {
    if model.foundNothing, !model.canAdd(app) { return "Not found. Open Claude once first." }
    if app == .chatgpt, model.hasOldChatGPT { return "Needs the ChatGPT app with Codex" }
    return "Not on this Mac yet"
  }

  /// The apps that return with the data of a removed suitcase.
  private var kept: [AgentApp] { returning.filter(draft.apps.contains) }
  private var returning: [AgentApp] {
    model.keptApps(target?.suitcase.label ?? name, id: target?.suitcase.id).filter(model.canAdd)
  }

  /// The first setup has the space for a complete explanation.
  private var hint: String? { isGuided && model.addsWatch ? Self.watchHint : nil }
  static let watchHint =
    "This adds a background item, so that each app opens with the right account."

  private var hasSkillRow: Bool {
    // The first setup asks only what it must know.
    if isGuided, !kept.contains(.claude) { return false }
    let canHaveSkills = target.map { $0.app == .claude } ?? model.canAdd(.claude)
    return canHaveSkills && (model.hasSkills || kept.contains(.claude))
  }

  private var skillRow: some View {
    // Returned data already has its own choice, so there is no switch.
    let isKept = kept.contains(.claude)
    let source = model.defaultClaude ?? "Claude"
    let name =
      isKept ? "It comes back with the skills it had" : "Use the same Claude skills as \(source)"
    let isAvailable = draft.apps.contains(.claude)
    return Row {
      Text(name).name(isAvailable ? Theme.ink : Theme.inkSoft).wraps()
      Spacer(minLength: Grid.margin)
      Toggle(name, isOn: isAvailable ? $draft.sharesSkills : .constant(false))
        .toggleStyle(SwitchStyle()).disabled(isKept || !isAvailable)
        .opacity(isKept ? 0 : 1).accessibilityHidden(isKept)
    }
  }

  private func isPacked(_ app: AgentApp) -> Binding<Bool> {
    Binding {
      draft.apps.contains(app)
    } set: {
      suggested.remove(app)
      if $0 { draft.apps.insert(app) } else { draft.apps.remove(app) }
    }
  }

  private func choices(_ app: AgentApp) -> some View {
    IconChoices(
      app: app, samples: model.samples[app, default: []],
      selection: draft.apps.contains(app) ? draft.designs[app] : nil
    ) {
      draft.designs[app] = $0
      suggested.remove(app)
      draft.apps.insert(app)
    }
    // A click still selects the app and the icon.
    .opacity(draft.apps.contains(app) ? 1 : 0.4)
    .animation(.press, value: draft.apps.contains(app))
  }

  private func finish() {
    let (draft, label, id) = (draft, target?.suitcase.label ?? name, target?.suitcase.id)
    let apps = AgentApp.allCases.filter(draft.apps.contains).compactMap { app in
      draft.designs[app].map { (app, $0) }
    }
    added(label, model.add(label, to: id, apps: apps, sharesSkills: draft.sharesSkills))
  }
}
