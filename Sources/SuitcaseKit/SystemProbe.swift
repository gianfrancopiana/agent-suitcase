import CryptoKit
import Foundation
import Security

/// The facts that come from macOS and not from files. Tests replace them.
public struct SystemProbe: Sendable {
  /// The command line of each running process.
  public var commandLines: @Sendable () throws -> [String]
  /// True if the maker of the app signed it.
  public var isSigned: @Sendable (URL, AgentApp) -> Bool
  /// True if the Keychain holds a login of Claude Code for this folder. Never reads the login.
  public var hasLogin: @Sendable (URL) throws -> Bool
  /// The paths of the files that Codex has open in the terminal or in an app.
  public var codexFiles: @Sendable () throws -> [String]

  public init(
    commandLines: @escaping @Sendable () throws -> [String],
    isSigned: @escaping @Sendable (URL, AgentApp) -> Bool,
    hasLogin: @escaping @Sendable (URL) throws -> Bool = { _ in false },
    codexFiles: @escaping @Sendable () throws -> [String] = { [] }
  ) {
    self.hasLogin = hasLogin
    self.codexFiles = codexFiles
    self.commandLines = commandLines
    self.isSigned = isSigned
  }

  /// Returns nil if the process has no command line.
  static func commandLine(of process: pid_t) throws -> String? {
    try ps("-p", String(process)).first
  }

  private static func ps(_ selection: String...) throws -> [String] {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/ps")
    process.arguments = selection + ["-ww", "-o", "args="]
    // Finder gives an app no language. Then `ps` replaces letters such as `é`.
    process.environment = ["LC_ALL": "en_US.UTF-8"]
    let output = try process.runToEnd()
    guard process.terminationStatus == 0 else { throw hasNoProcesses }
    return String(decoding: output, as: UTF8.self).split(separator: "\n").map(String.init)
  }

  /// The command line of each app that the user has open, without `ps`. It takes a few milliseconds.
  static func openApps() throws -> [String] {
    // More processes can start after the first call.
    let count = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0) + 256
    var list = [pid_t](repeating: 0, count: Int(count))
    let size = proc_listpids(
      UInt32(PROC_UID_ONLY), getuid(), &list, Int32(list.count * MemoryLayout<pid_t>.stride))
    guard size > 0 else { throw hasNoProcesses }
    var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    return list.prefix(Int(size) / MemoryLayout<pid_t>.stride).compactMap { process in
      let length = Int(proc_pidpath(process, &path, UInt32(path.count)))
      guard length > 0,
        String(decoding: path[..<length], as: UTF8.self).contains(".app/Contents/MacOS/")
      else { return nil }
      return arguments(of: process)?.joined(separator: " ")
    }
  }

  /// Returns nil if the process ended.
  static func arguments(of process: pid_t) -> [String]? {
    var name = [CTL_KERN, KERN_PROCARGS2, process]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return nil }
    var data = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &data, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size
    else { return nil }
    // The number of arguments, the path of the program, zeros, the arguments, and the variables.
    let count = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    let parts = data[MemoryLayout<Int32>.size..<size].drop { $0 != 0 }.drop { $0 == 0 }
      .split(separator: 0, maxSplits: max(0, count), omittingEmptySubsequences: false)
    return parts.count < count
      ? nil : parts.prefix(count).map { String(decoding: $0, as: UTF8.self) }
  }

  private static let hasNoProcesses = Failure(
    "macOS did not return the list of running processes. Try again.")

  /// For the first view of the window, and for the state of the watch. It knows only the open apps
  /// of the user, and it accepts each signature, because a check reads the full app. Do not open or
  /// change an app because of it.
  public static let quick = SystemProbe(
    commandLines: { try openApps() }, isSigned: { _, _ in true })

  public static let live = SystemProbe(
    commandLines: { try ps("-ax") },
    isSigned: { app, kind in
      let rule =
        "anchor apple generic and identifier \"\(kind.bundleID)\""
        + " and certificate leaf[subject.OU] = \"\(kind.teamID)\""
      var code: SecStaticCode?
      var requirement: SecRequirement?
      guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess,
        SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
        let code
      else { return false }
      return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    },
    hasLogin: { folder in
      // Claude Code adds the start of a hash of the path to the name of the entry.
      let hash = SHA256.hash(data: Data(folder.path.utf8)).map { String(format: "%02x", $0) }
      let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "Claude Code-credentials-" + hash.joined().prefix(8),
      ]
      // Without a requested result, macOS only says if the entry exists.
      let status = SecItemCopyMatching(query as CFDictionary, nil)
      guard [errSecSuccess, errSecItemNotFound].contains(status) else {
        throw Failure("The tool cannot search the Keychain (error \(status)). Try again.")
      }
      return status == errSecSuccess
    },
    codexFiles: {
      let process = Process()
      process.executableURL = URL(filePath: "/usr/sbin/lsof")
      process.arguments = ["-w", "-c", "codex", "-Fn"]
      process.environment = ["LC_ALL": "en_US.UTF-8"]
      let output = try process.runToEnd()
      // The status is also 1 if no process has this name.
      guard process.terminationReason == .exit, process.terminationStatus <= 1 else {
        throw Failure("macOS did not return the list of open files. Try again.")
      }
      return String(decoding: output, as: UTF8.self).split(separator: "\n")
        .filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
    })
}

extension Process {
  /// Runs the program and returns its output. On the main thread, `waitUntilExit` notices the end
  /// about 65 ms late.
  func runToEnd() throws -> Data {
    let (pipe, end) = (Pipe(), DispatchSemaphore(value: 0))
    standardOutput = pipe
    terminationHandler = { _ in end.signal() }
    try run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    end.wait()
    return output
  }
}
