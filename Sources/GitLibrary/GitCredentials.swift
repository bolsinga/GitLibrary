//
//  GitCredentials.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation

/// What to log in to a remote with. For many hosts, such as GitHub, the password is an access token.
public struct GitCredentials: Sendable {
  public let username: String
  public let password: String

  public init(username: String, password: String) {
    self.username = username
    self.password = password
  }

  /// Gives the credentials for the remote at a URL, or nil when there are none.
  public typealias Provider = @Sendable (URL) async throws -> GitCredentials?
}

extension GitCredentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  /// Leaves out the password, so that it does not end up in a log.
  public var description: String { "GitCredentials(username: \(username))" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: ["username": username]) }
}
