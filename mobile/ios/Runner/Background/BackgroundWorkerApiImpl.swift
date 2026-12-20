import BackgroundTasks
import UIKit

class BackgroundWorkerApiImpl: BackgroundWorkerFgHostApi {

  func enable() throws {
    BackgroundWorkerApiImpl.scheduleRefreshWorker()
    BackgroundWorkerApiImpl.scheduleProcessingWorker()
    print("BackgroundWorkerApiImpl:enable Background worker scheduled")
  }

  func configure(settings: BackgroundWorkerSettings) throws {
  }

  func saveNotificationMessage(title: String, body: String) throws {
  }

  func disable() throws {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BackgroundWorkerApiImpl.refreshTaskID);
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BackgroundWorkerApiImpl.processingTaskID);
    print("BackgroundWorkerApiImpl:disableUploadWorker Disabled background workers")
  }

  func wasLaunchedInBackground() throws -> Bool {
    return BackgroundWorkerApiImpl.launchedInBackground
  }

  func canBackUpNow() throws -> Bool {
    if #available(iOS 26.0, *) {
      return BackgroundUploadPolicy.continuedTaskIdentifier(in: BackgroundWorkerApiImpl.taskIDs, uniqueId: "") != nil
    }
    return false
  }

  func backUpNow() throws {
    if #available(iOS 26.0, *) {
      try BackgroundWorkerApiImpl.submitContinuedBackup()
    }
  }

  func freeTempBytes() throws -> Int64? {
    let values = try? URL(fileURLWithPath: NSTemporaryDirectory())
      .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return values?.volumeAvailableCapacityForImportantUsage
  }

  func claimForegroundBackup() throws -> Bool {
    return BackupOwnership.shared.claimForeground()
  }

  func releaseForegroundBackup() throws {
    BackupOwnership.shared.releaseForeground()
  }

  func backupDeviceConditions() throws -> BackupDeviceConditions {
    return BackupDeviceConditions(
      backgroundRefreshAvailable: UIApplication.shared.backgroundRefreshStatus == .available,
      lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
    )
  }

  private static var launchedInBackground = false
  private static let taskIDs = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as! [String]
  private static let refreshTaskID = taskIDs.first { $0.hasSuffix(".refreshUpload") }!
  private static let processingTaskID = taskIDs.first { $0.hasSuffix(".processingUpload") }!
  private static let taskSemaphore = DispatchSemaphore(value: 1)
  private static let continuedTaskTitle = "Immich backup"
  private static let continuedTaskSubtitle = "Preparing photos and videos"
  private static let foregroundHandOverSeconds = 10.0

  public static func registerBackgroundWorkers() {
      BGTaskScheduler.shared.register(
          forTaskWithIdentifier: processingTaskID, using: nil) { task in
          launchedInBackground = true
          if task is BGProcessingTask {
            handleBackgroundProcessing(task: task as! BGProcessingTask)
          }
      }

      BGTaskScheduler.shared.register(
          forTaskWithIdentifier: refreshTaskID, using: nil) { task in
          launchedInBackground = true
          if task is BGAppRefreshTask {
            handleBackgroundRefresh(task: task as! BGAppRefreshTask)
          }
      }
  }

  public static func runForIntent() async -> Bool {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        guard taskSemaphore.wait(timeout: .now()) == .success else {
          continuation.resume(returning: false)
          return
        }
        guard BackupOwnership.shared.claimBackground() else {
          taskSemaphore.signal()
          print("Back up now intent skipped: the app is already backing up")
          continuation.resume(returning: true)
          return
        }
        let isSuccess = runWorker(
          taskType: .refresh,
          maxSeconds: BackgroundUploadPolicy.intentSeconds,
          progressHandler: nil
        ) { _ in }
        print("Back up now intent completed with success: \(isSuccess)")
        continuation.resume(returning: isSuccess)
      }
    }
  }

  private static func scheduleRefreshWorker() {
    let backgroundRefresh = BGAppRefreshTaskRequest(identifier: refreshTaskID)
      backgroundRefresh.earliestBeginDate = Date(timeIntervalSinceNow: 5 * 60)

      do {
          try BGTaskScheduler.shared.submit(backgroundRefresh)
      } catch {
          print("Could not schedule the refresh upload task \(error.localizedDescription)")
      }
  }

  private static func scheduleProcessingWorker() {
    let backgroundProcessing = BGProcessingTaskRequest(identifier: processingTaskID)

    backgroundProcessing.requiresNetworkConnectivity = true
    backgroundProcessing.requiresExternalPower = true
    backgroundProcessing.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)

    do {
        try BGTaskScheduler.shared.submit(backgroundProcessing)
    } catch {
        print("Could not schedule the processing upload task \(error.localizedDescription)")
    }
  }

  @available(iOS 26.0, *)
  private static func submitContinuedBackup() throws {
    guard let identifier = BackgroundUploadPolicy.continuedTaskIdentifier(in: taskIDs, uniqueId: UUID().uuidString) else {
      return
    }
    BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
      guard let continuedTask = task as? BGContinuedProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      handleContinuedProcessing(task: continuedTask)
    }
    let request = BGContinuedProcessingTaskRequest(
      identifier: identifier,
      title: continuedTaskTitle,
      subtitle: continuedTaskSubtitle
    )
    try BGTaskScheduler.shared.submit(request)
  }

  @available(iOS 26.0, *)
  private static func handleContinuedProcessing(task: BGContinuedProcessingTask) {
    task.progress.totalUnitCount = 1
    task.progress.completedUnitCount = 0
    guard taskSemaphore.wait(timeout: .now() + 30) == .success else {
      task.setTaskCompleted(success: false)
      return
    }
    guard claimBackgroundWhenForegroundLetsGo() else {
      taskSemaphore.signal()
      task.setTaskCompleted(success: false)
      return
    }
    runBackgroundWorker(task: task, taskType: .processing, maxSeconds: nil) { completed, total in
      let units = BackgroundUploadPolicy.progressUnits(completed: completed, total: total)
      task.progress.totalUnitCount = units.total
      task.progress.completedUnitCount = units.completed
    }
  }

  private static func claimBackgroundWhenForegroundLetsGo() -> Bool {
    let deadline = Date(timeIntervalSinceNow: foregroundHandOverSeconds)
    while !BackupOwnership.shared.claimBackground() {
      if Date() >= deadline {
        return false
      }
      Thread.sleep(forTimeInterval: 0.25)
    }
    return true
  }

  private static func handleBackgroundRefresh(task: BGAppRefreshTask) {
    scheduleRefreshWorker()
    guard taskSemaphore.wait(timeout: .now()) == .success else {
      task.setTaskCompleted(success: false)
      return
    }
    guard BackupOwnership.shared.claimBackground() else {
      taskSemaphore.signal()
      task.setTaskCompleted(success: true)
      return
    }
    runBackgroundWorker(task: task, taskType: .refresh, maxSeconds: 20)
  }

  private static func handleBackgroundProcessing(task: BGProcessingTask) {
    scheduleProcessingWorker()
    taskSemaphore.wait()
    guard BackupOwnership.shared.claimBackground() else {
      taskSemaphore.signal()
      task.setTaskCompleted(success: true)
      return
    }
    runBackgroundWorker(task: task, taskType: .processing, maxSeconds: nil)
  }

  private static func runBackgroundWorker(
    task: BGTask,
    taskType: BackgroundTaskType,
    maxSeconds: Int?,
    progressHandler: ((_ completed: Int64, _ total: Int64) -> Void)? = nil
  ) {
    let isSuccess = runWorker(taskType: taskType, maxSeconds: maxSeconds, progressHandler: progressHandler) { expire in
      task.expirationHandler = expire
    }
    task.setTaskCompleted(success: isSuccess)
    print("Background task completed with success: \(isSuccess)")
  }

  private static func runWorker(
    taskType: BackgroundTaskType,
    maxSeconds: Int?,
    progressHandler: ((_ completed: Int64, _ total: Int64) -> Void)?,
    onExpiration: (@escaping () -> Void) -> Void
  ) -> Bool {
    defer {
      BackupOwnership.shared.releaseBackground()
      taskSemaphore.signal()
    }
    let semaphore = DispatchSemaphore(value: 0)
    var isSuccess = true

    let backgroundWorker = BackgroundWorker(
      taskType: taskType,
      maxSeconds: maxSeconds,
      progressHandler: progressHandler
    ) { success in
      isSuccess = success
      semaphore.signal()
    }

    onExpiration {
      DispatchQueue.main.async {
        backgroundWorker.close()
      }
      isSuccess = false

      Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { _ in
        semaphore.signal()
      }
    }

    DispatchQueue.main.async {
      backgroundWorker.run()
    }

    semaphore.wait()
    return isSuccess
  }
}
