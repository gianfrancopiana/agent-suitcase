import ArgumentParser
import Foundation
import SuitcaseKit

struct DryRun: ParsableArguments {
  @Flag(name: [.customShort("n"), .customLong("dry-run")], help: "Show the changes and make none.")
  var isOn = false

  func report(_ changes: [String]) {
    print(changes.isEmpty ? "Nothing to change." : changes.joined(separator: "\n"))
    if isOn { note("Dry run. Nothing changed.") }
  }
}

extension AgentApp: ExpressibleByArgument {}

struct Open: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Open a suitcase, or show it if it is already open.",
    discussion: """
      EXAMPLES
        suitcase open personal            Open all apps of the suitcase.
        suitcase open personal chatgpt    Open only ChatGPT.
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @Argument(help: "Open only this app.")
  var app: AgentApp?

  func run() throws {
    try Editor(locations: .current()).open(suitcase, app: app)
  }
}

struct Rename: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Change the label of a suitcase and the names of its launchers.",
    discussion: """
      The ID, the logins, and the data folders stay as they are. If a launcher is in the Dock, \
      add it to the Dock again.

      EXAMPLE
        suitcase rename personal "Home"
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @Argument(help: "The new label.")
  var label: String

  @OptionGroup var dryRun: DryRun

  func run() throws {
    dryRun.report(
      try Editor(locations: .current()).rename(suitcase, to: label, dryRun: dryRun.isOn))
  }
}

/// The options that `add` and `icon` use to make an icon from the original logo.
struct LogoOptions: ParsableArguments {
  @Option(
    help: ArgumentHelp(
      "Color the icon and keep the original logo.",
      discussion:
        "Use \(IconColor.palette.map(\.name).joined(separator: ", ")), or a hex value such as \"#7C3AED\"."
    ),
    completion: .list(IconColor.palette.map(\.name)),
    transform: {
      guard let color = IconColor($0) else {
        throw ValidationError("Use a color name or a hex value such as \"#7C3AED\".")
      }
      return color
    })
  var color: IconColor?

  @Flag(help: "Make the background black. With --color, the logo gets the color.")
  var dark = false

  var design: IconDesign? { dark ? .dark(color) : color.map(IconDesign.color) }
}

struct Icon: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Change the icon of a suitcase.",
    discussion: """
      Use a picture, a color, or --dark. A color goes behind the original logo of the app. With --dark, the \
      background is black and the logo has the color. A photo gets the shape of a macOS icon. The command changes the \
      launcher and the app copy of each app in the suitcase. It never changes the original app. An open app shows \
      the new icon after you quit it and open it again.

      EXAMPLES
        suitcase icon work --color blue
        suitcase icon work --color "#7C3AED"
        suitcase icon work --dark
        suitcase icon work --dark --color green
        suitcase icon work ~/Pictures/me.png
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @Argument(help: "The path of a picture.", completion: .file())
  var picture: String?

  @OptionGroup var logo: LogoOptions

  @Option(help: "Change only this app.")
  var app: AgentApp?

  @OptionGroup var dryRun: DryRun

  func validate() throws {
    if (picture == nil) == (logo.design == nil) {
      throw ValidationError("Give a picture, or use --color or --dark. Do not use both.")
    }
  }

  func run() throws {
    let locations = Locations.current()
    let icon =
      try logo.design
      ?? .picture(IconImage(contentsOf: URL(filePath: picture ?? "")))
    dryRun.report(
      try Editor(locations: locations).setIcon(icon, of: suitcase, app: app, dryRun: dryRun.isOn))
  }
}

struct Remove: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Remove a suitcase or one of its apps, and keep the data.",
    discussion: """
      The command moves the launcher and the app copy to the Trash. It keeps the login, chats, and \
      memory, unless you add --delete-data. The login of Claude Code normally stays in the macOS Keychain. \
      The command does not remove an open suitcase.

      EXAMPLES
        suitcase remove work --dry-run
        suitcase remove work
        suitcase remove work --app chatgpt
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @Option(help: "Remove only this app from the suitcase.")
  var app: AgentApp?

  @Flag(help: "Also move the chats, memory, settings, and the login of the app to the Trash.")
  var deleteData = false

  @Flag(name: .shortAndLong, help: "Remove without a question.")
  var yes = false

  @Flag(help: "Never ask a question. Without --yes or --dry-run, the command stops.")
  var noInput = false

  @OptionGroup var dryRun: DryRun

  func run() throws {
    let editor = Editor(locations: .current())
    let changes = try editor.remove(suitcase, app: app, deleteData: deleteData, dryRun: true)
    dryRun.report(changes)
    if dryRun.isOn { return }
    if !yes { try confirm("Make these changes?", noInput: noInput) }
    _ = try editor.remove(suitcase, app: app, deleteData: deleteData, agreed: changes)
    note("Done.")
    let watch = WatchItem(locations: .current())
    if watch.isUnused {
      _ = try watch.turnOff()
    }
  }
}

struct Forget: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Undo `adopt` for one suitcase.",
    discussion: """
      The command takes the suitcase out of the registry. It does not change an app, a launcher, a \
      login, or data, so `suitcase adopt` can find the suitcase again. For a suitcase that you made \
      with `suitcase add`, use `suitcase remove`.

      EXAMPLES
        suitcase forget personal --dry-run
        suitcase forget personal
      """)

  @Argument(help: "The ID or label of the suitcase.")
  var suitcase: String

  @OptionGroup var dryRun: DryRun

  func run() throws {
    let locations = Locations.current()
    dryRun.report(try Editor(locations: locations).forget(suitcase, dryRun: dryRun.isOn))
    let watch = WatchItem(locations: locations)
    if !dryRun.isOn, watch.isUnused { _ = try watch.turnOff() }
  }
}
