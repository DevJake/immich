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
