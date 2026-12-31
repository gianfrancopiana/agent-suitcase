import SuitcaseKit
import SwiftUI

/// The prompt that lets an agent do the complete setup. The command contains the instructions for
/// the agent, so the prompt tells only where it is and what the user must decide.
enum AgentPrompt {
  static var text: String {
    let path = Creator.program()?.path ?? "suitcase"
    let command = "'\(path.replacing("'", with: "'\\''"))'"
    return """
      Set up Agent Suitcase for me on this Mac. It runs separate Claude and ChatGPT apps side by \
      side. Each suitcase is one account, such as work or personal.

      The command is \(command). Use this full path each time.

      1. Run `\(command) skill print` and follow these instructions. If they differ from this \
      prompt, follow this prompt.
      2. Look at what I have now. If no suitcase is registered, run `adopt --dry-run`. The other \
      commands work only after `adopt`. If I already have two or more suitcases, do not use the \
      plan below. Tell me what I have, and ask me what I want to change.
      3. Show me one short plan, and ask me one time if it is correct. Do not ask about each detail. \
      Unless I told you something else, plan this, in this order:
         - Register the apps that I use now, and rename their suitcase to "Personal". If their \
      suitcase is already registered, keep its name.
         - Turn on the watch. It runs in the background, so that each app opens with the right \
      account.
         - Make a new suitcase "Work" with the same apps and blue icons. It shares nothing. If the \
      first suitcase has the name "Work", name the new one "Personal".
         - Run `skill install`, so that next time I can ask you without this prompt.
         Write in the plan that you think the apps that I use now have my personal account. I \
      correct you if one of them has my work account.
      4. My yes is for the complete plan, so do not ask again. Do it all, then run `doctor`.
      5. Tell me to go back to the Agent Suitcase window. It shows the new apps, and I open them \
      and sign in there.

      I sign in myself. Do not read or copy login tokens.
      """
  }

  static func copy() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

/// Copies the prompt, and tells for a moment that it did.
struct PromptKey: View {
  let name: String
  let copied: () -> Void
  @State private var copies = 0
  @State private var isCopied = false

  var body: some View {
    Button {
      AgentPrompt.copy()
      copies += 1
      copied()
    } label: {
      Text(isCopied ? "Copied" : name).frame(width: Grid.action)
    }
    .buttonStyle(.key)
    .task(id: copies) {
      guard copies > 0 else { return }
      isCopied = true
      try? await Task.sleep(for: .seconds(3))
      if !Task.isCancelled { isCopied = false }
    }
  }
}
