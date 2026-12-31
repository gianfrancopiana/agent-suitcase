import SwiftUI

/// A view with the Dock above it. The Dock stays while the page below it changes.
struct Stage<Content: View>: View {
  /// It is in the title bar, as in other windows.
  var title = Text(verbatim: "")
  let dock: Dock
  @ViewBuilder let content: Content

  var body: some View {
    VStack(spacing: 0) {
      // Only text, because macOS takes the clicks in the title bar.
      title.name().frame(maxWidth: .infinity, minHeight: Grid.titleBar)
        .frame(height: Grid.head, alignment: .top)
      dock
      content
    }
    .background(Theme.back)
  }
}

/// A card of rows with a line between them, and one line below it. That line has the main action on
/// the right. On the left, it has the way back or a less important action. Settings are in rows.
struct Page<Rows: View, Foot: View>: View {
  /// Explains something in the card. It is directly below it.
  var hint: String?
  @ViewBuilder let rows: Rows
  @ViewBuilder let foot: Foot
  @State private var isReady = false

  var body: some View {
    VStack(spacing: 0) {
      // The window has the height of the card, so this scrolls only if the screen is too small.
      ScrollView {
        card.background {
          GeometryReader { Color.clear.preference(key: CardHeight.self, value: $0.size.height) }
        }
      }
      .scrollBounceBehavior(.basedOnSize).scrollIndicatorsFlash(onAppear: true)
      HStack(spacing: Grid.unit * 2) { foot }
        // The text on the left starts below the text in the card.
        .padding(.leading, Grid.inset)
        // The space below a button is the same as the space next to it.
        .frame(height: Grid.key).padding([.horizontal, .bottom], Grid.margin)
        .frame(height: Grid.foot, alignment: .bottom)
    }
    .background(Theme.back)
    // The second click of a double click belongs to the view before this one.
    .allowsHitTesting(isReady)
    .task {
      // The interval of macOS is much longer, and the view would then ignore a normal click.
      try? await Task.sleep(for: .milliseconds(250))
      isReady = true
    }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 10) {
      Card { rows }
      if let hint {
        Text(hint).text().wraps()
          .padding(.horizontal, Grid.inset)
      }
    }
    .padding(.horizontal, Grid.margin).padding(.top, Grid.unit)
    .padding(.bottom, hint == nil ? 0 : Grid.unit)
  }
}

/// The height of the card in the current page, with its hint. During a transition, the higher one.
struct CardHeight: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

/// The plate below a group of rows.
struct Card<Rows: View>: View {
  @ViewBuilder let rows: Rows

  var body: some View {
    VStack(spacing: 0) { rows }.padding(.horizontal, Grid.inset)
      // The first row has no line, because the edge of the card is already there.
      .padding(.top, -1)
      .background(Theme.card)
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// A row that starts with a line.
struct Row<Content: View>: View {
  var alignment = VerticalAlignment.center
  @ViewBuilder let content: Content

  var body: some View {
    HStack(alignment: alignment, spacing: 0) { content }
      .frame(maxWidth: .infinity, minHeight: Grid.row - 1, alignment: .leading)
      .padding(.top, 1)
      .overlay(alignment: .top) { Theme.rule.frame(height: 1) }
  }
}

/// A row with its name on the left.
struct SettingRow<Label: View, Content: View>: View {
  var alignment = VerticalAlignment.center
  @ViewBuilder let label: Label
  @ViewBuilder let content: Content

  var body: some View {
    Row(alignment: alignment) {
      label.frame(width: Grid.label, alignment: .leading)
      content
    }
  }
}

extension SettingRow where Label == AnyView {
  /// The name is on the same line as the first line of the content.
  init(_ name: String, color: Color = Theme.inkSoft, @ViewBuilder content: () -> Content) {
    self.init(
      alignment: .firstTextBaseline, label: { AnyView(Text(name).text(color)) }, content: content)
  }
}

/// A row with one action and its explanation.
struct OfferRow<Action: View>: View {
  let name: String
  let text: String
  var color = Theme.inkSoft
  @ViewBuilder let action: Action

  var body: some View {
    Row {
      VStack(alignment: .leading, spacing: 2) {
        Text(name).name()
        Text(text).text(color).wraps()
      }
      // A text with two lines must not touch the lines of the row.
      .padding(.vertical, Grid.unit)
      Spacer(minLength: Grid.margin)
      action
    }
  }
}

extension EnvironmentValues {
  /// An error is visible, and it takes Return and Escape.
  @Entry var hasNotice = false
}

extension View {
  /// What Return does if the main button is in a row. macOS ignores the shortcut of a button in a
  /// scroll view until the first click there, so this one is outside it. It also keeps its first
  /// action, so each target gets a new button.
  func onReturn<Target: Hashable>(
    for target: Target?, perform action: @escaping (Target) -> Void
  ) -> some View {
    background {
      if let target {
        Button("") { action(target) }.keyboardShortcut(.defaultAction).id(target)
          .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
      }
    }
  }
}

/// The way out of a view, on the left below the rows.
struct BackKey: View {
  let name: String
  let action: () -> Void
  @Environment(\.hasNotice) private var hasNotice

  init(_ name: String, action: @escaping () -> Void) {
    self.name = name
    self.action = action
  }

  var body: some View {
    Button(name, action: action).buttonStyle(.quietKey)
      .keyboardShortcut(hasNotice ? nil : .cancelAction)
  }
}

/// The row with the name of a suitcase.
struct NameRow: View {
  var prompt = "Name"
  @Binding var label: String
  var isFocused: FocusState<Bool>.Binding

  var body: some View {
    SettingRow {
      Text("Name").name()
    } content: {
      NameField(prompt: prompt, label: $label, isFocused: isFocused)
    }
  }
}
