import SuitcaseKit
import SwiftUI

/// The suitcases as they look in the Dock. It is above each view, and a click selects a suitcase.
/// The user sees each change here first, in the form that it has on the Mac.
struct Dock: View {
  struct Group: Identifiable {
    let id: String
    let label: String
    var apps: [App]
    /// Something does not work, and the view below tells what.
    var isBroken = false
  }

  struct App: Identifiable {
    let app: AgentApp
    let icon: NSImage?
    var isOpen = false
    /// How far a new app is.
    var fill: IconFill?
    var isAdding: Bool { fill != nil && fill?.end == nil }
    var id: AgentApp { app }
  }

  /// The ID of a suitcase that the user makes now, until it is ready. No real suitcase has it.
  static let newID = ""

  let groups: [Group]
  /// The suitcase that the view below shows.
  var current: String?
  /// Nil during the first setup, which has its own order.
  var select: ((String) -> Void)?
  /// Nil if there is no place for a new suitcase now.
  var add: (() -> Void)?
  /// False while the tool still examines the apps. The place is already there, so that nothing
  /// moves.
  var canAdd = true
  @State private var pointed: String?

  var body: some View {
    // Many icons become smaller, as in the real Dock, and then use more lines.
    ViewThatFits(in: .horizontal) {
      line(side: 40, column: 96)
      // With less space, a short name gives its space to a longer one.
      line(side: 36, column: 84, isTight: true)
      line(side: 28, column: 84, isTight: true)
      line(side: 28, column: 72, isTight: true)
      line(side: 28, isTight: true)
      captioned(1, side: 24)
      captioned(2, side: 24)
      captioned(2, side: 20)
      lines(3, side: 20)
      ScrollView(.horizontal) { lines(3, side: 18) }.scrollIndicators(.never)
    }
    // Two groups of places must not be in the Dock at the same time, because they need more space.
    .animation(nil, value: groups.map(\.id)).animation(nil, value: add == nil)
    // As wide as the rows below it, also with one suitcase, so that its edges never move.
    .frame(maxWidth: .infinity).frame(height: Grid.dock - Grid.unit * 2)
    .background { plate }
    .frame(height: Grid.dock).padding(.horizontal, Grid.margin)
  }

  /// Only a picture, with the size of its icons.
  func picture(side: CGFloat) -> some View {
    line(side: side).padding(.vertical, 10).background { plate }.accessibilityHidden(true)
  }

  /// One line, with the name of each suitcase below its icons. A wide column shows more of it.
  private func line(side: CGFloat, column: CGFloat = 0, isTight: Bool = false) -> some View {
    let least = side * 2 + gap(side)
    let full = max(least, column)
    return HStack(alignment: .top, spacing: isTight ? 8 : side * 0.4) {
      ForEach(groups) { group in
        if group.id != groups.first?.id { rule(side) }
        // At least the width of two apps. A new suitcase does not use the length of its name.
        // Thus, nothing moves while the user writes a name or selects an app.
        let isNatural = isTight && group.id != Self.newID
        key(group, radius: 10, edge: 6) {
          VStack(spacing: 11) {
            icons(of: group, side: side)
            Text(group.label).text(color(group)).lineLimit(1)
          }
          .frame(width: isNatural ? max(least, min(full, width(group.label))) : full)
        }
      }
      if let add {
        rule(side)
        // The new suitcase takes exactly this place.
        addKey(add) {
          VStack(spacing: 11) {
            slot(side)
            // With one suitcase, this is what comes next.
            Text("Add").text(groups.count == 1 ? Theme.ink : Theme.inkSoft)
          }
          .frame(width: full)
        }
      }
    }
    .padding(.horizontal, 12)
  }

  /// Without space for all names. As in the real Dock, the pointer shows the name of its suitcase.
  private func captioned(_ count: Int, side: CGFloat) -> some View {
    let group = groups.first { $0.id == pointed } ?? groups.first { $0.id == current }
    return VStack(spacing: count > 1 ? 6 : 10) {
      lines(count, side: side)
      Text(group?.label ?? " ").text(Theme.ink).lineLimit(1)
        // A long name must not select a smaller size of the icons.
        .frame(maxWidth: 200).fixedSize()
    }
  }

