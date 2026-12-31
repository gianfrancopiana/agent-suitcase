import Foundation

/// Identifies the build of a program. The linker makes it from the content, and a signature does
/// not change it. Thus, each copy of one build has the same value.
struct BuildID: Equatable {
  /// One value for each processor type.
  private let values: [Data]

  /// Returns nil if the file is not a macOS program.
  init?(contentsOf file: URL) {
    // A named pipe can block the read.
    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
      let handle = try? FileHandle(forReadingFrom: file)
    else { return nil }
    defer { try? handle.close() }
    func read(_ count: Int, at offset: Int) -> Data? {
      guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
        let data = try? handle.read(upToCount: count), data.count == count
      else { return nil }
      return data
    }
    let parts = Self.parts(read)
    values = parts.compactMap { Self.value(at: $0, read) }
    // A damaged part makes the whole program unusable on some computers.
    if values.isEmpty || values.count != parts.count { return nil }
  }

  /// The start of the program for each processor type.
  private static func parts(_ read: (Int, Int) -> Data?) -> [Int] {
    // A file for more than one type starts with a list. Its numbers have the reverse byte order.
    guard let header = read(8, 0), header.number(at: 0).byteSwapped == 0xcafe_babe else {
      return [0]
    }
    let count = Int(header.number(at: 4).byteSwapped)
    guard count <= 16, let list = read(count * 20, 8) else { return [] }
    return (0..<count).map { Int(list.number(at: $0 * 20 + 8).byteSwapped) }
  }

  private static func value(at start: Int, _ read: (Int, Int) -> Data?) -> Data? {
    guard let header = read(32, start), header.number(at: 0) == 0xfeed_facf,
      let commands = read(Int(header.number(at: 20)), start + 32)
    else { return nil }
    var offset = 0
    while offset + 8 <= commands.count {
      let size = Int(commands.number(at: offset + 4))
      guard size >= 8, offset + size <= commands.count else { return nil }
      // `LC_UUID`
      if commands.number(at: offset) == 0x1b, size == 24 {
        return commands.subdata(in: offset + 8..<offset + 24)
      }
      offset += size
    }
    return nil
  }
}

extension Data {
  fileprivate func number(at offset: Int) -> UInt32 {
    withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
  }
}
