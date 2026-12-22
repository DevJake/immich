import BackgroundTasks
import Flutter

enum BackgroundTaskType { case refresh, processing }


class BackgroundWorker: BackgroundWorkerBgHostApi {
  private let taskType: BackgroundTaskType
  private let maxSeconds: Int?
  private let progressHandler: ((_ completed: Int64, _ total: Int64) -> Void)?
  
  private let engine = FlutterEngine(name: "BackgroundImmich")
  
  private var flutterApi: BackgroundWorkerFlutterApi?
  
  private let lifecycle: BackgroundRun
  
  init(
    taskType: BackgroundTaskType,
    maxSeconds: Int?,
    progressHandler: ((_ completed: Int64, _ total: Int64) -> Void)? = nil,
    completionHandler: @escaping (_ success: Bool) -> Void
  ) {
    self.taskType = taskType
    self.maxSeconds = maxSeconds
    self.progressHandler = progressHandler
    self.flutterApi = nil
    let engine = self.engine
    self.lifecycle = BackgroundRun { success in
      AppDelegate.cancelPlugins(with: engine)
      engine.destroyContext()
      completionHandler(success)
    }
  }
  
  func run() {
    if lifecycle.hasEnded {
      return
    }

    let isRunning = engine.run(
      withEntrypoint: "backgroundSyncNativeEntrypoint",
      libraryURI: "package:immich_mobile/domain/services/background_worker.service.dart"
    )
    
    if !isRunning {
      lifecycle.end(success: false)
      return
    }
    
    GeneratedPluginRegistrant.register(with: engine)
    AppDelegate.registerPlugins(with: engine, messenger: engine.binaryMessenger)
    flutterApi = BackgroundWorkerFlutterApi(binaryMessenger: engine.binaryMessenger)
    BackgroundWorkerBgHostApiSetup.setUp(binaryMessenger: engine.binaryMessenger, api: self)
    
    if maxSeconds != nil {
        Timer.scheduledTimer(withTimeInterval: TimeInterval(maxSeconds!), repeats: false) { _ in
          self.close(graceSeconds: BackgroundRun.timeLimitGraceSeconds)
        }
    }
  }
  
  func onInitialized() throws {
    flutterApi?.onIosUpload(isRefresh: self.taskType == .refresh, maxSeconds: maxSeconds.map { Int64($0) }, completion: { result in
      self.handleHostResult(result: result)
    })
  }
  
  func reportProgress(completed: Int64, total: Int64) throws {
    progressHandler?(completed, total)
  }

  func close() {
    close(graceSeconds: BackgroundRun.expiryGraceSeconds)
  }

  private func close(graceSeconds: Double) {
    lifecycle.close(graceSeconds: graceSeconds) { onCancelled in
      flutterApi?.cancel { _ in onCancelled() }
    }
  }

  private func handleHostResult(result: Result<Void, PigeonError>) {
    switch result {
      case .success(): lifecycle.end(success: true)
      case .failure(_): close()
    }
  }
}
