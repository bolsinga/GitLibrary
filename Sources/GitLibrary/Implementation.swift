//
//  Implementation.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 3/11/25.
//

import Foundation

public enum Implementation {
  case inProcess(directory: URL)
  case outOfProcess(directory: URL, suppressStandardErr: Bool = false)
  case subProcess(directory: URL, suppressStandardErr: Bool = false)
}

extension Implementation {
  public func create() -> any Git {
    switch self {
    case .inProcess(let directory):
      try GitSwiftX(directory: directory)
    case .outOfProcess(let directory, let suppressStandardErr):
      GitProcess(directory: directory, suppressStandardErr: suppressStandardErr)

    case .subProcess(let directory, let suppressStandardErr):
      SubProcess(directory: directory, suppressStandardErr: suppressStandardErr)
    }
  }
}
