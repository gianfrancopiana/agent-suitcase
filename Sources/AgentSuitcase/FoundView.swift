import SuitcaseKit
import SwiftUI

/// The first view, before the tool knows an app. An agent or the user can do the setup, and the two
/// ways look the same.
struct StartView: View {
  let model: Model
  /// The user copied the prompt, so an agent does the setup.
  let copied: () -> Void
  @State private var isCopied = false

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: Grid.margin) {
        Dock(groups: example).picture(side: 44)
        VStack(spacing: Grid.unit) {
          Text("Use work and personal accounts at the same time")
            .font(.headline).foregroundStyle(Theme.ink)
          VStack(spacing: 2) {
            Text("Each suitcase is one account, with its own apps, login, and chats.").text()
            Text("The apps that you use now stay as they are.").text()
          }
        }
      }
      .frame(maxHeight: .infinity)
      Card {
        OfferRow(
          name: isCopied ? "Now paste it into Claude Code or Codex" : "Let your agent set it up",
          text: isCopied
            ? "Your new apps show up in this window."
            : "Paste one prompt into Claude Code or Codex."
        ) {
          PromptKey(name: isCopied ? "Copy again" : "Copy prompt") {
            isCopied = true
            copied()
          }
        }
        OfferRow(
          name: "Set it up here",
          // The result of a search takes the place of this line, so that nothing moves.
          text: searchText,
          color: model.foundNothing ? Theme.attention : Theme.inkSoft
        ) {
          Button(action: model.findInstances) {
            Text(model.isFinding ? "Looking" : "Start").frame(width: Grid.action)
          }
          .buttonStyle(.key).disabled(model.isFinding)
          .keyboardShortcut(model.error == nil ? .defaultAction : nil)
        }
      }
    }
    .padding(.top, Grid.head).padding([.horizontal, .bottom], Grid.margin).background(Theme.back)
  }

  private var searchText: String {
    if !model.foundNothing { return "It takes four steps." }
    if model.hasOldChatGPT { return "Open Claude, or install the ChatGPT app with Codex." }
    return "No app found. Open Claude or ChatGPT first."
  }

  /// The Dock as it can look after the setup.
  private var example: [Dock.Group] {
    [("Personal", IconDesign.original), ("Work", .second)].map { name, design in
      Dock.Group(
        id: name, label: name,
        apps: AgentApp.allCases.map { .init(app: $0, icon: model.sample(of: design, $0)) })
    }
  }
}

/// Shows the apps that the search found, before the tool registers them.
struct FoundView: View {
  let adoption: Adoption
  let model: Model
  let done: () -> Void
  @State private var name = "Personal"
  @FocusState private var isNaming: Bool
  @State private var isSaving = false
  @State private var installsSkill = true
  @State private var details: Suitcase?
  @State private var icons: [String: [AgentApp: NSImage]] = [:]

  var body: some View {
    Stage(title: title, dock: Dock(groups: dock, current: details?.id)) {
      ZStack { page }
    }
  }

  private var title: Text {
    if let details { return Text(details.label) }
    return isFirst ? Step.first.title : Text("Found on this Mac")
  }

  private var dock: [Dock.Group] {
    found.map { suitcase in
      Dock.Group(
        id: suitcase.id,
        // The search calls the only suitcase "Default".
        label: isFirst ? (newName.isEmpty ? "New" : newName) : suitcase.label,
        apps: AgentApp.allCases.filter { suitcase[$0] != nil }.map {
          .init(app: $0, icon: icons[suitcase.id]?[$0])
        })
    }
  }

  @ViewBuilder private var page: some View {
    if let details {
      FoundDetails(
        suitcase: details, assumed: assumed(details), owners: owners, place: model.placeChatGPT
      ) {
        self.details = nil
      }
      .transition(.opacity)
    } else {
      list.transition(.opacity)
    }
  }

  /// The user has one account. The search only calls it "Default", so the user gives it a name.
  private var isFirst: Bool {
    adoption.known.isEmpty && adoption.added.count == 1 && adoption.added[0].claude?.launcher == nil
  }
  private var newName: String { name.trimmingCharacters(in: .whitespaces) }
  private var names: [String: String] {
    isFirst && !newName.isEmpty ? [adoption.added[0].id: newName] : [:]
  }

  private func assumed(_ suitcase: Suitcase) -> [FoundInstance.Detail] {
    // With one suitcase, there is no other place for the ChatGPT app.
    adoption.assumed[suitcase.id, default: []].filter { $0 != .chatgpt || owners.count > 1 }
  }

  /// The suitcases that can hold the original ChatGPT app.
  private var owners: [Suitcase] {
    adoption.registry.suitcases.filter { $0.chatgpt == nil || $0.chatgpt?.isDefault == true }
  }
  private var found: [Suitcase] { adoption.added + adoption.gained }

