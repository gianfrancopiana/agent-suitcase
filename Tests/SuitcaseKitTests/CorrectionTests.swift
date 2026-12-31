import Testing

@testable import SuitcaseKit

@MainActor @Suite struct CorrectionTests {
  /// An app copy that ends at a request, or never.
  @MainActor private final class Copy {
    var startsAtCheck = 0
    var endsAtRequest: Int?
    /// The user answers the question of the app at this check.
    var endsAtCheck: Int?
    private(set) var check = 0
    private(set) var requests = 0
    private(set) var launches = 0
    private(set) var wasOpenAtLaunch = false

    private var isStarted: Bool { check >= startsAtCheck }
    private var hasEnded = false

    func correct(openLauncher: @escaping () throws -> Void = {}) async throws -> Bool {
      try await Correction(
        hasEnded: { self.hasEnded },
        isStarted: { self.isStarted },
        requestQuit: {
          self.requests += 1
          if self.isStarted, let end = self.endsAtRequest, self.requests >= end {
            self.hasEnded = true
          }
        },
        openLauncher: {
          self.launches += 1
          self.wasOpenAtLaunch = !self.hasEnded
          try openLauncher()
        },
        wait: {
          self.check += 1
          if self.check == self.endsAtCheck { self.hasEnded = true }
        }
      ).run()
    }
  }

  @Test func opensTheLauncherAfterTheCopyQuits() async throws {
    let copy = Copy()
    copy.endsAtRequest = 1
    #expect(try await copy.correct())
    #expect(copy.requests == 1)
    #expect(copy.launches == 1)
    #expect(!copy.wasOpenAtLaunch)
  }

  @Test func asksAgainIfTheCopyIgnoresTheFirstRequests() async throws {
    let copy = Copy()
    copy.endsAtRequest = 3
    #expect(try await copy.correct())
    #expect(copy.requests == 3)
    #expect(copy.launches == 1)
  }

  @Test func asksACopyThatStartsSlowly() async throws {
    let copy = Copy()
    // 30 seconds, for example when many apps open after a restart.
    copy.startsAtCheck = 120
    copy.endsAtRequest = 1
    #expect(try await copy.correct())
    #expect(copy.launches == 1)
  }

  @Test func leavesACopyOpenThatDoesNotQuit() async throws {
    let copy = Copy()
    #expect(try await !copy.correct())
    #expect(copy.requests == Correction.requestsAfterStart)
    #expect(copy.check == Correction.checks)
    #expect(copy.launches == 0)
  }

  @Test func waitsForTheAnswerOfTheUser() async throws {
    let copy = Copy()
    copy.endsAtCheck = 400
    #expect(try await copy.correct())
    #expect(copy.requests == Correction.requestsAfterStart)
    #expect(copy.launches == 1)
    #expect(!copy.wasOpenAtLaunch)
  }

  @Test func reportsALauncherThatDoesNotOpen() async throws {
    let copy = Copy()
    copy.endsAtRequest = 1
    await #expect(throws: Failure.self) {
      try await copy.correct { throw Failure("no") }
    }
    #expect(copy.launches == 1)
  }
}
