import Foundation

enum BackgroundUploadPolicy {
  static let intentSeconds = 25
  static let continuedTaskWildcard = ".backupNow.*"

  static func continuedTaskIdentifier(in permitted: [String], uniqueId: String) -> String? {
    guard let pattern = permitted.first(where: { $0.hasSuffix(continuedTaskWildcard) }) else {
      return nil
    }
    return String(pattern.dropLast()) + uniqueId
  }

  static func progressUnits(completed: Int64, total: Int64) -> (completed: Int64, total: Int64) {
    let shownTotal = max(total, 1)
    return (min(max(completed, 0), shownTotal), shownTotal)
  }
}

final class BackgroundRun {
  static let expiryGraceSeconds = 2.0
  static let timeLimitGraceSeconds = 4.0

  private let lock = NSLock()
  private var onEnd: ((_ success: Bool) -> Void)?

  init(onEnd: @escaping (_ success: Bool) -> Void) {
    self.onEnd = onEnd
  }

  var hasEnded: Bool {
    lock.lock()
    defer { lock.unlock() }
    return onEnd == nil
  }

  func end(success: Bool) {
    lock.lock()
    let onEnd = self.onEnd
    self.onEnd = nil
    lock.unlock()
    onEnd?(success)
  }

  func close(
    graceSeconds: Double = BackgroundRun.expiryGraceSeconds,
    cancel: (_ onCancelled: @escaping () -> Void) -> Void
  ) {
    if hasEnded {
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + graceSeconds) {
      self.end(success: false)
    }
    cancel { self.end(success: false) }
  }
}

final class BackupOwnership {
  static let shared = BackupOwnership()

  private let lock = NSLock()
  private var foregroundActive = false
  private var backgroundRuns = 0

  func claimForeground() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if backgroundRuns > 0 {
      return false
    }
    foregroundActive = true
    return true
  }

  func releaseForeground() {
    lock.lock()
    defer { lock.unlock() }
    foregroundActive = false
  }

  func claimBackground() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if foregroundActive {
      return false
    }
    backgroundRuns += 1
    return true
  }

  func releaseBackground() {
    lock.lock()
    defer { lock.unlock() }
    backgroundRuns = max(0, backgroundRuns - 1)
  }
}
