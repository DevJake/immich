import AppIntents

@available(iOS 16.0, *)
struct BackupNowIntent: AppIntent {
  static let title: LocalizedStringResource = "Back up now"
  @available(iOS, introduced: 16.0, deprecated: 26.0)
  static var openAppWhenRun: Bool { false }

  @available(iOS 26.0, *)
  static var supportedModes: IntentModes { .background }

  func perform() async throws -> some IntentResult {
    _ = await BackgroundWorkerApiImpl.runForIntent()
    return .result()
  }
}

@available(iOS 17.0, *)
struct BackupShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: BackupNowIntent(),
      phrases: [
        "Back up with \(.applicationName)",
        "Back up photos with \(.applicationName)",
      ],
      shortTitle: "Back up now",
      systemImageName: "icloud.and.arrow.up"
    )
  }
}
