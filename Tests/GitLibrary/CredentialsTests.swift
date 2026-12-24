//
//  CredentialsTests.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation
import Synchronization
import Testing
import libgit2

@testable import GitLibrary

/// A repository with a tag to push to `origin`.
private final class TaggedRepository {
  let directory = FileManager.default.temporaryDirectory.appending(
    path: "GitLibraryTests-\(UUID().uuidString)", directoryHint: .isDirectory)

  init(origin: String) async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    git_libgit2_init()
    var repository: OpaquePointer?
    var config: OpaquePointer?
    defer {
      git_config_free(config)
      git_repository_free(repository)
      git_libgit2_shutdown()
    }
    try #require(git_repository_init(&repository, directory.path(percentEncoded: false), 0) == 0)
    try #require(git_repository_config(&config, repository) == 0)
    for (key, value) in [
      ("user.name", "Test"), ("user.email", "test@example.com"), ("remote.origin.url", origin),
    ] {
      try #require(git_config_set_string(config, key, value) == 0)
    }
    let git = Implementation.inProcess(directory: directory).create()
    try Data("one".utf8).write(to: directory.appending(path: "file"))
    try await git.add("file")
    try await git.commit("first")
    try await git.tag("v1")
  }

  deinit { try? FileManager.default.removeItem(at: directory) }

  func git(_ credentials: GitCredentials.Provider?) -> any Git {
    Implementation.inProcess(directory: directory, credentials: credentials).create()
  }
}

struct CredentialsTests {
  @Test func thePasswordIsNotInDescriptions() {
    let credentials = GitCredentials(username: "me", password: "secret")
    var dumped = ""
    dump(credentials, to: &dumped)
    for text in ["\(credentials)", String(reflecting: credentials), dumped] {
      #expect(text.contains("me"))
      #expect(!text.contains("secret"))
    }
  }

  @Test func onlyRemotesThatCanLogInAskForCredentials() throws {
    for (url, asks) in [
      ("https://example.com/a.git", true), ("HTTP://example.com/a.git", true),
      ("ssh://git@example.com/a.git", false), ("git@example.com:a.git", false),
      ("/a/path.git", false), ("file:///a/path.git", false),
    ] {
      #expect((URL(string: url)?.loginURL != nil) == asks, "\(url)")
    }
  }

  @Test func whatTheClosureThrowsIsThrownByThePush() async throws {
    struct NoLogin: Error {}
    let repository = try await TaggedRepository(origin: "https://example.invalid/a.git")
    await #expect(throws: NoLogin.self) {
      try await repository.git { _ in throw NoLogin() }.pushTags()
    }
  }
}

