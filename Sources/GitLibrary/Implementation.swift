//
//  Implementation.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 3/11/25.
//

import Foundation

public enum Implementation {
  /// Uses libgit2 and runs no processes, so it works where git is not installed.
  /// `directory` must be the top of the repository. `gc` is not available, and neither are remotes
  /// that need credentials, other than those `ssh` finds for itself on macOS and Linux.
  case inProcess(directory: URL)
  case outOfProcess(directory: URL, suppressStandardErr: Bool = false)
  case subProcess(directory: URL, suppressStandardErr: Bool = false)
}

extension Implementation {
  public func create() -> any Git {
    switch self {
    case .inProcess(let directory):
      GitLibGit2(directory: directory)
    case .outOfProcess(let directory, let suppressStandardErr):
      GitProcess(directory: directory, suppressStandardErr: suppressStandardErr)

    case .subProcess(let directory, let suppressStandardErr):
      SubProcess(directory: directory, suppressStandardErr: suppressStandardErr)
    }
  }
}
