//
//  InProcessTests.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation
import Testing

@testable import GitLibrary

#if canImport(Subprocess)
  /// Each of the implementations, which must do the same.
  enum Backend: CaseIterable {
    case inProcess
    #if os(macOS)
      case outOfProcess
    #endif
    case subProcess

    func implementation(_ directory: URL) -> Implementation {
      switch self {
      case .inProcess: .inProcess(directory: directory)
      #if os(macOS)
        case .outOfProcess: .outOfProcess(directory: directory, suppressStandardErr: true)
      #endif
      case .subProcess: .subProcess(directory: directory, suppressStandardErr: true)
      }
    }
  }

  /// Does things in process, and checks them against git itself.
  struct InProcessTests {
    /// A repository with a commit on `main` of `file`, that tracks a bare repository.
    private final class Fixture {
      let root: URL
      let directory: URL
      let git: any Git
      let real: any Git

      init() async throws {
        root = FileManager.default.temporaryDirectory.appending(
          path: "GitLibraryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        directory = root.appending(path: "work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        git = Implementation.inProcess(directory: directory).create()
        real = Implementation.subProcess(directory: directory).create()

        try await run("init", "--quiet", "--initial-branch=main")
        try await run("config", "user.name", "Test")
        try await run("config", "user.email", "test@example.com")
        try await run("config", "commit.gpgsign", "false")
        try await run("config", "tag.gpgsign", "false")
        try await run("init", "--quiet", "--bare", remotePath)
        try await run("remote", "add", "origin", remotePath)
        try write("one", to: "file")
        try await run("add", "file")
        try await run("commit", "-m", "first")
        try await run("push", "--quiet", "-u", "origin", "main")
      }

      deinit { try? FileManager.default.removeItem(at: root) }

      var remotePath: String { root.appending(path: "remote.git").path(percentEncoded: false) }

      @discardableResult
      func run(_ arguments: String...) async throws -> [String] {
        try await real.implementation.git(arguments) { GitError.status($0) }
      }

      /// Commits a change of `name` to the remote's `main`, from another clone. Returns its hash.
      func commitToRemote(_ string: String, to name: String, tag: String? = nil) async throws
        -> String
      {
        let other = root.appending(path: "other-\(UUID().uuidString)")
        let path = other.path(percentEncoded: false)
        try await run("clone", "--quiet", "--branch=main", remotePath, path)
        try Data(string.utf8).write(to: other.appending(path: name))
        try await run("-C", path, "add", name)
        try await run(
          "-C", path, "-c", "user.name=Other", "-c", "user.email=other@example.com",
          "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "change \(name)")
        if let tag { try await run("-C", path, "tag", tag) }
        try await run("-C", path, "push", "--quiet", "--tags", "origin", "main")
        return try await run("-C", path, "rev-parse", "HEAD")[0]
      }

      func write(_ string: String, to name: String) throws {
        let file = directory.appending(path: name)
        try FileManager.default.createDirectory(
          at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(string.utf8).write(to: file)
      }

      func remove(_ name: String) throws {
        try FileManager.default.removeItem(at: directory.appending(path: name))
      }
    }

    @Test func statusIsThatOfGit() async throws {
      let fixture = try await Fixture()
      #expect(try await fixture.git.status() == [])

      for name in ["b", "c", "d", "e", "long"] {
        try fixture.write("\(name)\nsome\nmore\nlines\n", to: name)
      }
      try await fixture.run("add", ".")
      try await fixture.run("commit", "-m", "more")
      try fixture.write("two", to: "file")
      try fixture.write("changed", to: "b")
      try await fixture.run("add", "b")
      try fixture.write("changed again", to: "b")
      try fixture.remove("c")
      try await fixture.run("rm", "--quiet", "d")
      try await fixture.run("mv", "long", "renamed")
      try fixture.write("new", to: "added")
      try await fixture.run("add", "added")
      try fixture.write("untracked", to: "untracked")

      let status = try await fixture.git.status()
      #expect(status.sorted() == (try await fixture.real.status()).sorted())
      #expect(status.count == 6)
    }

    @Test func addCommitAndDiff() async throws {
      let fixture = try await Fixture()
      try await fixture.git.diff()

      try fixture.write("two", to: "file")
      try fixture.write("nested", to: "directory/nested")
      try await fixture.git.diff()
      try await fixture.git.add("file")
      try await fixture.git.add("directory")
      #expect(try await fixture.run("status", "--porcelain") == ["A  directory/nested", "M  file"])

      let error = try await #require(throws: GitCommandError.self) { try await fixture.git.diff() }
      #expect(error.status == 1)

      try await fixture.git.commit("second\nbody")
      try await fixture.git.diff()
      #expect(
        try await fixture.run("log", "--format=%an|%s|%b") == ["Test|second body|", "Test|first|"])
      #expect(try await fixture.run("status", "--porcelain") == [])

      let commit = try await fixture.run("cat-file", "-s", "HEAD")
      try await fixture.run("commit", "--amend", "--no-edit")
      #expect(try await fixture.run("cat-file", "-s", "HEAD") == commit)

      await #expect(throws: GitCommandError.self) { try await fixture.git.commit("nothing") }
    }

    @Test func addOfDeletedMissingAndIgnoredFiles() async throws {
      let fixture = try await Fixture()
      try fixture.remove("file")
      try await fixture.git.add("file")
      #expect(try await fixture.run("status", "--porcelain") == ["D  file"])

      await #expect(throws: GitCommandError.self) { try await fixture.git.add("missing") }

      try fixture.write("ignored\n", to: ".gitignore")
      try fixture.write("", to: "ignored")
      await #expect(throws: GitCommandError.self) { try await fixture.git.add("ignored") }
    }

    @Test func addOfTheWholeDirectory() async throws {
      let fixture = try await Fixture()
      try fixture.write("two", to: "file")
      try fixture.write("nested", to: "directory/nested")
      try await fixture.git.add(".")
      #expect(try await fixture.run("status", "--porcelain") == ["A  directory/nested", "M  file"])
    }

    @Test func tagsAndDescribe() async throws {
      let fixture = try await Fixture()
      await #expect(throws: GitCommandError.self) { try await fixture.git.describeTag() }

      try await fixture.git.tag("v2")
      #expect(try await fixture.run("cat-file", "-t", "v2") == ["commit"])
      await #expect(throws: GitCommandError.self) { try await fixture.git.tag("v2") }

      try fixture.write("two", to: "file")
      try await fixture.run("commit", "-am", "second")
      try await fixture.run("tag", "-a", "v1", "-m", "annotated")
      #expect(try await fixture.git.describeTag() == "v1")
      try fixture.write("three", to: "file")
      try await fixture.run("commit", "-am", "third")

      #expect(try await fixture.git.describeTag() == "v1")
      #expect(try await fixture.real.describeTag() == "v1")
      #expect(try await fixture.git.tags() == ["v1", "v2"])
      try await fixture.git.checkout(commit: "v2")
      #expect(try await fixture.git.describeTag() == "v2")
    }

    @Test func show() async throws {
      let fixture = try await Fixture()
      try await fixture.run("tag", "v1")
      try fixture.write("two", to: "directory/file")
      try fixture.write("", to: "empty")
      try await fixture.run("add", ".")
      try await fixture.run("commit", "-m", "second")
      let short = try await fixture.run("rev-parse", "--short", "HEAD")[0]

      #expect(try await fixture.git.show(commit: "v1", path: "file") == Data("one".utf8))
      #expect(try await fixture.git.show(commit: "HEAD~1", path: "file") == Data("one".utf8))
      #expect(try await fixture.git.show(commit: short, path: "directory/file") == Data("two".utf8))
      #expect(try await fixture.git.show(commit: "main", path: "empty") == Data())
      await #expect(throws: GitCommandError.self) {
        try await fixture.git.show(commit: "v1", path: "missing")
      }
    }

    @Test func checkoutAndCreateBranch() async throws {
      let fixture = try await Fixture()
      let first = try await fixture.run("rev-parse", "HEAD")[0]
      try fixture.write("two", to: "file")
      try await fixture.run("commit", "-am", "second")

      try await fixture.git.createBranch(named: "branch", initialCommit: first)
      #expect(try await fixture.run("rev-parse", "--abbrev-ref", "HEAD") == ["branch"])
      #expect(try await fixture.run("rev-parse", "HEAD") == [first])
      #expect(try await fixture.run("status", "--porcelain") == [])

      try await fixture.git.checkout(commit: "main")
      #expect(try await fixture.run("rev-parse", "--abbrev-ref", "HEAD") == ["main"])
      #expect(try await fixture.run("show", "HEAD:file") == ["two"])

      try await fixture.git.checkout(commit: first)
      #expect(try await fixture.run("rev-parse", "--abbrev-ref", "HEAD") == ["HEAD"])
      try await fixture.git.checkout(commit: "main")

      // Changes that would be lost are kept, and no branch is left behind.
      try fixture.write("changed", to: "file")
      await #expect(throws: GitCommandError.self) { try await fixture.git.checkout(commit: first) }
      await #expect(throws: GitCommandError.self) {
        try await fixture.git.createBranch(named: "other", initialCommit: first)
      }
      #expect(try await fixture.run("branch", "--format=%(refname:short)") == ["branch", "main"])
      #expect(try await fixture.run("status", "--porcelain") == [" M file"])
    }

    @Test func pushAndPushTags() async throws {
      let fixture = try await Fixture()
      let config = try await fixture.run("config", "--local", "--list")
      try fixture.write("two", to: "file")
      try await fixture.run("commit", "-am", "second")
      try await fixture.run("tag", "v1")
      try await fixture.run("tag", "-a", "v2", "-m", "annotated")

      try await fixture.git.push()
      #expect(
        try await fixture.run("ls-remote", "origin", "refs/heads/main")[0].hasPrefix(
          fixture.run("rev-parse", "HEAD")[0]))
      #expect(
        try await fixture.run("rev-parse", "origin/main") == fixture.run("rev-parse", "main"))
      #expect(try await fixture.run("ls-remote", "--tags", "--refs", "origin") == [])

      try await fixture.git.pushTags()
      #expect(try await fixture.run("ls-remote", "--tags", "--refs", "origin").count == 2)
      // Again, with nothing to do.
      try await fixture.git.push()
      try await fixture.git.pushTags()
      #expect(try await fixture.run("config", "--local", "--list") == config)
    }

    @Test(arguments: Backend.allCases) func fetch(_ backend: Backend) async throws {
      let fixture = try await Fixture()
      let git = backend.implementation(fixture.directory).create()
      let first = try await fixture.run("rev-parse", "HEAD")
      let second = try await fixture.commitToRemote("two", to: "file", tag: "v2")

      try await git.fetch()
      #expect(try await fixture.run("rev-parse", "origin/main") == [second])
      #expect(try await fixture.run("rev-parse", "HEAD") == first)
      #expect(try await fixture.run("status", "--porcelain") == [])
      #expect(try await git.tags() == ["v2"])
      // Again, with nothing to do.
      try await git.fetch()

      try await fixture.run("remote", "remove", "origin")
      try await fixture.run("remote", "add", "origin", "/does/not/exist")
      let error = try await #require(throws: GitCommandError.self) { try await git.fetch() }
      #expect(error.arguments == ["fetch"])
    }

    @Test(arguments: Backend.allCases) func pull(_ backend: Backend) async throws {
      let fixture = try await Fixture()
      let git = backend.implementation(fixture.directory).create()
      // With nothing to do.
      try await git.pull()

      try fixture.write("mine", to: "untracked")
      let second = try await fixture.commitToRemote("two", to: "file")
      try await git.pull()
      #expect(try await fixture.run("rev-parse", "HEAD") == [second])
      #expect(try await fixture.run("rev-parse", "--abbrev-ref", "HEAD") == ["main"])
      #expect(try await git.show(commit: "HEAD", path: "file") == Data("two".utf8))
      #expect(try await fixture.run("status", "--porcelain") == ["?? untracked"])

      // Changes to other files, staged or not, are kept.
      try fixture.write("staged", to: "staged")
      try await fixture.run("add", "staged")
      try fixture.write("changed", to: "file")
      let third = try await fixture.commitToRemote("new", to: "new")
      try await git.pull()
      #expect(try await fixture.run("rev-parse", "HEAD") == [third])
      #expect(
        try await fixture.run("status", "--porcelain") == [
          " M file", "A  staged", "?? untracked",
        ])

      // Commits here are fine when there is nothing to pull.
      try await fixture.run("commit", "--quiet", "-m", "staged")
      let mine = try await fixture.run("rev-parse", "HEAD")
      try await git.pull()
      #expect(try await fixture.run("rev-parse", "HEAD") == mine)
    }

    @Test(arguments: Backend.allCases) func pullsThatCannotFastForwardFail(_ backend: Backend)
      async throws
    {
      let fixture = try await Fixture()
      let git = backend.implementation(fixture.directory).create()
      let first = try await fixture.run("rev-parse", "HEAD")

      // It would lose a change to a file, and then an untracked file.
      try fixture.write("changed", to: "file")
      let second = try await fixture.commitToRemote("two", to: "file")
      await #expect(throws: GitCommandError.self) { try await git.pull() }
      #expect(try await fixture.run("rev-parse", "HEAD") == first)
      #expect(try await fixture.run("rev-parse", "origin/main") == [second])
      #expect(try await fixture.run("status", "--porcelain") == [" M file"])
      try await fixture.run("checkout", "--quiet", "file")
      _ = try await fixture.commitToRemote("theirs", to: "new")
      try fixture.write("mine", to: "new")
      await #expect(throws: GitCommandError.self) { try await git.pull() }
      #expect(try await fixture.run("status", "--porcelain") == ["?? new"])
      try fixture.remove("new")

      // Each has a commit that the other does not.
      try fixture.write("mine", to: "mine")
      try await fixture.run("add", "mine")
      try await fixture.run("commit", "--quiet", "-m", "mine")
      let mine = try await fixture.run("rev-parse", "HEAD")
      let error = try await #require(throws: GitCommandError.self) { try await git.pull() }
      #expect(error.arguments == ["pull", "--ff-only"])
      #expect(error.standardError.contains("ossible to fast-forward"))
      #expect(try await fixture.run("rev-parse", "HEAD") == mine)
      #expect(try await fixture.run("status", "--porcelain") == [])

      // There is no upstream, and then no branch.
      try await fixture.run("checkout", "--quiet", "-b", "branch")
      await #expect(throws: GitCommandError.self) { try await git.pull() }
      try await fixture.run("checkout", "--quiet", "--detach")
      await #expect(throws: GitCommandError.self) { try await git.pull() }
    }

    @Test(arguments: Backend.allCases) func clone(_ backend: Backend) async throws {
      let fixture = try await Fixture()
      try await fixture.run("tag", "v1")
      try await fixture.run("push", "--quiet", "--tags")
      try await fixture.run("-C", fixture.remotePath, "symbolic-ref", "HEAD", "refs/heads/main")
      let remote = URL(filePath: fixture.remotePath)

      let directory = fixture.root.appending(path: "not there/a clone", directoryHint: .isDirectory)
      let path = directory.path(percentEncoded: false)
      let git = try await backend.implementation(directory).clone(from: remote)
      #expect(try await git.status() == [])
      #expect(try await git.tags() == ["v1"])
      #expect(try await git.show(commit: "main", path: "file") == Data("one".utf8))
      #expect(
        try await fixture.run("-C", path, "rev-parse", "--abbrev-ref", "HEAD", "@{upstream}") == [
          "main", "origin/main",
        ])
      let second = try await fixture.commitToRemote("two", to: "file")
      try await git.pull()
      #expect(try await fixture.run("-C", path, "rev-parse", "HEAD") == [second])

      // It is not empty now.
      let error = try await #require(throws: GitCommandError.self) {
        try await backend.implementation(directory).clone(from: remote)
      }
      #expect(error.arguments.first == "clone")
      #expect(try await git.status() == [])

      let other = fixture.root.appending(path: "other", directoryHint: .isDirectory)
      await #expect(throws: GitCommandError.self) {
        try await backend.implementation(other).clone(from: URL(filePath: "/does/not/exist"))
      }
      #expect(!FileManager.default.fileExists(atPath: other.path(percentEncoded: false)))
    }

    @Test func refusedPushesFail() async throws {
      let fixture = try await Fixture()
      // A tag that the remote has elsewhere.
      try await fixture.run("tag", "v1")
      try await fixture.run("push", "--quiet", "--tags")
      // History that the remote does not have.
      try await fixture.run("commit", "--amend", "-m", "rewritten")
      await #expect(throws: GitCommandError.self) { try await fixture.git.push() }
      try await fixture.run("tag", "-f", "v1")
      await #expect(throws: GitCommandError.self) { try await fixture.real.pushTags() }
      await #expect(throws: GitCommandError.self) { try await fixture.git.pushTags() }

      // A branch with no upstream.
      try await fixture.run("checkout", "--quiet", "-b", "branch")
      await #expect(throws: GitCommandError.self) { try await fixture.git.push() }
    }

    /// Pushes with a stand-in for `ssh` that runs git here, since only a server runs hooks.
    @Test func pushesThatTheServerRefusesFail() async throws {
      let fixture = try await Fixture()
      func script(_ name: String, _ body: String) throws -> String {
        let path = fixture.root.appending(path: name).path(percentEncoded: false)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
      }
      let ssh = try script("ssh", "for last; do :; done\neval \"$last\"")
      try await fixture.run("config", "core.sshCommand", ssh)
      try await fixture.run(
        "remote", "set-url", "origin", "ssh://git@example.invalid\(fixture.remotePath)")

      try fixture.write("two", to: "file")
      try await fixture.run("commit", "-am", "second")
      try await fixture.git.push()
      let pushed = try await fixture.run("rev-parse", "HEAD")
      #expect(try await fixture.run("rev-parse", "origin/main") == pushed)

      _ = try script("remote.git/hooks/update", "exit 1")
      try await fixture.run("commit", "--allow-empty", "-m", "third")
      let error = try await #require(throws: GitCommandError.self) { try await fixture.git.push() }
      #expect(error.standardError.contains("refs/heads/main: "))
      #expect(try await fixture.run("rev-parse", "origin/main") == pushed)
    }

    /// Writing to an `ssh` that has ended must not end this process.
    @Test func pushWhenTheConnectionEndsFails() async throws {
      let fixture = try await Fixture()
      try await fixture.run("config", "core.sshCommand", "/usr/bin/true")
      try await fixture.run(
        "remote", "set-url", "origin", "ssh://git@example.invalid\(fixture.remotePath)")
      for _ in 0..<20 {
        await #expect(throws: GitCommandError.self) { try await fixture.git.push() }
      }
    }

    @Test func notARepositoryAndGarbageCollection() async throws {
      let missing = Implementation.inProcess(directory: URL(filePath: "/does/not/exist")).create()
      let error = try await #require(throws: GitCommandError.self) { try await missing.status() }
      #expect(error.description.hasPrefix("git status --porcelain -uno failed (status(-3)): "))

      let fixture = try await Fixture()
      await #expect(throws: LaunchError.self) { try await fixture.git.gc() }
    }

    @Test func concurrentCalls() async throws {
      let fixture = try await Fixture()
      try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<50 {
          group.addTask { [git = fixture.git] in
            try await git.tag("t\(index)")
            _ = try await git.status()
            #expect(try await git.show(commit: "HEAD", path: "file") == Data("one".utf8))
          }
        }
        try await group.waitForAll()
      }
      #expect(try await fixture.git.tags().count == 50)
    }
  }
#endif
