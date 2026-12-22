struct SyncReadPosition<Position> {
  private var scanStart: Position?

  mutating func beginScan(at position: Position?) {
    scanStart = position
  }

  mutating func finishScan(now: Position?) -> Position? {
    defer { scanStart = nil }
    return scanStart ?? now
  }
}
