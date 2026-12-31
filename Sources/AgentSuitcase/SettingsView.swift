import SuitcaseKit
import SwiftUI

/// The settings of one suitcase. Each change applies immediately.
struct SettingsView: View {
  let diagnosis: Diagnosis
  let model: Model
  let add: (AgentApp) -> Void

  @State private var label: String
  /// The name that the tool saves now.
  @State private var requested: String?
  /// The open apps that got a new icon here. The Dock shows it after the next start.
  @State private var changed: Set<AgentApp> = []
  @State private var question: Question?
  @FocusState private var isNaming: Bool

  /// The findings at the same time. The page must fit on a small screen.
  private static let most = 3

  private enum Question: Equatable {
    /// With the data folders of the suitcase when the user saw the question.
    case remove([String])
    case removing, isOpen
  }

  init(diagnosis: Diagnosis, model: Model, add: @escaping (AgentApp) -> Void) {
    self.diagnosis = diagnosis
    self.model = model
    self.add = add
    _label = State(initialValue: diagnosis.label)
  }

  var body: some View {
    Page(hint: hint) {
      NameRow(label: $label, isFocused: $isNaming).onSubmit { isNaming = false }
        .onExitCommand {
          label = requested ?? diagnosis.label
          isNaming = false
        }
      // A finding is the reason why the user is here, so it comes before the apps.
      ForEach(Array(diagnosis.visible.prefix(Self.most).enumerated()), id: \.offset) { _, finding in
        FindingRow(finding: finding, id: diagnosis.id, model: model)
      }
      ForEach(diagnosis.apps, id: \.app) { state in
        SettingRow {
          // The dot below the icon in the Dock shows the same, but only to the eye.
          Text(state.app.name).name().accessibilityValue(state.isOpen ? "Open" : "Closed")
        } content: {
          icons(state.app)
        }
      }
      ForEach(model.missingApps(diagnosis), id: \.self) { app in
        let isAdding = model.isAdding(app, to: diagnosis.id)
        SettingRow {
          Text(app.name).name(Theme.inkSoft)
        } content: {
          if isAdding { Text("Adding").text() }
          Spacer(minLength: Grid.unit)
          Button("Add") {
            rename()
            add(app)
          }
          .buttonStyle(.key).disabled(isAdding).accessibilityLabel("Add \(app.name)")
        }
      }
      tip
    } foot: {
      foot
    }
    .onChange(of: diagnosis.label) { old, new in
      // The user can already write a different name.
      if requested == nil, label == old { label = new }
    }
    .onChange(of: isNaming) { if !$1 { rename() } }
    // A click in the Dock leaves this view while the field still has the focus.
    .onDisappear { if model.diagnosis(diagnosis.id) != nil { rename() } }
    .onChange(of: AgentApp.allCases.filter(isOpen)) { changed.formIntersection($1) }
    .task {
      // macOS selects the first field of a view. The user is not always here for the name.
      isNaming = false
    }
  }

  private func isOpen(_ app: AgentApp) -> Bool {
    // A task keeps the earlier diagnosis of this view, so read the one of the model.
    model.isOpen(diagnosis.id, app)
  }

  /// Something about the Mac and not about this suitcase.
  @ViewBuilder private var tip: some View {
    if let new = model.newcomer {
      let apps = AgentApp.allCases.filter { app in
        (new.added + new.gained).contains { $0[app]?.isDefault == true }
          && !new.known.contains { $0[app]?.isDefault == true }
      }
      let names = apps.map(\.name).joined(separator: " and ")
      OfferRow(name: "\(names) is new on this Mac", text: "It is not in a suitcase yet.") {
        Button("Add it", action: model.findInstances).buttonStyle(.key).disabled(model.isFinding)
      }
    }
  }

  private func canChange(_ app: AgentApp) -> Bool {
    model.iconApps[diagnosis.id, default: []].contains(app)
  }

  private func keepsOriginalIcon(_ app: AgentApp) -> Bool {
    !canChange(app) && model.isOriginal(diagnosis.id, app)
  }

  private func icons(_ app: AgentApp) -> some View {
    // The row is the same in each suitcase, so it also shows what an added app can have.
    let isOriginal = keepsOriginalIcon(app)
    let reason =
      isOriginal ? "The original app keeps its icon" : "The icon of this app cannot change"
    return IconChoices(
      app: app, samples: model.samples[app, default: []],
      selection: isOriginal ? .original : model.currentDesign(diagnosis.id, app),
      current: model.icons[diagnosis.id]?[app],
      lock: canChange(app) ? nil : reason
    ) { icon in
      Task {
        let isChanged = await model.setIcon(diagnosis.id, icon, app: app)
        // The original app keeps its icon in the Dock.
        if isChanged, isOpen(app), model.hasCopy(diagnosis.id, app) { changed.insert(app) }
      }
    }
  }

