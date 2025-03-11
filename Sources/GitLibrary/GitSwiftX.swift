//
//  GitSwiftX.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 3/11/25.
//

import Foundation
import SwiftGitX

struct GitSwiftX: Git {
  private let repository: Repository

  init(directory: URL) throws {
    try SwiftGitX.initialize()

    self.repository = try Repository.open(at: directory)
  }

  //  deinit {
  //    let _ = try? SwiftGitX.shutdown()
  //  }

  func status() async throws -> [String] {
    //    let entries = try repository.status()
    []
  }

  func checkout(commit: String) async throws {
    //    try repository.c
  }

  func add(_ filename: String) async throws {
    try repository.add(path: filename)
  }

  func commit(_ message: String) async throws {
    try repository.commit(message: message)
  }

  func tag(_ name: String) async throws {
    //    try repository.tag.
  }

  func push() async throws {
    try await repository.push()
  }

  func pushTags() async throws {

  }

  func gc() async throws {

  }

  func diff() async throws {
    //    try repository.diff()
  }

  func tags() async throws -> [String] {
    try repository.tag.list().map { $0.fullName }
  }

  func show(commit: String, path: String) async throws -> Data {
    //    let blob : Blob = try repository.show(id: OID.init(hex: commit))
    Data()
  }

  func createBranch(named name: String, initialCommit: String) async throws {
    //    try repository.branch.create(named: name, target: <#T##Commit#>)
  }

  func describeTag() async throws -> String? {
    try repository.tag.list().first?.fullName
  }
}
