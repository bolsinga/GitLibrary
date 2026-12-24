//
//  LibGit2.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation
import Synchronization
import libgit2

struct LibGit2Error: Error {
  let code: Int32
  let message: String

  init(code: Int32 = GIT_ERROR.rawValue, message: String) {
    self.code = code
    self.message = message
  }
}

/// The number of calls to `ignoringBrokenPipes` that are running, when it has changed `SIGPIPE`.
private let brokenPipeIgnorers = Mutex(0)

/// Runs `body` with `SIGPIPE` ignored, unless this process already does something with it.
///
/// libgit2 writes to `ssh` with no regard for it having ended, and by default that signal ends this
/// process. When it is ignored the write fails instead. This is done to the whole process since that
/// is where macOS sends the signal, and libgit2 does not give access to the pipe.
private func ignoringBrokenPipes<T>(_ body: () throws -> T) rethrows -> T {
  let changed = brokenPipeIgnorers.withLock { count in
    if count == 0 {
      let previous = signal(SIGPIPE, SIG_IGN)
      // A handler is a C function, which can only be compared by its address.
      guard unsafeBitCast(previous, to: Int.self) == unsafeBitCast(SIG_DFL, to: Int.self) else {
        signal(SIGPIPE, previous)
        return false
      }
    }
    count += 1
    return true
  }
  defer {
    if changed {
      brokenPipeIgnorers.withLock { count in
        count -= 1
        if count == 0 { signal(SIGPIPE, SIG_DFL) }
      }
    }
  }
  return try body()
}

/// An open repository. It cannot be used by more than one thread at a time.
final class LibGit2 {
  /// Sets up libgit2 once, for as long as this process runs.
  private static let initialized = Result { try check(git_libgit2_init()) }

  private let repository: OpaquePointer

  init(directory: URL) throws {
    try Self.initialized.get()
    self.repository = try Self.make {
      git_repository_open(&$0, directory.path(percentEncoded: false))
    }
  }

  deinit {
    git_repository_free(repository)
  }

  // MARK: - Calling libgit2

  /// Throws the most recent error when `code`, which a libgit2 function returned, is one.
  private static func check(_ code: Int32) throws {
    guard code < 0 else { return }
    let message = git_error_last().flatMap { $0.pointee.message }.map { String(cString: $0) }
    throw LibGit2Error(code: code, message: message ?? "")
  }

  /// The object that `body` creates. The caller must free it.
  private static func make(_ body: (inout OpaquePointer?) -> Int32) throws -> OpaquePointer {
    var pointer: OpaquePointer?
    try check(body(&pointer))
    guard let pointer else { throw LibGit2Error(message: "libgit2 returned nothing") }
    return pointer
  }

  /// The string that `body` writes.
  private static func string(_ body: (inout git_buf) -> Int32) throws -> String {
    var buffer = git_buf()
    defer { git_buf_dispose(&buffer) }
    try check(body(&buffer))
    return String(cString: buffer.ptr)
  }

  private static func withStrings<T>(
    _ strings: [String], _ body: (inout git_strarray) throws -> T
  ) rethrows -> T {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    defer { pointers.forEach { free($0) } }
    return try pointers.withUnsafeMutableBufferPointer {
      var array = git_strarray(strings: $0.baseAddress, count: $0.count)
      return try body(&array)
    }
  }

  /// What `revision` names, in any of the forms of `git rev-parse`. The caller must free it.
  private func object(_ revision: String) throws -> OpaquePointer {
    try Self.make { git_revparse_single(&$0, repository, revision) }
  }

  private func commit(_ revision: String) throws -> OpaquePointer {
    try object("\(revision)^{commit}")
  }

  // MARK: - Files

