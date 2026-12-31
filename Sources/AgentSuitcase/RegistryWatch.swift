import CoreServices
import Foundation

/// Tells when a different program changes the registry, such as the command that an agent runs.
/// macOS sends the events, so nothing runs while nothing changes.
final class RegistryWatch {
  private var stream: FSEventStreamRef?
  private let paths: Set<String>
  private let changed: @MainActor () -> Void

  init(_ file: URL, changed: @escaping @MainActor () -> Void) {
    self.changed = changed
    // Dotfile managers can link this file.
    let files = [file, file.resolvingSymlinksInPath()].map(Self.realPath)
    paths = Set(files)
    var context = FSEventStreamContext()
    context.info = Unmanaged.passUnretained(self).toOpaque()
    let folders = Set(files.map { ($0 as NSString).deletingLastPathComponent })
    stream = FSEventStreamCreate(
      nil,
      { _, info, count, paths, _, _ in
        guard let info else { return }
        let watch = Unmanaged<RegistryWatch>.fromOpaque(info).takeUnretainedValue()
        let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
        guard paths.contains(where: watch.paths.contains) else { return }
        let changed = watch.changed
        MainActor.assumeIsolated { changed() }
      },
      &context, Array(folders) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
      FSEventStreamCreateFlags(
        kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes))
    guard let stream else { return }
    FSEventStreamSetDispatchQueue(stream, .main)
    FSEventStreamStart(stream)
  }

  deinit {
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }

  /// The path as the events have it. Before the first setup, the last folders do not exist.
  private static func realPath(_ file: URL) -> String {
    let path = file.path
    if let real = realpath(path, nil) {
      defer { free(real) }
      return String(cString: real)
    }
    let folder = file.deletingLastPathComponent()
    if folder.path == path { return path }
    return (realPath(folder) as NSString).appendingPathComponent(file.lastPathComponent)
  }
}
