package app.alextran.immich

import android.app.Application
import android.os.Handler
import android.os.Looper
import app.alextran.immich.background.BackgroundEngineLock
import app.alextran.immich.background.BackgroundWorkerApiImpl

class ImmichApp : Application() {
  override fun onCreate() {
    super.onCreate()
    Handler(Looper.getMainLooper()).postDelayed({
      if (BackgroundEngineLock.connectEngines > 0) return@postDelayed
      BackgroundWorkerApiImpl.enqueueBackgroundWorker(this)
    }, 15000)
  }
}