  /// Where these apps come from, and why there is no choice of an icon.
  private var hint: String? {
    guard isFirst else {
      return model.addsWatch && found.contains { !$0.isDefault } ? watchHint : nil
    }
    let apps = adoption.added[0].instances.map(\.kind.name)
    return apps.count == 1
      ? "This is the \(apps[0]) app that you already use. It keeps its icon, login, and chats."
      : "These are the \(apps.joined(separator: " and ")) apps that you already use. "
        + "They keep their icons, logins, and chats."
  }

  private var watchHint: String {
    "This adds a background item, so that each app opens with the right account."
  }

  private var list: some View {
    Page(hint: hint) {
      if isFirst { NameRow(label: $name, isFocused: $isNaming) }
      ForEach(found.filter { !assumed($0).isEmpty }, id: \.id) { suitcase in
        OfferRow(
          name: isFirst ? "Is this your account?" : "Is this \(suitcase.label)?",
          text: "The search was not sure about one app."
        ) {
          Button("Check") { withAnimation(.settle) { details = suitcase } }.buttonStyle(.key)
        }
      }
      // The first setup has only one question here.
      if model.canInstallSkill, !isFirst {
        let name = "Let your agents manage suitcases"
        OfferRow(name: name, text: "Adds a skill to Claude Code and Codex.") {
          Toggle(name, isOn: $installsSkill).toggleStyle(SwitchStyle())
        }
      }
    } foot: {
      BackKey("Back") { model.found = nil }
      Spacer(minLength: 0)
      Button(isFirst ? "Continue" : found.count == 1 ? "Add it" : "Add \(found.count) suitcases") {
        isSaving = true
        Task {
          await model.adopt(
            adoption, names: names,
            installsSkill: installsSkill && model.canInstallSkill && !isFirst)
          done()
        }
      }
      .buttonStyle(.mainKey).keyboardShortcut(model.error == nil ? .defaultAction : nil)
    }
    .disabled(isSaving)
    .task {
      // macOS gives the focus only to a field that is already in the window.
      try? await Task.sleep(for: .milliseconds(50))
      isNaming = isFirst
    }
    // The user can move an app to a different suitcase.
    .task(id: found) {
      icons = await Task.detached { [found] in found.icons }.value
    }
  }
}

private struct FoundDetails: View {
  let suitcase: Suitcase
  let assumed: [FoundInstance.Detail]
  let owners: [Suitcase]
  let place: (String) -> Void
  let back: () -> Void

  var body: some View {
    Page {
      ForEach(suitcase.instances, id: \.kind) { instance in
        SettingRow(instance.kind.name) {
          VStack(alignment: .leading, spacing: Grid.unit) {
            path("App", instance.app, isAssumed: isAssumed(.app, instance))
            // The search can connect a launcher to the default app, and the user must check it.
            if !instance.isDefault || instance.launcher != nil {
              path("Launcher", instance.launcher, isAssumed: isAssumed(.launcher, instance))
            }
            path("Data", instance.desktopData)
            path("Memory", instance.codeData)
          }
          .padding(.vertical, Grid.unit * 2)
        }
      }
    } foot: {
      BackKey("Back") { withAnimation(.settle) { back() } }
      VStack(alignment: .leading, spacing: 2) {
        if assumed.contains(.app) || assumed.contains(.launcher) {
          Text("Check the red line. The search was not sure about it.").text(Theme.ink)
        }
        if assumed.contains(.chatgpt) {
          Text("Which account do you use in this ChatGPT app?").text(Theme.ink)
        }
      }
      Spacer(minLength: 0)
      if assumed.contains(.chatgpt) {
        Menu("Choose") {
          ForEach(owners, id: \.id) { owner in
            Button(owner.label) {
              place(owner.id)
              withAnimation(.settle) { back() }
            }
          }
        }
        .menuStyle(.button).buttonStyle(.key).menuIndicator(.hidden).fixedSize()
      }
    }
  }

  private func isAssumed(_ detail: FoundInstance.Detail, _ instance: Instance) -> Bool {
    instance.kind == .claude && assumed.contains(detail)
  }

  private func path(_ title: String, _ path: String?, isAssumed: Bool = false) -> some View {
    let text = path.map(Locations.current().display) ?? "Not found"
    return HStack(spacing: Grid.unit) {
      Text(title).text().frame(width: 72, alignment: .leading)
      Text(text).text(isAssumed ? Theme.attention : path == nil ? Theme.inkSoft : Theme.ink)
        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
    }
    .help(text)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title): \(text)\(isAssumed ? ". Please check" : "")")
  }
}
