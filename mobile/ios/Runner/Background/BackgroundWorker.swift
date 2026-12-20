import BackgroundTasks
import Flutter

enum BackgroundTaskType { case refresh, processing }


class BackgroundWorker: BackgroundWorkerBgHostApi {
  private let taskType: BackgroundTaskType
  private let maxSeconds: Int?
  private let completionHandler: (_ success: Bool) -> Void
  
  private let engine = FlutterEngine(name: "BackgroundImmich")
  
  private var flutterApi: BackgroundWorkerFlutterApi?
  
  private var isComplete = false
  
  init(taskType: BackgroundTaskType, maxSeconds: Int?, completionHandler: @escaping (_ success: Bool) -> Void) {
    self.taskType = taskType
    self.maxSeconds = maxSeconds
    self.completionHandler = completionHandler
    self.flutterApi = nil
  }
  
  func run() {
    let isRunning = engine.run(
      withEntrypoint: "backgroundSyncNativeEntrypoint",
      libraryURI: "package:immich_mobile/domain/services/background_worker.service.dart"
    )
    
    if !isRunning {
      complete(success: false)
      return
    }
    
    GeneratedPluginRegistrant.register(with: engine)
    AppDelegate.registerPlugins(with: engine, messenger: engine.binaryMessenger)
    flutterApi = BackgroundWorkerFlutterApi(binaryMessenger: engine.binaryMessenger)
    BackgroundWorkerBgHostApiSetup.setUp(binaryMessenger: engine.binaryMessenger, api: self)
    
    if maxSeconds != nil {
        Timer.scheduledTimer(withTimeInterval: TimeInterval(maxSeconds!), repeats: false) { _ in
          self.close()
        }
    }
  }
  
  func onInitialized() throws {
    flutterApi?.onIosUpload(isRefresh: self.taskType == .refresh, maxSeconds: maxSeconds.map { Int64($0) }, completion: { result in
      self.handleHostResult(result: result)
    })
  }
  
  func close() {
    if isComplete {
      return
    }

    flutterApi?.cancel { result in
      self.complete(success: false)
    }
  }

  
  private func handleHostResult(result: Result<Void, PigeonError>) {
    switch result {
      case .success(): self.complete(success: true)
      case .failure(_): self.close()
    }
  }

  private func complete(success: Bool) {
    if(isComplete) {
      return
    }
    
    isComplete = true
    AppDelegate.cancelPlugins(with: engine)
    engine.destroyContext()
    flutterApi = nil
    completionHandler(success)
  }
}
