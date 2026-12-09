// SPDX-License-Identifier: GPL-3.0
import Foundation

/// Which details a sidebar space row shows besides its name.
public struct SpaceRowDisplay: Equatable, Sendable {
  public enum Location: String, Sendable {
    /// The repository or directory name.
    case project
    /// The abbreviated working directory.
    case path
  }

  public var showsBranch: Bool
  public var showsLocation: Bool
  public var location: Location

  /// Reads the `space_*` settings; missing or invalid values use the defaults.
  public init(interface: [String: String]) {
    showsBranch = interface["space_show_branch"] == "true"
    showsLocation = interface["space_show_location"] != "false"
    location = Location(rawValue: interface["space_location"] ?? "") ?? .project
  }
}

public enum ProjectName {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var repositoryRoots: [String: String?] = [:]

  /// The name of the git repository containing `path`, else the last path component; "~" for home.
  /// Only local paths are searched for a repository.
  public static func name(for path: String, home: String, isLocal: Bool) -> String {
    if path == home { return "~" }
    if isLocal, let root = repositoryRoot(containing: path), root != home {
      return URL(fileURLWithPath: root).lastPathComponent
    }
    return path == "/" ? "/" : URL(fileURLWithPath: path).lastPathComponent
  }

  /// The nearest ancestor (or `path` itself) holding a `.git` directory or file; cached per path.
  public static func repositoryRoot(containing path: String) -> String? {
    lock.lock()
    if let cached = repositoryRoots[path] { lock.unlock(); return cached }
    lock.unlock()
    var directory = URL(fileURLWithPath: path).standardizedFileURL
    var root: String?
    while true {
      if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) { root = directory.path; break }
      let parent = directory.deletingLastPathComponent()
      if parent.path == directory.path { break }
      directory = parent
    }
    lock.lock()
    repositoryRoots[path] = .some(root)
    lock.unlock()
    return root
  }
}