  @ViewBuilder private var foot: some View {
    switch question {
    case nil:
      // A suitcase with an original app always stays.
      if !model.defaultIDs.contains(diagnosis.id) {
        Button("Remove suitcase") {
          question =
            diagnosis.isOpen ? .isOpen : .remove(model.dataFolders(diagnosis.id))
        }
        .buttonStyle(.quietKey)
      }
      Spacer(minLength: 0)
      if !diagnosis.oldLaunchers.isEmpty {
        Text("Needs an update").text(Theme.ink).lineLimit(1)
        Button("Update") { model.refreshLaunchers(diagnosis.id) }.buttonStyle(.key)
          .disabled(model.isChanging)
      } else if let app = AgentApp.allCases.first(where: changed.contains) {
        Text("Quit \(app.name) to see the new icon").text(Theme.ink).lineLimit(1)
      } else if model.isInDock(diagnosis.id) == false, !diagnosis.isBroken {
        Button("Add to Dock") { model.addToDock(diagnosis.id) }.buttonStyle(.key)
          .disabled(model.isChanging).help("The Dock restarts, which takes a second.")
      }
    case .isOpen:
      Text("Quit its apps first").text(Theme.ink)
      Spacer(minLength: 0)
      Button("OK") { question = nil }.buttonStyle(.key)
    case .remove, .removing:
      Text("Remove this suitcase? Its data stays on this Mac.").text(Theme.ink)
      Spacer(minLength: 0)
      // On the other side of the first button, so that a double click removes nothing.
      // Without the destructive role, because macOS then ignores a click in an inactive window.
      Button("Remove", action: remove).buttonStyle(.warningKey)
        .disabled(question == .removing)
      Button("Keep") { question = nil }.buttonStyle(.key).disabled(question == .removing)
    }
  }

  /// How many findings follow, or why the icons of this suitcase are off.
  private var hint: String? {
    let rest = diagnosis.visible.count - Self.most
    if rest > 0 { return "\(rest) more \(rest == 1 ? "follows" : "follow") when these are solved." }
    let locked = diagnosis.apps.map(\.app).filter(keepsOriginalIcon)
    if locked.isEmpty || model.newcomer != nil || !diagnosis.visible.isEmpty { return nil }
    let kept =
      locked.count == 1
      ? "The original \(locked[0].name) app keeps its icon." : "The original apps keep their icons."
    return kept + " Apps that you add can use any of these."
  }

  private func remove() {
    guard case .remove(let data) = question else { return }
    question = .removing
    Task {
      await model.remove(diagnosis.id, data: data)
      // The suitcase is still here only if the removal failed.
      question = nil
    }
  }

  private func rename() {
    let new = label.trimmingCharacters(in: .whitespaces)
    guard !new.isEmpty, new != requested ?? diagnosis.label else {
      label = requested ?? diagnosis.label
      return
    }
    requested = new
    label = new
    Task {
      let result = await model.rename(diagnosis.id, to: new)
      // The user can save or write a different name in the meantime.
      guard requested == new else { return }
      requested = nil
      if let result, label == new { label = result }
    }
  }
}

/// The place of the settings while the tool still examines the apps. It has the rows that are
/// already known, so that they do not move.
struct LoadingView: View {
  let suitcase: Dock.Group
  @FocusState private var isNaming: Bool

  var body: some View {
    Page {
      NameRow(label: .constant(suitcase.label), isFocused: $isNaming).disabled(true)
      ForEach(suitcase.apps) { app in
        SettingRow {
          Text(app.app.name).name()
        } content: {
          IconChoices(app: app.app, samples: [], selection: nil) { _ in }.disabled(true)
        }
      }
    } foot: {
    }
  }
}

/// A name that you can change. It is a normal macOS field, so that it always looks like one.
struct NameField: View {
  var prompt = "Name"
  @Binding var label: String
  var isFocused: FocusState<Bool>.Binding

