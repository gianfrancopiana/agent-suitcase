import SwiftUI

@main
struct AgentSuitcaseApp: App {
  @NSApplicationDelegateAdaptor private var delegate: Delegate
  private let updates = Updates()

  var body: some Scene {
    Window("Agent Suitcase", id: "main") {
      ContentView(model: delegate.model)
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .commands {
      CommandGroup(replacing: .appInfo) {
        Button("About Agent Suitcase", action: showAbout)
      }
      CommandGroup(after: .appInfo) {
        if updates.isAvailable { UpdateItems(updates: updates) }
      }
      CommandGroup(after: .toolbar) {
        Button("Refresh") { delegate.model.refresh() }.keyboardShortcut("r")
      }
      CommandGroup(replacing: .help) {
        Button("Copy Prompt for Your Agent", action: AgentPrompt.copy)
        // The first setup offers this only through the agent.
        Button("Let Your Agents Manage Suitcases", action: delegate.model.updateSkill)
          .disabled(delegate.model.isChanging || delegate.model.isEmpty)
        Divider()
        Button("Report a Problem") { NSWorkspace.shared.open(Self.newReport) }
      }
    }
  }

  /// The form for a new report on GitHub, which everyone can read.
  private static var newReport: URL {
    let info = Bundle.main.infoDictionary
    let system = ProcessInfo.processInfo.operatingSystemVersion
    let text = """
      What happened?



      Everyone can read this report, so leave out private details.
      Agent Suitcase \(info?["CFBundleShortVersionString"] ?? "?"), \
      macOS \(system.majorVersion).\(system.minorVersion)
      """
    return URL(string: "https://github.com/gianfrancopiana/agent-suitcase/issues/new")!
      .appending(queryItems: [URLQueryItem(name: "body", value: text)])
  }

  private func showAbout() {
    let notice = "Unofficial. Anthropic and OpenAI do not make, support, or endorse this app."
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
      .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style,
    ]
    let credits = NSMutableAttributedString(string: notice + "\n\n", attributes: attributes)
    credits.append(
      NSAttributedString(
        string: "Report a Problem",
        attributes: attributes.merging([.link: Self.newReport]) { $1 }))
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
  }
}

@MainActor
private final class Delegate: NSObject, NSApplicationDelegate {
  let model = Model()

  /// A change must not stop in the middle.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // A name that the user still writes is saved when its field loses the focus.
    for window in sender.windows { window.makeFirstResponder(nil) }
    Task {
      try? await Task.sleep(for: .milliseconds(50))
      await model.finish()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}
