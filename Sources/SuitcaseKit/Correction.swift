/// Quits an app copy that shows the wrong data, then opens its launcher.
///
/// It never forces the copy to quit, because the copy can already hold work.
@MainActor struct Correction {
  /// The checks occur four times each second, for two minutes.
  static let checks = 480
  static let checksPerRequest = 4
  static let requestsAfterStart = 10

  let hasEnded: () -> Bool
  let isStarted: () -> Bool
  let requestQuit: () -> Void
  let openLauncher: () async throws -> Void
  /// Waits until the next check.
  let wait: () async -> Void

  /// Returns false if the copy stays open. Then the launcher does not open.
  func run() async throws -> Bool {
    guard await quit() else { return false }
    try await openLauncher()
    return true
  }

  /// An app that still starts can ignore a request, so only the requests after its start count. Then
  /// the app can show a question, and the user gets the rest of the time to answer.
  private func quit() async -> Bool {
    var requests = 0
    for check in 0..<Self.checks {
      if hasEnded() { return true }
      if check % Self.checksPerRequest == 0, requests < Self.requestsAfterStart {
        requestQuit()
        if isStarted() { requests += 1 }
      }
      await wait()
    }
    return hasEnded()
  }
}