  var body: some View {
    TextField("Name", text: $label, prompt: Text(verbatim: ""))
      .textFieldStyle(.roundedBorder).controlSize(.large).font(.text)
      .focused(isFocused)
      .overlay(alignment: .leading) {
        // macOS ignores the color of its own prompt, which is too weak.
        if label.isEmpty {
          Text(prompt).text().lineLimit(1).padding(.leading, 9)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      // It ends at the last icon of the rows below it.
      .frame(width: Grid.field)
      .accessibilityLabel("Name").accessibilityHint(label.isEmpty ? prompt : "")
  }
}

extension Diagnosis {
  /// The findings that the user can act on, with the most important one first.
  var visible: [Finding] {
    let useful = findings.filter {
      $0.level != .notice || $0.subject == Finding.launcher || SetupItem.named($0.subject) != nil
    }
    // Each app has a finding about the watch, but one button is for all of them.
    let rows = useful.filter(\.isWatch).prefix(1) + useful.filter { !$0.isWatch }
    let order: [Finding.Level] = [.problem, .decision, .notice]
    // One without a button can stay for a long time, and it must not hide one with a button.
    return order.flatMap { level in
      let rows = rows.filter { $0.level == level }
      return rows.filter(\.hasButton) + rows.filter { !$0.hasButton }
    }
  }

  /// If something does not work. A choice that the user can make is not an error.
  var isBroken: Bool {
    findings.contains { $0.level == .problem || $0.isWithoutLauncher }
  }

  /// If only the user can put this suitcase in order.
  var needsUser: Bool {
    !counts.isEmpty
      || findings.contains {
        $0.subject == Finding.launcher || $0.level == .notice && SetupItem.named($0.subject) != nil
      }
  }

  /// The apps with a launcher from a different version of this tool.
  var oldLaunchers: [AgentApp] {
    findings.filter { $0.subject == Finding.launcherProgram }.compactMap(\.app)
  }

  func has(_ app: AgentApp) -> Bool { apps.contains { $0.app == app } }
}

extension Finding {
  /// The tool knows no launcher. A launcher that disappeared is a problem with its own message.
  fileprivate var isWithoutLauncher: Bool { subject == Finding.launcher && level == .notice }
  fileprivate var isWatch: Bool { subject == WatchItem.subject }
  fileprivate var canShare: Bool { SetupItem.named(subject)?.canLink == true }
  fileprivate var hasButton: Bool {
    subject == SkillInstaller.subject || level == .decision || !repairs.isEmpty || isLostLauncher
      || isWatch
  }
}

private struct FindingRow: View {
  let finding: Finding
  let id: String
  let model: Model

  /// The name of a file keeps its letters.
  private var title: String {
    if finding.isWatch { return "Accounts" }
    if finding.isLostLauncher || finding.isWithoutLauncher, let app = finding.app {
      return app.name
    }
    return finding.title.contains(".")
      ? finding.title : finding.title.prefix(1).uppercased() + finding.title.dropFirst()
  }
  private var message: String {
    if finding.isLostLauncher { return "The app is missing." }
    if finding.isWatch {
      return "An app can open with the wrong account, because the background item is off."
    }
    return finding.isWithoutLauncher
      ? "You cannot open this app from the Dock or Spotlight." : finding.message.forWindow
  }

  var body: some View {
    SettingRow(
      title,
      color: finding.level == .problem || finding.isWithoutLauncher
        ? Theme.attention : Theme.inkSoft
    ) {
      // One button is next to its explanation, so that it is always visible. Two need a line.
      let layout =
        finding.canShare && finding.level == .decision
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: Grid.unit))
        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Grid.margin))
      layout {
        VStack(alignment: .leading, spacing: Grid.unit) {
          Text(report: message).text(Theme.ink)
          if !finding.hasButton, let advice = finding.advice?.forWindow { Text(report: advice).text() }
        }
        .wraps()
        .frame(maxWidth: .infinity, alignment: .leading)
        if finding.hasButton {
          HStack(spacing: Grid.unit * 2) { buttons }.buttonStyle(.key)
            .disabled(model.isChanging)
        }
      }
      .padding(.vertical, Grid.unit * 2)
    }
  }

  @ViewBuilder private var buttons: some View {
    if finding.subject == SkillInstaller.subject {
      Button("Update", action: model.updateSkill)
    } else if finding.isWatch {
      Button("Turn on") { model.startWatch() }
    } else if finding.isLostLauncher {
      Button("Repair") { model.refreshLaunchers(id) }
    } else if finding.level == .decision {
      if finding.canShare { Button("Share") { model.setRule(.shared, for: finding.subject, in: id) } }
      Button("Keep separate") { model.setRule(.separate, for: finding.subject, in: id) }
    }
    if !finding.repairs.isEmpty { Button("Repair") { model.repair(finding, in: id) } }
  }
}
