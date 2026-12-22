//
//  SubProcess.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 7/4/26.
//

import Foundation

#if canImport(Subprocess)
  import Subprocess

  #if canImport(System)
    import System
  #else
    import SystemPackage
  #endif

  extension TerminationStatus {
    fileprivate var code: Code {
      switch self {
      case .exited(let code):
        code
      case .signaled(let code):
        code
      }
    }
  }
  struct SubProcess: Git {
    internal struct Implementation: GitProcessImplementation {
      private static let git: Executable = .path("/usr/bin/git")

      private let workingDirectory: FilePath

      /// Runs `body`, which ends the process when the task is cancelled. That is reported as the
      /// process being signaled, so a cancelled task throws `CancellationError` and not a git error.
      private static func cancellable<T>(_ body: () async throws -> T) async throws -> T {
        let result: T
        do {
          result = try await body()
        } catch {
          if Task.isCancelled { throw CancellationError() }
          throw error
        }
        if Task.isCancelled { throw CancellationError() }
        return result
      }

      init(directory: URL, suppressStandardErr: Bool = false) {
        self.workingDirectory = FilePath(directory.path(percentEncoded: false))
      }

      @discardableResult
      func gitData(_ arguments: [String], errorBuilder: (Int32) -> Error) async throws
        -> Data
      {
        let result = try await Self.cancellable {
          try await run(
            Self.git,
            arguments: Arguments(arguments),
            workingDirectory: workingDirectory,
            output: .data(limit: .max),
            error: .string(limit: .max))
        }

        let status = result.terminationStatus

        guard status.isSuccess else {
          throw GitCommandError(
            arguments: arguments, status: status.code,
            standardError: result.standardError, error: errorBuilder(status.code))
        }

        return result.standardOutput
      }

      @discardableResult
      func git(_ arguments: [String], errorBuilder: (Int32) -> Error) async throws -> [String] {
        let result = try await Self.cancellable {
          try await run(
            Self.git,
            arguments: Arguments(arguments),
            workingDirectory: workingDirectory,
            output: .string(limit: .max),
            error: .string(limit: .max))
        }

        let status = result.terminationStatus

        guard status.isSuccess else {
          throw GitCommandError(
            arguments: arguments, status: status.code,
            standardError: result.standardError, error: errorBuilder(status.code))
        }

        return result.standardOutput.components(separatedBy: "\n").filter { !$0.isEmpty }
      }
    }

    let implementation: Implementation

    init(directory: URL, suppressStandardErr: Bool = false) {
      self.implementation = Implementation(
        directory: directory, suppressStandardErr: suppressStandardErr)
    }
  }

#else

  struct SubProcess: Git {
    internal struct Implementation: GitProcessImplementation {
      func gitData(_ arguments: [String], errorBuilder: (Int32) -> any Error) async throws -> Data {
        throw LaunchError.unimplemented
      }

      func git(_ arguments: [String], errorBuilder: (Int32) -> any Error) async throws -> [String] {
        throw LaunchError.unimplemented
      }
    }

    let implementation: Implementation = Implementation()

    init(directory: URL, suppressStandardErr: Bool = false) {}
  }

#endif
