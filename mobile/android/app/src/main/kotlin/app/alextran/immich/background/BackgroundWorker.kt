package app.alextran.immich.background

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.work.ForegroundInfo
import androidx.work.ListenableWorker
import androidx.work.WorkerParameters
import app.alextran.immich.MainActivity
import app.alextran.immich.R
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.loader.FlutterLoader
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

private const val TAG = "BackgroundWorker"

class BackgroundWorker(context: Context, params: WorkerParameters) :
  ListenableWorker(context, params), BackgroundWorkerBgHostApi {
  private val ctx: Context = context.applicationContext

  private var loader: FlutterLoader = FlutterInjector.instance().flutterLoader()

  private var engine: FlutterEngine? = null

  private var flutterApi: BackgroundWorkerFlutterApi? = null

  private val completionHandler: SettableFuture<Result> = SettableFuture.create()

  private var isComplete = false

  private val notificationManager =
    ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

  private var foregroundFuture: ListenableFuture<Void>? = null

  companion object {
    private const val NOTIFICATION_CHANNEL_ID = "immich::background_worker::notif"
    private const val NOTIFICATION_ID = 100
    private val activeWorker = AtomicReference<BackgroundWorker?>(null)
  }

  override fun startWork(): ListenableFuture<Result> {
    if (!activeWorker.compareAndSet(null, this)) {
      Log.i(TAG, "Another background worker is running, skipping")
      return Futures.immediateFuture(Result.success())
    }

    if (BackgroundWorkerPreferences(ctx).isLocked() && BackgroundEngineLock.connectEngines > 0) {
      Log.i(TAG, "Foreground engine active, skipping background worker")
      activeWorker.compareAndSet(this, null)
      return Futures.immediateFuture(Result.success())
    }

    try {
      Log.i(TAG, "Starting background upload worker")

      if (!loader.initialized()) {
        loader.startInitialization(ctx)
      }

      val notificationChannel = NotificationChannel(
        NOTIFICATION_CHANNEL_ID,
        ctx.getString(R.string.background_worker_notification_channel_name),
        NotificationManager.IMPORTANCE_LOW
      )
      notificationManager.createNotificationChannel(notificationChannel)
      val notificationConfig = BackgroundWorkerPreferences(ctx).getNotificationConfig()
      showNotification(notificationConfig.first, notificationConfig.second)

      loader.ensureInitializationCompleteAsync(ctx, null, Handler(Looper.getMainLooper())) {
        if (isStopped || isComplete) {
          return@ensureInitializationCompleteAsync
        }

        engine = FlutterEngine(ctx)
        FlutterEngineCache.getInstance().put(BackgroundWorkerApiImpl.ENGINE_CACHE_KEY, engine!!)

        MainActivity.registerPlugins(ctx, engine!!)
        flutterApi =
          BackgroundWorkerFlutterApi(binaryMessenger = engine!!.dartExecutor.binaryMessenger)
        BackgroundWorkerBgHostApi.setUp(
          binaryMessenger = engine!!.dartExecutor.binaryMessenger,
          api = this
        )

        engine!!.dartExecutor.executeDartEntrypoint(
          DartExecutor.DartEntrypoint(
            loader.findAppBundlePath(),
            "package:immich_mobile/domain/services/background_worker.service.dart",
            "backgroundSyncNativeEntrypoint"
          )
        )
      }

      return completionHandler
    } catch (error: Throwable) {
      activeWorker.compareAndSet(this, null)
      throw error
    }
  }

  override fun onInitialized() {
    flutterApi?.onAndroidUpload(maxMinutesArg = 20) { handleHostResult(it) }
  }

  private fun showNotification(title: String, content: String) {
    val notification = NotificationCompat.Builder(applicationContext, NOTIFICATION_CHANNEL_ID)
      .setSmallIcon(R.drawable.notification_icon)
      .setOnlyAlertOnce(true)
      .setOngoing(true)
      .setTicker(title)
      .setContentTitle(title)
      .setContentText(content)
      .build()

    if (isIgnoringBatteryOptimizations()) {
      foregroundFuture = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
        setForegroundAsync(
          ForegroundInfo(
            NOTIFICATION_ID,
            notification,
            FOREGROUND_SERVICE_TYPE_DATA_SYNC
          )
        )
      } else {
        setForegroundAsync(ForegroundInfo(NOTIFICATION_ID, notification))
      }
    } else {
      notificationManager.notify(NOTIFICATION_ID, notification)
    }
  }

  override fun reportProgress(completed: Long, total: Long) {}

  override fun close() {
    if (isComplete) {
      return
    }

    val api = flutterApi
    if (api == null) {
      Handler(Looper.getMainLooper()).postAtFrontOfQueue {
        complete(Result.failure())
      }
      return
    }

    Handler(Looper.getMainLooper()).postAtFrontOfQueue {
      api.cancel {
        complete(Result.failure())
      }
    }

    waitForForegroundPromotion()

    Handler(Looper.getMainLooper()).postDelayed({
      complete(Result.failure())
    }, 5000)
  }

  override fun onStopped() {
    Log.d(TAG, "About to stop BackupWorker")
    close()
  }

  private fun handleHostResult(result: kotlin.Result<Boolean>) {
    if (isComplete) {
      return
    }

    result.fold(
      onSuccess = { needsRetry ->
        if (needsRetry && !tags.contains(BackgroundWorkerApiImpl.RETRY_TAG)) {
          BackgroundWorkerApiImpl.enqueueBackgroundWorkerWhenConnected(ctx)
          complete(Result.success())
        } else {
          complete(if (needsRetry) Result.retry() else Result.success())
        }
      },
      onFailure = { _ -> onStopped() }
    )
  }

  private fun complete(success: Result) {
    Log.d(TAG, "About to complete BackupWorker with result: $success")
    isComplete = true
    if (engine != null) {
      MainActivity.cancelPlugins(engine!!)
    }
    engine?.destroy()
    engine = null
    flutterApi = null
    notificationManager.cancel(NOTIFICATION_ID)
    FlutterEngineCache.getInstance().remove(BackgroundWorkerApiImpl.ENGINE_CACHE_KEY)
    activeWorker.compareAndSet(this, null)
    waitForForegroundPromotion()
    completionHandler.set(success)
  }

  private fun isIgnoringBatteryOptimizations(): Boolean {
    val powerManager = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
    return powerManager.isIgnoringBatteryOptimizations(ctx.packageName)
  }

  private fun waitForForegroundPromotion() {
    val foregroundFuture = this.foregroundFuture
    if (foregroundFuture != null && !foregroundFuture.isCancelled && !foregroundFuture.isDone) {
      try {
        foregroundFuture.get(500, TimeUnit.MILLISECONDS)
      } catch (e: Exception) {
      }
    }
  }
}
