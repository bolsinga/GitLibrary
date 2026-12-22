//
//  QueueExecutor.swift
//  GitLibrary
//
//  Created by Greg Bolsinga on 12/22/26.
//

import Foundation

/// Runs an actor on a dispatch queue of its own, so that it may block without holding up one of
/// Swift Concurrency's threads.
///
/// On Apple platforms `DispatchSerialQueue` does this, but Linux does not have it.
final class QueueExecutor: SerialExecutor {
  private let queue: DispatchQueue

  init(label: String) {
    self.queue = DispatchQueue(label: label)
  }

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    queue.async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
  }
}
