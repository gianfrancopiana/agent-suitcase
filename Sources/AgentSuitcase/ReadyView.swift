import SuitcaseKit
import SwiftUI

/// The steps of the first setup. The title bar shows them.
enum Step: Int {
  case first = 1, second, allow, ready

  var name: String {
    switch self {
    case .first: "Name the account you use now"
    case .second: "Add another account"
    case .allow: "Allow the background item"
    case .ready: "Open and sign in"
    }
  }

  var title: Text {
    Text("Step \(rawValue) of 4").foregroundStyle(Theme.inkSoft) + Text("   \(name)")
  }
}

/// What to do after the tool made an app. The rows are there while the tool still works, so that
/// they do not move when it is ready.
struct ReadyView: View {
  let label: String
  /// The new apps.
  let apps: [AgentApp]
  let model: Model
  let close: () -> Void

  private var diagnosis: Diagnosis? { model.diagnosis(label: label) }
  private var isReady: Bool { apps.contains(where: isMade) }

  private func isMade(_ app: AgentApp) -> Bool { diagnosis?.has(app) == true }

  private func open(_ app: AgentApp) {
    if let id = diagnosis?.id { model.open(id, app) }
  }

  /// The app to open now. It has the main button. After the last app, the button at the bottom
  /// has it.
  private var next: AgentApp? {
    apps.first { app in
      guard let state = diagnosis?.apps.first(where: { $0.app == app }) else {
        return model.isAdding(app, label: label)
      }
      return !state.isOpen
    }
  }

  var body: some View {
    Page(
      hint: "Your browser can suggest your other account, so check the email address there."
        + (apps.contains(.claude)
          ? " If your Mac asks which Claude app gets the login, select \(label)." : "")
    ) {
      ForEach(apps, id: \.self) { app in row(app) }
    } foot: {
      dock
      Spacer(minLength: 0)
      Button("Done", action: close).buttonStyle(next == nil ? .mainKey : .key)
        .keyboardShortcut(next == nil && model.error == nil ? .defaultAction : nil)
        .disabled(!isReady)
    }
    .onReturn(for: next.flatMap { model.error == nil && isMade($0) ? $0 : nil }, perform: open)
  }

  /// How to open the new apps the next time.
  @ViewBuilder private var dock: some View {
    if let id = diagnosis?.id, model.isInDock(id) == true {
      Result("In the Dock")
    } else {
      Button("Add to Dock") { if let id = diagnosis?.id { model.addToDock(id) } }
        .buttonStyle(.quietKey).disabled(!isReady || model.isChanging)
        .help("The Dock restarts, which takes a second.")
    }
  }

  private func row(_ app: AgentApp) -> some View {
    let state = diagnosis?.apps.first { $0.app == app }
    let isAdding = state == nil && model.isAdding(app, label: label)
    // The same as in the Dock above, also while the tool makes the app.
    let id = diagnosis?.id ?? Dock.newID
    let shown = model.dock.first { $0.id == id }?.apps.first { $0.app == app }
    return Row {
      AppIcon(icon: shown?.icon, side: Grid.icon, fill: shown?.fill)
        .openDot(state?.isOpen == true).padding(.trailing, 12)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text("\(app.name) \(label)").name().wraps()
        Text(
          isAdding
            ? "Making the app" : state == nil ? "Not added" : "Sign in with your \(label) account."
        ).text().wraps()
      }
      .padding(.vertical, Grid.unit)
      Spacer(minLength: Grid.margin)
      StepKey(
        name: "Open \(app.name)", done: state?.isOpen == true ? "Opened" : nil, isMain: app == next
      ) {
        open(app)
      }
      .disabled(state == nil)
    }
  }
}

/// A button for one step. All of them have the same width. The result takes the place of the
/// button.
private struct StepKey: View {
  let name: String
  /// The result. Nil until the step is done.
  var done: String?
  var isMain = false
  let action: () -> Void

  var body: some View {
    Button(action: action) { Text(name).frame(width: Grid.action) }
      .buttonStyle(isMain ? .mainKey : .key)
      .opacity(done == nil ? 1 : 0).allowsHitTesting(done == nil)
      .accessibilityHidden(done != nil)
      // At the same edge as the buttons.
      .overlay(alignment: .trailing) {
        if let done { Result(done) }
      }
      .animation(.settle, value: done)
  }
}

/// What a button did. It takes the place of the button.
private struct Result: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark").font(.symbol)
      Text(text)
    }
    .name(Theme.ink).fixedSize()
  }
}

/// The first setup by an agent, until it makes a new suitcase. The Dock above shows each change.
struct WaitingView: View {
  /// The user does the rest without the agent.
  let takeOver: () -> Void

  var body: some View {
    Page {
      OfferRow(name: "Waiting for your agent", text: "Your new apps show up here.") {
        Button("Set it up here", action: takeOver).buttonStyle(.key)
      }
    } foot: {
    }
  }
}
