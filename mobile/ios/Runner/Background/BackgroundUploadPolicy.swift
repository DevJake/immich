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