#if canImport(Network)
  import Network

  /// An HTTP server that gives the same response to every request, and keeps their headers.
  private final class Server: Sendable {
    private let listener: NWListener
    private let received = Mutex<[String]>([])

    var requests: [String] { received.withLock { $0 } }
    /// The logins given with the requests.
    var logins: [String] {
      requests.flatMap { $0.components(separatedBy: "\r\n") }
        .filter { $0.lowercased().hasPrefix("authorization: basic ") }
        .compactMap { Data(base64Encoded: String($0.dropFirst("authorization: basic ".count))) }
        .map { String(decoding: $0, as: UTF8.self) }
    }
    func url(host: String = "127.0.0.1") -> String {
      "http://\(host):\(listener.port?.rawValue ?? 0)/a.git"
    }

    init(_ status: String, _ header: String) async throws {
      listener = try NWListener(using: .tcp, on: .any)
      let response =
        "HTTP/1.1 \(status)\r\n\(header)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      listener.newConnectionHandler = { [weak self] connection in
        connection.start(queue: .global())
        self?.receive(on: connection, after: Data(), response: Data(response.utf8))
      }
      await withCheckedContinuation { continuation in
        listener.stateUpdateHandler = { [listener] state in
          switch state {
          case .ready, .failed, .cancelled:
            listener.stateUpdateHandler = nil
            continuation.resume()
          default: break
          }
        }
        listener.start(queue: .global())
      }
    }

    deinit { listener.cancel() }

    private func receive(on connection: NWConnection, after previous: Data, response: Data) {
      connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
        [weak self] data, _, isComplete, error in
        let request = previous + (data ?? Data())
        if request.range(of: Data("\r\n\r\n".utf8)) != nil {
          self?.received.withLock { $0.append(String(decoding: request, as: UTF8.self)) }
          connection.send(
            content: response, completion: .contentProcessed { _ in connection.cancel() })
        } else if isComplete || error != nil {
          connection.cancel()
        } else {
          self?.receive(on: connection, after: request, response: response)
        }
      }
    }
  }

  extension CredentialsTests {
    @Test(.timeLimit(.minutes(1))) func refusedCredentialsAreSentOnce() async throws {
      let server = try await Server("401 Unauthorized", "WWW-Authenticate: Basic realm=\"test\"")
      let repository = try await TaggedRepository(origin: server.url())
      let asked = Mutex<[URL]>([])
      let git = repository.git { url in
        asked.withLock { $0.append(url) }
        return GitCredentials(username: "me", password: "secret")
      }
      let error = try await #require(throws: GitCommandError.self) { try await git.pushTags() }
      #expect(error.status == GIT_EAUTH.rawValue)
      #expect(error.standardError == "'origin' did not accept the credentials")
      #expect(asked.withLock { $0 } == [URL(string: server.url())])
      #expect(server.logins == ["me:secret"])
    }

    @Test(.timeLimit(.minutes(1))) func fetchGivesCredentialsToo() async throws {
      let server = try await Server("401 Unauthorized", "WWW-Authenticate: Basic realm=\"test\"")
      let repository = try await TaggedRepository(origin: server.url())
      let git = repository.git { _ in GitCredentials(username: "me", password: "secret") }
      let error = try await #require(throws: GitCommandError.self) { try await git.fetch() }
      #expect(error.description.hasPrefix("git fetch failed (fetch(-16)): "))
      #expect(server.logins == ["me:secret"])
    }

    @Test(.timeLimit(.minutes(1))) func cloneGivesCredentialsToo() async throws {
      let server = try await Server("401 Unauthorized", "WWW-Authenticate: Basic realm=\"test\"")
      let directory = FileManager.default.temporaryDirectory.appending(
        path: "GitLibraryTests-\(UUID().uuidString)")
      let implementation = Implementation.inProcess(directory: directory) { _ in
        GitCredentials(username: "me", password: "secret")
      }
      let url = try #require(URL(string: server.url()))
      let error = try await #require(throws: GitCommandError.self) {
        try await implementation.clone(from: url)
      }
      #expect(error.status == GIT_EAUTH.rawValue)
      #expect(server.logins == ["me:secret"])
      #expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))
    }

    @Test(.timeLimit(.minutes(1))) func aPasswordInTheURLIsNotInTheError() async throws {
      let server = try await Server("401 Unauthorized", "WWW-Authenticate: Basic realm=\"test\"")
      let directory = FileManager.default.temporaryDirectory.appending(
        path: "GitLibraryTests-\(UUID().uuidString)")
      let url = try #require(URL(string: server.url(host: "me:secret@127.0.0.1")))
      let error = try await #require(throws: GitCommandError.self) {
        try await Implementation.inProcess(directory: directory).clone(from: url)
      }
      #expect(server.logins == ["me:secret"])
      #expect(error.description.contains("me@127.0.0.1"))
      #expect(!error.description.contains("secret"))
    }

    @Test(.timeLimit(.minutes(1))) func withNoCredentialsNoneAreSent() async throws {
      let server = try await Server("401 Unauthorized", "WWW-Authenticate: Basic realm=\"test\"")
      let repository = try await TaggedRepository(origin: server.url())
      for git in [repository.git(nil), repository.git { _ in nil }] {
        let error = try await #require(throws: GitCommandError.self) { try await git.pushTags() }
        #expect(error.status == GIT_EAUTH.rawValue)
      }
      #expect(server.requests.count >= 2)
      #expect(server.logins == [])
    }

    @Test(.timeLimit(.minutes(1))) func credentialsDoNotFollowARedirectToAnotherHost() async throws
    {
      let other = try await Server("401 Unauthorized", "WWW-Authenticate: Basic realm=\"test\"")
      let location = "\(other.url(host: "localhost"))/info/refs?service=git-receive-pack"
      let server = try await Server("302 Found", "Location: \(location)")
      let repository = try await TaggedRepository(origin: server.url())
      let git = repository.git { _ in GitCredentials(username: "me", password: "secret") }
      await #expect(throws: GitCommandError.self) { try await git.pushTags() }
      #expect(server.requests.count == 1)
      #expect(other.requests == [])
    }
  }
#endif
