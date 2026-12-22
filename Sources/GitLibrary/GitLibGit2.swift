//
//  GitLibGit2.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 3/11/25.
//

import Foundation

/// Works on the repository in this process, with libgit2.
///
/// libgit2 blocks, on the network for a push, so this runs on a queue of its own. Its calls run one at
/// a time, and are not interrupted by cancellation.
///
/// libgit2 has no garbage collection, so `gc` is left to `implementation`, which throws.
actor GitLibGit2: Git {
  /// There is no git process here to give arguments to.
  struct Implementation: GitProcessImplementation {
    func gitData(_ arguments: [String], errorBuilder: (Int32) -> any Error) async throws -> Data {
      throw LaunchError.unimplemented
    }

    func git(_ arguments: [String], errorBuilder: (Int32) -> any Error) async throws -> [String] {
      throw LaunchError.unimplemented
    }
  }

  nonisolated let implementation = Implementation()

  private let executor = QueueExecutor(label: "GitLibrary.GitLibGit2")

  nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }

  private let directory: URL
  private let credentials: GitCredentials.Provider?

  init(directory: URL, credentials: GitCredentials.Provider? = nil) {
    self.directory = directory
    self.credentials = credentials
  }

  /// Runs `body` with the repository, and throws its errors as those of the git command with
  /// `arguments`.
  ///
  /// The repository is opened each time, so one that cannot be opened fails the call, as with git.
  private func perform<T>(
    _ arguments: [String], errorBuilder: (Int32) -> any Error, _ body: (LibGit2) throws -> T
  ) throws -> T {
    try Task.checkCancellation()
    do {
      return try body(try LibGit2(directory: directory))
    } catch let error as LibGit2Error {
      throw GitCommandError(
        arguments: arguments, status: error.code, standardError: error.message,
        error: errorBuilder(error.code))
    }
  }

  func status() throws -> [String] {
    try perform(["status", "--porcelain", "-uno"], errorBuilder: GitError.status) {
      try $0.status()
    }
  }

  func checkout(commit: String) throws {
    try perform(["checkout", commit], errorBuilder: GitError.checkout) { try $0.checkout(commit) }
  }

  func add(_ filename: String) throws {
    try perform(["add", filename], errorBuilder: GitError.add) { try $0.add(filename) }
  }

  func commit(_ message: String) throws {
    try perform(["commit", "-m", message], errorBuilder: GitError.commit) {
      try $0.commit(message: message)
    }
  }

  func tag(_ name: String) throws {
    try perform(["tag", name], errorBuilder: GitError.tag) { try $0.createTag(named: name) }
  }

  func push() async throws {
    try await push(["push"], errorBuilder: GitError.push) { try $0.currentBranchPush() }
  }

  func pushTags() async throws {
    try await push(["push", "--tags"], errorBuilder: GitError.pushTags) { try $0.tagsPush() }
  }

  /// Finds what to push, gets the credentials for where it goes, and then pushes it. libgit2 asks for
  /// credentials in the middle of a push, where it is not possible to wait for them.
  private func push(
    _ arguments: [String], errorBuilder: (Int32) -> any Error, _ push: (LibGit2) throws -> Push
  ) async throws {
    let push = try perform(arguments, errorBuilder: errorBuilder, push)
    var login: GitCredentials?
    if let credentials, let url = push.loginURL {
      login = try await credentials(url)
    }
    try perform(arguments, errorBuilder: errorBuilder) { try $0.push(push, credentials: login) }
  }

  func diff() throws {
    let arguments = ["diff", "--staged", "--name-only", "--exit-code"]
    try perform(arguments, errorBuilder: GitError.diff) {
      // As with git's --exit-code, a difference is an error.
      guard try !$0.hasStagedChanges() else { throw LibGit2Error(code: 1, message: "") }
    }
  }

  func tags() throws -> [String] {
    try perform(["tag"], errorBuilder: GitError.tags) { try $0.tags() }
  }

  func show(commit: String, path: String) throws -> Data {
    let revision = "\(commit):\(path)"
    return try perform(["show", revision], errorBuilder: GitError.show) {
      try $0.contents(of: revision)
    }
  }

  func createBranch(named name: String, initialCommit: String) throws {
    try perform(["checkout", "-b", name, initialCommit], errorBuilder: GitError.createBranch) {
      try $0.createBranch(named: name, at: initialCommit)
    }
  }

  func describeTag() throws -> String? {
    try perform(["describe", "--tags", "--abbrev=0"], errorBuilder: GitError.describeTag) {
      try $0.describeTag()
    }
  }
}
