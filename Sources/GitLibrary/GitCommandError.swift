//
//  GitCommandError.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation

/// A git command that failed: what it was, how it exited, and what git said about it on its
/// standard error. Its description is the whole story, such as
/// `git push failed (push(128)): fatal: unable to access '…': Could not resolve host: github.com`.
public struct GitCommandError: Error, CustomStringConvertible, LocalizedError {
  /// The arguments given to git, or for `Implementation.inProcess`, those of the same git command.
  public let arguments: [String]
  /// The exit status of git, or for `Implementation.inProcess`, the error code of libgit2.
  public let status: Int32
  /// What git wrote to its standard error, or empty when it was not captured. For
  /// `Implementation.inProcess`, the error message of libgit2.
  public let standardError: String
  /// The error of the command, such as `push(128)`.
  public let error: any Error

  init(arguments: [String], status: Int32, standardError: String, error: any Error) {
    self.arguments = arguments
    self.status = status
    self.standardError = standardError
    self.error = error
  }

  public var description: String {
    let command = (["git"] + arguments).joined(separator: " ")
    let message = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !message.isEmpty else { return "\(command) failed (\(error))" }
    return "\(command) failed (\(error)): \(message)"
  }

  public var errorDescription: String? { description }
}
