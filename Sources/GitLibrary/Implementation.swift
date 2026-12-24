//
//  Implementation.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 3/11/25.
//

import Foundation

public enum Implementation {
  /// Uses libgit2 and runs no processes, so it works where git is not installed.
  /// `directory` must be the top of the repository. `gc` is not available.
  ///
  /// `credentials` is asked before each use of an `http` or `https` remote, with its URL, and what it
  /// throws is thrown by the push, fetch, pull or clone. They are sent only if the remote wants them, and only to its host.
  /// Logins that git has saved are not used. `ssh` remotes use what `ssh` finds for itself, and are
  /// only available on macOS and Linux.
  case inProcess(directory: URL, credentials: GitCredentials.Provider? = nil)
  case outOfProcess(directory: URL, suppressStandardErr: Bool = false)
  case subProcess(directory: URL, suppressStandardErr: Bool = false)
}

extension Implementation {
  public func create() -> any Git {
    switch self {
    case .inProcess(let directory, let credentials):
      GitLibGit2(directory: directory, credentials: credentials)
    case .outOfProcess(let directory, let suppressStandardErr):
      GitProcess(directory: directory, suppressStandardErr: suppressStandardErr)

    case .subProcess(let directory, let suppressStandardErr):
      SubProcess(directory: directory, suppressStandardErr: suppressStandardErr)
    }
  }
}