  /// The lines of `git status --porcelain -uno`, except that unusual paths are not quoted.
  func status() throws -> [String] {
    var options = git_status_options()
    try Self.check(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)))
    options.flags =
      GIT_STATUS_OPT_RENAMES_HEAD_TO_INDEX.rawValue | GIT_STATUS_OPT_SORT_CASE_SENSITIVELY.rawValue

    let list = try Self.make { git_status_list_new(&$0, repository, &options) }
    defer { git_status_list_free(list) }
    return (0..<git_status_list_entrycount(list)).compactMap {
      git_status_byindex(list, $0)?.pointee.porcelain
    }
  }

  func add(_ path: String) throws {
    // Adding by pathspec handles directories and deleted files, but ignores what it does not match,
    // so look for that first. No paths is everything.
    let isEverything = path == "."
    if !isEverything {
      var flags: UInt32 = 0
      let code = git_status_file(&flags, repository, path)
      // It is ambiguous when it is a directory.
      if code != GIT_EAMBIGUOUS.rawValue { try Self.check(code) }
      guard flags & GIT_STATUS_IGNORED.rawValue == 0 else {
        throw LibGit2Error(message: "'\(path)' is ignored")
      }
    }

    let index = try Self.make { git_repository_index(&$0, repository) }
    defer { git_index_free(index) }
    try Self.withStrings(isEverything ? [] : [path]) {
      try Self.check(
        git_index_add_all(index, &$0, GIT_INDEX_ADD_DISABLE_PATHSPEC_MATCH.rawValue, nil, nil))
    }
    try Self.check(git_index_write(index))
  }

  func hasStagedChanges() throws -> Bool {
    // With no commits yet, everything in the index is a change.
    let tree = git_repository_head_unborn(repository) == 1 ? nil : try object("HEAD^{tree}")
    defer { git_object_free(tree) }
    let diff = try Self.make { git_diff_tree_to_index(&$0, repository, tree, nil, nil) }
    defer { git_diff_free(diff) }
    return git_diff_num_deltas(diff) > 0
  }

  func contents(of revision: String) throws -> Data {
    let object = try object(revision)
    defer { git_object_free(object) }
    guard git_object_type(object) == GIT_OBJECT_BLOB else {
      throw LibGit2Error(message: "'\(revision)' is not a file")
    }
    guard let content = git_blob_rawcontent(object) else { return Data() }
    return Data(bytes: content, count: Int(git_blob_rawsize(object)))
  }

  // MARK: - Commits, branches and tags

  func commit(message: String) throws {
    var id = git_oid()
    // git ends the message with a newline, and libgit2 leaves it as it is.
    try Self.check(
      git_commit_create_from_stage(
        &id, repository, message.hasSuffix("\n") ? message : message + "\n", nil))
  }

  /// Checks out the local branch named `revision`, or else the commit it names with HEAD detached.
  func checkout(_ revision: String) throws {
    var branch: OpaquePointer?
    let code = git_branch_lookup(&branch, repository, revision, GIT_BRANCH_LOCAL)
    defer { git_reference_free(branch) }
    // A revision such as `HEAD~1` is not valid as the name of a branch.
    if code != GIT_ENOTFOUND.rawValue, code != GIT_EINVALIDSPEC.rawValue { try Self.check(code) }

    if let branch {
      let name = String(cString: git_reference_name(branch))
      let commit = try commit(name)
      defer { git_object_free(commit) }
      try checkoutFiles(of: commit)
      try Self.check(git_repository_set_head(repository, name))
    } else {
      let commit = try commit(revision)
      defer { git_object_free(commit) }
      try checkoutFiles(of: commit)
      try Self.check(git_repository_set_head_detached(repository, git_object_id(commit)))
    }
  }

  /// Fails if this would lose changes.
  private func checkoutFiles(of commit: OpaquePointer) throws {
    var options = git_checkout_options()
    try Self.check(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
    options.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue
    try Self.check(git_checkout_tree(repository, commit, &options))
  }

  /// Creates a branch and checks it out, or does neither.
  func createBranch(named name: String, at revision: String) throws {
    let commit = try commit(revision)
    defer { git_object_free(commit) }
    let branch = try Self.make { git_branch_create(&$0, repository, name, commit, 0) }
    defer { git_reference_free(branch) }
    do {
      try checkout(name)
    } catch {
      git_branch_delete(branch)
      throw error
    }
  }

  /// Tags HEAD.
  func createTag(named name: String) throws {
    let commit = try commit("HEAD")
    defer { git_object_free(commit) }
    var id = git_oid()
    try Self.check(git_tag_create_lightweight(&id, repository, name, commit, 0))
  }

  func tags() throws -> [String] {
    var array = git_strarray()
    defer { git_strarray_dispose(&array) }
    try Self.check(git_tag_list(&array, repository))
    return (0..<array.count).compactMap { array.strings[$0].map { String(cString: $0) } }.sorted()
  }

  /// The most recent tag reachable from HEAD, as `git describe --tags --abbrev=0`.
  func describeTag() throws -> String {
    let head = try commit("HEAD")
    defer { git_object_free(head) }

    var options = git_describe_options()
    try Self.check(git_describe_options_init(&options, UInt32(GIT_DESCRIBE_OPTIONS_VERSION)))
    options.describe_strategy = GIT_DESCRIBE_TAGS.rawValue
    let result = try Self.make { git_describe_commit(&$0, head, &options) }
    defer { git_describe_result_free(result) }

    var format = git_describe_format_options()
    try Self.check(
      git_describe_format_options_init(&format, UInt32(GIT_DESCRIBE_FORMAT_OPTIONS_VERSION)))
    format.abbreviated_size = 0
    return try Self.string { git_describe_format(&$0, result, &format) }
  }

  // MARK: - Remotes

  /// The full name of the branch that is checked out, or nil when HEAD is detached.
  private func currentBranch() throws -> String? {
    let head = try Self.make { git_repository_head(&$0, repository) }
    defer { git_reference_free(head) }
    guard git_reference_is_branch(head) == 1 else { return nil }
    return String(cString: git_reference_name(head))
  }

  /// The name of the remote of the branch that `branch`, a full name, tracks.
  private func remote(of branch: String) throws -> String {
    try Self.string { git_branch_upstream_remote(&$0, repository, branch) }
  }

  private func requireCurrentBranch() throws -> String {
    guard let branch = try currentBranch() else {
      throw LibGit2Error(message: "You are not currently on a branch")
    }
    return branch
  }

  /// The push of the current branch to its upstream, which must have the same name.
  func currentBranchPush() throws -> Transfer {
    let branch = try requireCurrentBranch()
    let upstream = try Self.string { git_branch_upstream_merge(&$0, repository, branch) }
    guard upstream == branch else {
      throw LibGit2Error(message: "The upstream of '\(branch)' does not have the same name")
    }
    return try push(of: ["\(branch):\(branch)"], to: try remote(of: branch))
  }

  /// The remote of the current branch, or else `origin`.
  private func defaultRemote() -> String {
    (try? currentBranch().map { try remote(of: $0) }) ?? "origin"
  }

  /// The push of every tag to the default remote.
  func tagsPush() throws -> Transfer {
    try push(of: try tags().map { "refs/tags/\($0):refs/tags/\($0)" }, to: defaultRemote())
  }

  private func push(of refspecs: [String], to name: String) throws -> Transfer {
    // With nothing to push, it does not matter if there is a remote.
    guard !refspecs.isEmpty else { return Transfer(refspecs: [], remote: name, url: nil) }
    let remote = try Self.make { git_remote_lookup(&$0, repository, name) }
    defer { git_remote_free(remote) }
    let url = (git_remote_pushurl(remote) ?? git_remote_url(remote)).map { String(cString: $0) }
    return Transfer(refspecs: refspecs, remote: name, url: url.flatMap { URL(string: $0) })
  }

  /// The fetch of what the default remote is configured to.
  func defaultFetch() throws -> Transfer {
    try fetch(from: defaultRemote())
  }

  /// The fetch for a pull, which needs the current branch to have an upstream.
  func upstreamFetch() throws -> Transfer {
    try fetch(from: try remote(of: try requireCurrentBranch()))
  }

  private func fetch(from name: String) throws -> Transfer {
    let remote = try Self.make { git_remote_lookup(&$0, repository, name) }
    defer { git_remote_free(remote) }
    let url = git_remote_url(remote).map { String(cString: $0) }
    return Transfer(refspecs: [], remote: name, url: url.flatMap { URL(string: $0) })
  }

  /// What the callbacks of a remote use.
  private struct RemoteState {
    let credentials: GitCredentials?
    var sentCredentials = false
    var refusedCredentials = false
    /// The references that the remote refused in a push, and why.
    var refusals: [String] = []
  }

  /// Calls `body`, which uses the remote named `name`, with the callbacks and the redirects for it to
  /// use. Throws if the remote refuses anything.
  private static func withRemote(
    _ name: String, credentials: GitCredentials?,
    _ body: (git_remote_callbacks, git_remote_redirect_t) -> Int32
  ) throws {
    var callbacks = git_remote_callbacks()
    try check(git_remote_init_callbacks(&callbacks, UInt32(GIT_REMOTE_CALLBACKS_VERSION)))
    callbacks.push_update_reference = { name, status, payload in
      guard let name, let status, let payload else { return 0 }
      payload.assumingMemoryBound(to: RemoteState.self).pointee.refusals
        .append("\(String(cString: name)): \(String(cString: status))")
      return 0
    }
    var redirects = GIT_REMOTE_REDIRECT_INITIAL
    if credentials != nil {
      // By default a remote may redirect to another host, which would get the credentials. This still
      // allows a redirect to the same host.
      redirects = GIT_REMOTE_REDIRECT_NONE
      callbacks.credentials = { out, _, _, allowed, payload in
        guard let state = payload?.assumingMemoryBound(to: RemoteState.self),
          let credentials = state.pointee.credentials,
          allowed & GIT_CREDENTIAL_USERPASS_PLAINTEXT.rawValue != 0
        else { return GIT_PASSTHROUGH.rawValue }
        // libgit2 asks again, without end, when the remote does not accept them.
        guard !state.pointee.sentCredentials else {
          state.pointee.refusedCredentials = true
          return GIT_EAUTH.rawValue
        }
        state.pointee.sentCredentials = true
        return git_credential_userpass_plaintext_new(
          out, credentials.username, credentials.password)
      }
    }

    var state = RemoteState(credentials: credentials)
    let code = withUnsafeMutablePointer(to: &state) { state in
      callbacks.payload = UnsafeMutableRawPointer(state)
      return ignoringBrokenPipes { body(callbacks, redirects) }
    }
    guard !state.refusedCredentials else {
      throw LibGit2Error(
        code: GIT_EAUTH.rawValue, message: "'\(name)' did not accept the credentials")
    }
    try check(code)
    guard state.refusals.isEmpty else {
      throw LibGit2Error(message: state.refusals.joined(separator: "\n"))
    }
  }

  /// Throws if the remote refuses any of `push`.
  func push(_ push: Transfer, credentials: GitCredentials?) throws {
    guard !push.refspecs.isEmpty else { return }

    let remote = try Self.make { git_remote_lookup(&$0, repository, push.remote) }
    defer { git_remote_free(remote) }

    var options = git_push_options()
    try Self.check(git_push_options_init(&options, UInt32(GIT_PUSH_OPTIONS_VERSION)))
    try Self.withStrings(push.refspecs) { refspecs in
      try Self.withRemote(push.remote, credentials: credentials) {
        options.callbacks = $0
        options.follow_redirects = $1
        return git_remote_push(remote, &refspecs, &options)
      }
    }
  }

  func fetch(_ fetch: Transfer, credentials: GitCredentials?) throws {
    let remote = try Self.make { git_remote_lookup(&$0, repository, fetch.remote) }
    defer { git_remote_free(remote) }

    var options = git_fetch_options()
    try Self.check(git_fetch_options_init(&options, UInt32(GIT_FETCH_OPTIONS_VERSION)))
    try Self.withRemote(fetch.remote, credentials: credentials) {
      options.callbacks = $0
      options.follow_redirects = $1
      return git_remote_fetch(remote, nil, &options, nil)
    }
  }

  static func clone(from url: URL, to directory: URL, credentials: GitCredentials?) throws {
    try initialized.get()
    var options = git_clone_options()
    try check(git_clone_options_init(&options, UInt32(GIT_CLONE_OPTIONS_VERSION)))

    var repository: OpaquePointer?
    defer { git_repository_free(repository) }
    try withRemote(url.withoutPassword.absoluteString, credentials: credentials) {
      options.fetch_opts.callbacks = $0
      options.fetch_opts.follow_redirects = $1
      return git_clone(
        &repository, url.absoluteString, directory.path(percentEncoded: false), &options)
    }
  }

  /// Moves the current branch, and the files, to its upstream as it was last fetched. Fails if the
  /// branch has commits that its upstream does not, or if this would lose changes.
  func fastForward() throws {
    let name = try requireCurrentBranch()
    let branch = try Self.make { git_reference_lookup(&$0, repository, name) }
    defer { git_reference_free(branch) }
    let upstream = try Self.make { git_branch_upstream(&$0, branch) }
    defer { git_reference_free(upstream) }

    let commit = try commit(String(cString: git_reference_name(upstream)))
    defer { git_object_free(commit) }
    var ahead = 0
    var behind = 0
    try Self.check(
      git_graph_ahead_behind(
        &ahead, &behind, repository, git_reference_target(branch), git_object_id(commit)))
    guard behind > 0 else { return }
    guard ahead == 0 else {
      throw LibGit2Error(
        code: GIT_ENONFASTFORWARD.rawValue, message: "Not possible to fast-forward")
    }

    try checkoutFiles(of: commit)
    let moved = try Self.make {
      git_reference_set_target(&$0, branch, git_object_id(commit), "pull --ff-only: Fast-forward")
    }
    git_reference_free(moved)
  }
}

