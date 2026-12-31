import AppKit
import os

/// Quits each app copy that starts without its data flag, then opens its launcher. Also gives each
/// `claude://` link to the correct app.
/// `launchd` runs it in the background.
@MainActor public final class Watch {
  private let locations: Locations
  private let links: LinkReceiver
  private var observation: NSKeyValueObservation?
  private var seen: Set<pid_t> = []
  private var corrections: [URL: Date] = [:]
  private var linkTask: Task<Void, Never>?
  private let log = Logger(subsystem: "com.agentsuitcase", category: "watch")

  public init(locations: Locations = .current()) {
    self.locations = locations
    links = LinkReceiver(locations: locations)
  }

  /// True if the program runs from the app of the watch, and not as the `suitcase` command.
  public static var isHost: Bool { Bundle.main.bundleIdentifier == WatchItem.bundleID }

  /// macOS starts the program without arguments if a link arrives while the watch does not run.
  public func runForOneLink() -> Never {
    AccountVariables.clear()
    NSApplication.shared.delegate = links
    // `launchd` starts the real watch again. It must be the only one.
    Task {
      repeat { try? await Task.sleep(for: .seconds(60)) } while links.isBusy
      exit(0)
    }
    NSApp.run()
    exit(0)
  }

  public func run() -> Never {
    AccountVariables.clear()
    NSApplication.shared.delegate = links
    links.takeLinks()
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      guard app?.bundleIdentifier == AgentApp.claude.bundleID else { return }
      MainActor.assumeIsolated { self?.links.takeLinks() }
    }
    // This list changes before the app shows a window. The launch notification comes later.
    observation = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) {
      [weak self] _, _ in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.examine() } }
    }
    NSApp.run()
    exit(0)
  }

  private func examine() {
    let apps = AgentApp.allCases.flatMap {
      NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID)
    }
    seen.formIntersection(apps.map(\.processIdentifier))
    for app in apps where seen.insert(app.processIdentifier).inserted {
      Task { await examine(app) }
      if app.bundleIdentifier == AgentApp.claude.bundleID { keepLinks() }
    }
  }

  /// Claude takes the links at an unknown time during its start.
  private func keepLinks() {
    linkTask?.cancel()
    linkTask = Task {
      for _ in 0..<30 where !Task.isCancelled {
        links.takeLinks()
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  private func examine(_ app: NSRunningApplication) async {
    do {
      guard let command = try SystemProbe.commandLine(of: app.processIdentifier),
        let start = WrongStart(
          command: command, registry: try Registry.load(from: locations.registry),
          locations: locations)
      else { return }
      guard WrongStart.isRecent(app.launchDate) else {
        return log.notice("\(start.launcher.path, privacy: .public): the copy was already open.")
      }
      await correct(app, start)
    } catch {
      if !app.hasEnded { log.error("\(error, privacy: .public)") }
    }
  }

  private func correct(_ app: NSRunningApplication, _ start: WrongStart) async {
    // A launcher that also starts the copy without the flag must not cause an endless loop.
    if let last = corrections[start.launcher], -last.timeIntervalSinceNow < 60 {
      log.error("\(start.launcher.path, privacy: .public) did not select its data.")
      return reportWrongAccount(app, start)
    }
    corrections[start.launcher] = Date()
    let correction = Correction(
      hasEnded: { app.isTerminated },
      isStarted: { app.isFinishedLaunching },
      requestQuit: { app.terminate() },
      openLauncher: {
        self.corrections[start.launcher] = Date()
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        _ = try await NSWorkspace.shared.openApplication(
          at: start.launcher, configuration: options)
      },
      wait: { try? await Task.sleep(for: .milliseconds(250)) })
    do {
      guard try await correction.run() else {
        log.error("\(start.launcher.path, privacy: .public): the copy did not quit.")
        return reportWrongAccount(app, start)
      }
      log.notice("Corrected \(start.launcher.path, privacy: .public)")
    } catch {
      log.error("\(error, privacy: .public)")
      corrections[start.launcher] = nil
      // The copy is closed, so the user sees no app at all.
      links.report("\(start.name) could not open", error.localizedDescription)
    }
  }

  /// The copy stays open, and only the user can close it.
  private func reportWrongAccount(_ app: NSRunningApplication, _ start: WrongStart) {
    // The message ends the loop. The next start can thus get a correction immediately.
    corrections[start.launcher] = nil
    links.report(
      "\(start.name) opened with the wrong account",
      "Agent Suitcase could not correct this. Save your work, quit \(start.name), then open it again.",
      if: { !app.hasEnded })
  }
}
