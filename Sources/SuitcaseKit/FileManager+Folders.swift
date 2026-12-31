import Foundation

extension FileManager {
  /// Returns an empty list if the folder is missing. Leaves out hidden files.
  func visibleContents(of folder: URL) -> [URL] {
    // Build each URL from the name, so that the path keeps the form of `folder`.
    ((try? contentsOfDirectory(atPath: folder.path)) ?? [])
      .filter { !$0.hasPrefix(".") }.sorted().map { folder.appending(path: $0) }
  }

  /// Only the user can open the folder.
  func createPrivateFolder(_ url: URL) throws {
    try createDirectory(
      at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }

  func isLink(_ url: URL) -> Bool {
    (try? destinationOfSymbolicLink(atPath: url.path)) != nil
  }

  /// Finds a link at any depth that `condition` accepts. Throws if it cannot read a folder.
  func firstLink(in folder: URL, where condition: (URL) -> Bool) throws -> URL? {
    var failure: (any Error)?
    let items = enumerator(
      at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
      errorHandler: { _, error in
        // Claude can delete a file during the search.
        if (error as? CocoaError)?.code == .fileReadNoSuchFile { return true }
        failure = error
        return false
      })
    while let item = items?.nextObject() as? URL {
      let isLink = try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
      if isLink == true, condition(item) { return item }
    }
    if let failure { throw failure }
    return nil
  }

  /// Returns the URL only if it is a folder or a link to a folder.
  func existingFolder(_ url: URL) -> URL? {
    var isFolder: ObjCBool = false
    return fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? url : nil
  }
}