/// What to push or fetch, and where.
struct Transfer {
  /// These are empty for a fetch of what the remote is configured to.
  let refspecs: [String]
  /// The name of the remote.
  let remote: String
  let url: URL?

  /// The URL of the remote when it is one that credentials can be given to.
  var loginURL: URL? { url?.loginURL }
}

extension URL {
  /// This, when it is one that credentials can be given to.
  var loginURL: URL? {
    guard let scheme = scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
    return self
  }
}

extension git_status_entry {
  /// The line for this in `git status --porcelain`.
  fileprivate var porcelain: String {
    func has(_ flag: git_status_t) -> Bool { status.rawValue & flag.rawValue != 0 }
    func letter(_ letters: [(git_status_t, String)]) -> String {
      letters.first { has($0.0) }?.1 ?? " "
    }

    let delta = (index_to_workdir ?? head_to_index)?.pointee
    let path = delta?.new_file.path.map { String(cString: $0) } ?? ""
    guard !has(GIT_STATUS_CONFLICTED) else { return "UU \(path)" }

    let index = letter([
      (GIT_STATUS_INDEX_RENAMED, "R"), (GIT_STATUS_INDEX_NEW, "A"), (GIT_STATUS_INDEX_DELETED, "D"),
      (GIT_STATUS_INDEX_TYPECHANGE, "T"), (GIT_STATUS_INDEX_MODIFIED, "M"),
    ])
    let workingTree = letter([
      (GIT_STATUS_WT_DELETED, "D"), (GIT_STATUS_WT_TYPECHANGE, "T"), (GIT_STATUS_WT_MODIFIED, "M"),
    ])
    if has(GIT_STATUS_INDEX_RENAMED), let old = head_to_index?.pointee.old_file.path {
      return "\(index)\(workingTree) \(String(cString: old)) -> \(path)"
    }
    return "\(index)\(workingTree) \(path)"
  }
}
