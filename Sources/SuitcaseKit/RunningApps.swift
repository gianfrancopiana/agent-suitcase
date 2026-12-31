import AppKit

extension AgentApp {
  /// The open instances of this app, with the command line of each one.
  func openApps() throws -> [(app: NSRunningApplication, command: String)] {
    try NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).compactMap { app in
      do {
        return try SystemProbe.commandLine(of: app.processIdentifier).map { (app, $0) }
      } catch {
        // An app can quit during the search. Then `ps` fails or returns nothing.
        if app.hasEnded { return nil }
        throw error
      }
    }
  }
}

extension NSRunningApplication {
  /// `isTerminated` changes only when the run loop of this program continues.
  var hasEnded: Bool { isTerminated || kill(processIdentifier, 0) != 0 && errno == ESRCH }

  /// Sends an event to this process only, because `NSWorkspace` can select another copy of the app.
  /// macOS asks for no permission to reopen an app or to open a link.
  func send(
    _ eventClass: some BinaryInteger, _ eventID: some BinaryInteger, link: URL? = nil,
    timeout: TimeInterval
  ) throws {
    let event = NSAppleEventDescriptor(
      eventClass: AEEventClass(eventClass), eventID: AEEventID(eventID),
      targetDescriptor: NSAppleEventDescriptor(processIdentifier: processIdentifier),
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
    )
    if let link {
      event.setParam(
        NSAppleEventDescriptor(string: link.absoluteString), forKeyword: AEKeyword(keyDirectObject))
    }
    _ = try event.sendEvent(options: [.noReply, .neverInteract], timeout: timeout)
  }
}
