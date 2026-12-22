//
//  GitCommandErrorTests.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation
import Testing

@testable import GitLibrary

struct GitCommandErrorTests {
  @Test func theDescriptionHasTheCommandItsErrorAndWhatGitSaid() {
    let error = GitCommandError(
      arguments: ["push", "--tags"], status: 128,
      standardError: "fatal: unable to access 'x': Could not resolve host: github.com\n",
      error: GitError.pushTags(128))
    #expect(
      error.description
        == "git push --tags failed (pushTags(128)): fatal: unable to access 'x': Could not resolve host: github.com"
    )
    #expect(error.localizedDescription == error.description)
  }

  @Test func withNothingOnStandardErrorTheDescriptionIsTheCommandAndItsError() {
    let error = GitCommandError(
      arguments: ["push"], status: 1, standardError: " \n", error: GitError.push(1))
    #expect(error.description == "git push failed (push(1))")
  }

  /// A new directory for a repository.
  private func directory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(
      path: "GitLibraryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  /// Pushes from a new repository with no remote, which git fails with a message on its standard
  /// error.
  private func failedPush(_ implementation: (URL) -> Implementation) async throws {
    let directory = try directory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let git = implementation(directory).create()
    try await git.implementation.git(["init", "--quiet"]) { GitError.status($0) }
    let error = try await #require(throws: GitCommandError.self) { try await git.push() }
    #expect(error.arguments == ["push"])
    #expect(error.status == 128)
    #expect(error.standardError.contains("fatal:"))
    #expect(error.description.hasPrefix("git push failed (push(128)): fatal:"))
  }

  #if canImport(Subprocess)
    @Test func aFailedCommandHasWhatGitSaidWithSubprocess() async throws {
      try await failedPush { .subProcess(directory: $0, suppressStandardErr: true) }
    }
  #endif

  #if os(macOS)
    @Test func aFailedCommandHasWhatGitSaidWithProcess() async throws {
      try await failedPush { .outOfProcess(directory: $0, suppressStandardErr: true) }
    }
  #endif
}