  /// Without names.
  private func lines(_ count: Int, side: CGFloat) -> some View {
    let places = groups.count + (add == nil ? 0 : 1)
    let length = max(1, (places + count - 1) / count)
    let width = side * 2 + gap(side)
    return VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(stride(from: 0, to: places, by: length)), id: \.self) { start in
        HStack(spacing: 7) {
          ForEach(groups[min(start, groups.count)..<min(start + length, groups.count)]) { group in
            if group.id != groups[start].id { rule(side) }
            key(group, radius: 8, edge: 4) {
              icons(of: group, side: side).frame(width: width, alignment: .leading)
            }
            .overlay(alignment: .topTrailing) {
              // The name is not there to show it.
              if group.isBroken {
                Circle().fill(Theme.attention).frame(width: 6, height: 6).offset(x: 3, y: -3)
              }
            }
          }
          if let add, start + length >= places {
            if start < groups.count { rule(side) }
            addKey(add) { slot(side).frame(width: width, alignment: .leading) }
          }
        }
      }
    }
    .padding(.horizontal, 12)
  }

  private func key<Label: View>(
    _ group: Group, radius: CGFloat, edge: CGFloat, @ViewBuilder label: () -> Label
  ) -> some View {
    let isAdding = group.apps.contains(where: \.isAdding) && group.apps.allSatisfy(\.isAdding)
    return Button {
      select?(group.id)
    } label: {
      label()
    }
    .buttonStyle(PlaceStyle(isCurrent: group.id == current, radius: radius, edge: edge))
    .disabled(select == nil || isAdding || group.id == Self.newID)
    .help(group.label)
    .onHover { pointed = $0 ? group.id : pointed == group.id ? nil : pointed }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(group.label)
    .accessibilityValue(
      isAdding
        ? "Adding" : group.isBroken ? "Has a problem" : group.isOpen ? "Open" : "Closed"
    )
    .accessibilityAddTraits(group.id == current ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction { select?(group.id) }
  }

  private func addKey<Label: View>(
    _ add: @escaping () -> Void, @ViewBuilder label: () -> Label
  ) -> some View {
    Button(action: add, label: label)
      .buttonStyle(PlaceStyle(isCurrent: false, radius: 10, edge: 6)).keyboardShortcut("n")
      .disabled(!canAdd).help("Add a suitcase").accessibilityLabel("Add a suitcase")
  }

  /// An empty place for an icon.
  private func slot(_ side: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: side * 0.23, style: .continuous)
      .fill(Theme.ink.opacity(0.08))
      .overlay {
        Image(systemName: "plus").font(.system(size: side * 0.4, weight: .medium))
          .foregroundStyle(groups.count == 1 ? Theme.ink : Theme.inkSoft)
      }
      .frame(width: side, height: side)
  }

  private func icons(of group: Group, side: CGFloat) -> some View {
    HStack(spacing: gap(side)) {
      ForEach(group.apps) { app in
        AppIcon(icon: app.icon, side: side, fill: app.fill).openDot(app.isOpen)
      }
    }
    // A new suitcase without an app keeps an empty place.
    .frame(minWidth: side, minHeight: side)
  }

  private func color(_ group: Group) -> Color {
    group.isBroken ? Theme.attention : group.id == current ? Theme.ink : Theme.inkSoft
  }

  private func width(_ name: String) -> CGFloat {
    (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
      .width.rounded(.up) + 1
  }

  private func gap(_ side: CGFloat) -> CGFloat { side > 24 ? 8 : side > 20 ? 6 : 4 }

  private func rule(_ height: CGFloat) -> some View {
    Theme.ink.opacity(0.14).frame(width: 1, height: height)
  }

  private var plate: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    // A thin edge, as the Dock of macOS has.
    return shape.fill(Theme.plate).overlay { shape.strokeBorder(Theme.ink.opacity(0.06)) }
  }
}

extension Dock.Group {
  var isOpen: Bool { apps.contains(where: \.isOpen) }
}

/// The place of one suitcase in the Dock. A plate marks the one that the view shows.
private struct PlaceStyle: ButtonStyle {
  let isCurrent: Bool
  let radius: CGFloat
  /// How far the plate goes past the icons.
  let edge: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    Place(style: self, configuration: configuration)
  }

  private struct Place: View {
    let style: PlaceStyle
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isOver = false

    var body: some View {
      configuration.label
        .background {
          RoundedRectangle(cornerRadius: style.radius, style: .continuous).fill(Theme.selection)
            .opacity(style.isCurrent || configuration.isPressed ? 1 : isOver && isEnabled ? 0.5 : 0)
            .padding(-style.edge)
        }
        .contentShape(Rectangle().inset(by: -style.edge))
        .onHover { isOver = $0 }
        .animation(.press, value: isOver).animation(.press, value: style.isCurrent)
    }
  }
}

extension Model {
  /// The suitcases as the Dock shows them, also the ones that are not ready yet.
  var dock: [Dock.Group] {
    let unexamined = unexamined.map { suitcase in
      Dock.Group(
        id: suitcase.id, label: suitcase.label,
        apps: AgentApp.allCases.filter { suitcase[$0] != nil }.map { .init(app: $0, icon: nil) })
    }
    let known = diagnoses.map { diagnosis in
      Dock.Group(
        id: diagnosis.id, label: diagnosis.label,
        apps: AgentApp.allCases.compactMap { app in
          if let state = diagnosis.apps.first(where: { $0.app == app }) {
            return .init(
              app: app, icon: dockIcon(diagnosis.id, app), isOpen: state.isOpen,
              fill: fill(app, of: diagnosis))
          }
          let addition = additions.first { $0.id == diagnosis.id && $0.designs[app] != nil }
          return addition.map { added(app, $0) }
        },
        isBroken: diagnosis.isBroken)
    }
    let new = newSuitcases.map { addition in
      Dock.Group(
        id: Dock.newID, label: addition.label,
        apps: AgentApp.allCases.filter { addition.designs[$0] != nil }.map { added($0, addition) })
    }
    return unexamined + known + new
  }

  private func added(_ app: AgentApp, _ addition: Addition) -> Dock.App {
    .init(
      app: app, icon: addition.designs[app].flatMap { sample(of: $0, app) }, fill: addition.fill)
  }

  /// An original app keeps its icon in the Dock, also if its launcher has a different one.
  private func dockIcon(_ id: String, _ app: AgentApp) -> NSImage? {
    fixedIcons[id]?[app] ?? icons[id]?[app]
  }
}
