//
//  CancellationTest.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/1/26.
//

import Foundation
import Testing

@testable import GitLibrary

#if canImport(Subprocess)
  struct CancellationTest {
    /// A git command that runs for a minute, and does not need a repository.
    private static let slow = ["-c", "alias.slow=!sleep 60", "slow"]

    private func implementation() -> SubProcess.Implementation {
      SubProcess.Implementation(directory: FileManager.default.temporaryDirectory)
    }

    @Test func cancellingEndsTheProcessAndThrowsCancellationError() async throws {
      let implementation = implementation()
      let start = ContinuousClock.now
      let task = Task { try await implementation.git(Self.slow) { GitError.status($0) } }
      try await Task.sleep(for: .milliseconds(300))
      task.cancel()

      await #expect(throws: CancellationError.self) { _ = try await task.value }
      #expect(ContinuousClock.now - start < .seconds(30))
    }

    @Test func cancellingTheDataCallThrowsCancellationError() async throws {
      let implementation = implementation()
      let task = Task { try await implementation.gitData(Self.slow) { GitError.show($0) } }
      try await Task.sleep(for: .milliseconds(300))
      task.cancel()

      await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func aFailureThatIsNotACancellationIsStillAGitError() async throws {
      let implementation = implementation()
      await #expect(throws: GitError.self) {
        _ = try await implementation.git(["not-a-command"]) { GitError.status($0) }
      }
    }
  }
#endif
