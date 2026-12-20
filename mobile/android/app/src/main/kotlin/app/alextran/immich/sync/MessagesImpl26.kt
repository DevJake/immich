package app.alextran.immich.sync

import android.content.Context


class NativeSyncApiImpl26(context: Context) : NativeSyncApiImplBase(context), NativeSyncApi {
  override fun shouldFullSync(callback: (Result<Boolean>) -> Unit) {
    runSync(callback) { shouldFullSync() }
  }

  private fun shouldFullSync(): Boolean {
    return true
  }

  override fun checkpointSync() {
  }

  override fun clearSyncCheckpoint() {
  }

  override fun getMediaChanges(callback: (Result<SyncDelta>) -> Unit) {
    runSync(callback) { getMediaChanges() }
  }

  private fun getMediaChanges(): SyncDelta {
    throw IllegalStateException("Method not supported on this Android version.")
  }

  override fun getTrashedAssets(): Map<String, List<PlatformAsset>> {
    return emptyMap()
  }
}
