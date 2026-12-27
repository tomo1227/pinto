import os

/// The state of hold model preparation, shared by the worker and the editor.
final class HoldModelProgress: Sendable {
  enum Phase: Equatable {
    case downloading(Double)
    case warmingUp
  }

  private struct State {
    var warmingUp = false
    var fraction: (@Sendable () -> Double)?
    var skipRequested = false
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  var phase: Phase? {
    let current = state.withLock { $0 }
    if current.warmingUp { return .warmingUp }
    return current.fraction.map { .downloading(min(1, max(0, $0()))) }
  }

  var skipRequested: Bool { state.withLock { $0.skipRequested } }

  func beginDownload(fraction: @escaping @Sendable () -> Double) {
    state.withLock {
      $0.warmingUp = false
      $0.fraction = fraction
    }
  }

  func beginWarmUp() {
    state.withLock {
      $0.warmingUp = true
      $0.fraction = nil
    }
  }

  func end() {
    state.withLock {
      $0.warmingUp = false
      $0.fraction = nil
    }
  }

  func beginWaiting() { state.withLock { $0.skipRequested = false } }
  func skipWaiting() { state.withLock { $0.skipRequested = true } }
}
