//
//  Implementation+Clone.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/23/26.
//

import Foundation

extension Implementation {
  /// Clones the repository at `url` into the directory of this, which must be empty or not exist.
  /// Directories that lead to it are created. Submodules are not cloned.
  ///
  /// - Returns: The `Git` for the new repository, as `create()` does.
  @discardableResult
  public func clone(from url: URL) async throws -> any Git {
    let directory = directory
    let parent = directory.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

    let arguments = ["clone", "--", url.absoluteString, directory.path(percentEncoded: false)]
    do {
      switch self {
      case .inProcess(_, let credentials):
        try await GitLibGit2(directory: directory, credentials: credentials)
          .clone(from: url, arguments: arguments)
      case .outOfProcess(_, let suppressStandardErr):
        // The directory may not exist, so git cannot be run in it.
        try await GitProcess(directory: parent, suppressStandardErr: suppressStandardErr)
          .implementation.git(arguments) { GitError.clone($0) }
      case .subProcess(_, let suppressStandardErr):
        _ = try await SubProcess(directory: parent, suppressStandardErr: suppressStandardErr)
          .implementation.git(arguments) { GitError.clone($0) }
      }
    } catch let error as GitCommandError {
      // Unlike other commands this has the URL, which may have a password.
      throw GitCommandError(
        arguments: ["clone", "--", url.withoutPassword.absoluteString, arguments[3]],
        status: error.status, standardError: error.standardError, error: error.error)
    }
    return create()
  }

  private var directory: URL {
    switch self {
    case .inProcess(let directory, _), .outOfProcess(let directory, _),
      .subProcess(let directory, _):
      directory
    }
  }
}

extension URL {
  var withoutPassword: URL {
    guard var components = URLComponents(url: self, resolvingAgainstBaseURL: true),
      components.password != nil
    else { return self }
    components.password = nil
    return components.url ?? self
  }
}
