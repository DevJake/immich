package app.alextran.immich

import android.graphics.Bitmap
import java.nio.ByteBuffer

object NativeImage {
  init {
    System.loadLibrary("native_core_ffi")
  }

  @JvmStatic
  external fun rotate(bitmap: Bitmap, orientation: Int, outInfo: IntArray): Long

  @JvmStatic
  external fun convert1010102(bitmap: Bitmap, outInfo: IntArray): Long

  @JvmStatic
  external fun decode(
    address: Long,
    length: Int,
    targetWidth: Int,
    targetHeight: Int,
    maxPixelSize: Int,
    cancelled: ByteBuffer,
    outInfo: IntArray
  ): Long

  @JvmStatic
  external fun cancel(cancelled: ByteBuffer)
}
