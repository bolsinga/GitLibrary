//
//  InProcessWithoutGitTests.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation
import Testing
import libgit2

@testable import GitLibrary

/// Needs no git, so this runs on every platform.
struct InProcessWithoutGitTests {
  @Test func fromAnEmptyRepositoryToAPush() async throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "GitLibraryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appending(path: "work", directoryHint: .isDirectory)
    let remoteDirectory = root.appending(path: "remote.git", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: remoteDirectory, withIntermediateDirectories: true)

    git_libgit2_init()
    defer { git_libgit2_shutdown() }
    var remote: OpaquePointer?
    var repository: OpaquePointer?
    var config: OpaquePointer?
    defer {
      git_config_free(config)
      git_repository_free(repository)
      git_repository_free(remote)
    }
    let remotePath = remoteDirectory.path(percentEncoded: false)
    try #require(git_repository_init(&remote, remotePath, 1) == 0)
    try #require(git_repository_init(&repository, directory.path(percentEncoded: false), 0) == 0)
    try #require(git_repository_config(&config, repository) == 0)
    for (key, value) in [
      ("user.name", "Test"), ("user.email", "test@example.com"), ("remote.origin.url", remotePath),
      ("remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"),
      ("branch.branch.remote", "origin"), ("branch.branch.merge", "refs/heads/branch"),
    ] {
      try #require(git_config_set_string(config, key, value) == 0)
    }

    let git = Implementation.inProcess(directory: directory).create()
    try Data("one".utf8).write(to: directory.appending(path: "file"))
    try await git.add("file")
    #expect(try await git.status() == ["A  file"])
    await #expect(throws: GitCommandError.self) { try await git.diff() }
    try await git.commit("first")
    try await git.diff()
    try await git.tag("v1")
    #expect(try await git.tags() == ["v1"])
    #expect(try await git.describeTag() == "v1")
    #expect(try await git.show(commit: "v1", path: "file") == Data("one".utf8))

    try await git.createBranch(named: "branch", initialCommit: "v1")
    try await git.push()
    try await git.pushTags()
    for name in ["refs/heads/branch", "refs/tags/v1"] {
      var id = git_oid()
      #expect(git_reference_name_to_id(&id, remote, name) == 0)
    }

    try #require(git_repository_set_head(remote, "refs/heads/branch") == 0)
    let clone = root.appending(path: "clone", directoryHint: .isDirectory)
    let cloned = try await Implementation.inProcess(directory: clone).clone(from: remoteDirectory)
    #expect(try Data(contentsOf: clone.appending(path: "file")) == Data("one".utf8))
    #expect(try await cloned.tags() == ["v1"])

    try Data("two".utf8).write(to: directory.appending(path: "file"))
    try await git.add("file")
    try await git.commit("second")
    try await git.push()
    try await cloned.fetch()
    #expect(try Data(contentsOf: clone.appending(path: "file")) == Data("one".utf8))
    try await cloned.pull()
    #expect(try Data(contentsOf: clone.appending(path: "file")) == Data("two".utf8))
  }
}

#if canImport(Darwin)
  extension GitLibGit2 {
    fileprivate func currentQueueLabel() -> String {
      String(cString: __dispatch_queue_get_label(nil))
    }
  }

  extension InProcessWithoutGitTests {
    /// It blocks, so it must not run on Swift Concurrency's threads.
    @Test func runsOnItsOwnQueue() async {
      let git = GitLibGit2(directory: FileManager.default.temporaryDirectory)
      #expect(await git.currentQueueLabel() == "GitLibrary.GitLibGit2")
    }
  }
#endif
