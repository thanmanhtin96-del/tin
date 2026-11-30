package com.example.xiaomi15_mini_budget

import android.app.WallpaperManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import android.os.ParcelFileDescriptor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.example.xiaomi_mini_budget/native"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDataDir" -> {
                    result.success(applicationContext.filesDir.absolutePath)
                }
                "applyMiniCardToLockScreen" -> {
                    val cardPath = call.argument<String>("cardPath")
                    val bgPath = call.argument<String>("bgPath")
                    val posXRatio = call.argument<Double>("posXRatio") ?: 0.5
                    val posYRatio = call.argument<Double>("posYRatio") ?: 0.72
                    if (cardPath != null) {
                        val res = compositeAndSetLockScreen(cardPath, bgPath, posXRatio.toFloat(), posYRatio.toFloat())
                        result.success(res)
                    } else {
                        result.error("INVALID", "cardPath is null", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun getCurrentLockOrSystemWallpaper(): Bitmap? {
        val wm = WallpaperManager.getInstance(applicationContext)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                val pfd: ParcelFileDescriptor? = wm.getWallpaperFile(WallpaperManager.FLAG_LOCK)
                    ?: wm.getWallpaperFile(WallpaperManager.FLAG_SYSTEM)
                if (pfd != null) {
                    val bmp = BitmapFactory.decodeFileDescriptor(pfd.fileDescriptor)
                    pfd.close()
                    if (bmp != null) return bmp
                }
            } catch (_: Exception) {}
        }
        try {
            val d = wm.drawable
            if (d is BitmapDrawable && d.bitmap != null) {
                return d.bitmap
            }
        } catch (_: Exception) {}
        return null
    }

    private fun compositeAndSetLockScreen(
        cardImagePath: String,
        customBgPath: String?,
        posXRatio: Float,
        posYRatio: Float
    ): Map<String, Any> {
        return try {
            val cardFile = File(cardImagePath)
            if (!cardFile.exists()) {
                return mapOf("ok" to false, "msg" to "Không tìm thấy ảnh khung thẻ")
            }
            val cardBmp = BitmapFactory.decodeFile(cardFile.absolutePath)
                ?: return mapOf("ok" to false, "msg" to "Lỗi giải mã ảnh thẻ")

            val targetW = 1200
            val targetH = 2670

            var baseBmp: Bitmap? = null
            if (!customBgPath.isNullOrEmpty() && File(customBgPath).exists()) {
                baseBmp = BitmapFactory.decodeFile(customBgPath)
            }
            if (baseBmp == null) {
                baseBmp = getCurrentLockOrSystemWallpaper()
            }

            val output = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(output)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

            if (baseBmp != null) {
                val scale = maxOf(
                    targetW.toFloat() / baseBmp.width.toFloat(),
                    targetH.toFloat() / baseBmp.height.toFloat()
                )
                val scaledW = baseBmp.width * scale
                val scaledH = baseBmp.height * scale
                val left = (targetW - scaledW) / 2f
                val top = (targetH - scaledH) / 2f
                canvas.drawBitmap(baseBmp, null, RectF(left, top, left + scaledW, top + scaledH), paint)
            } else {
                canvas.drawColor(0xFF0A0D14.toInt())
            }

            // Kích thước khung cố định 4cm x 3cm trên màn hình Xiaomi 15 (~460 ppi -> 724 x 543 px)
            val cardW = 724f
            val cardH = 543f
            val drawLeft = ((targetW - cardW) * posXRatio).coerceIn(24f, targetW - cardW - 24f)
            val drawTop = ((targetH - cardH) * posYRatio).coerceIn(120f, targetH - cardH - 80f)

            canvas.drawBitmap(
                cardBmp,
                null,
                RectF(drawLeft, drawTop, drawLeft + cardW, drawTop + cardH),
                paint
            )

            val wm = WallpaperManager.getInstance(applicationContext)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                wm.setBitmap(output, null, true, WallpaperManager.FLAG_LOCK)
            } else {
                wm.setBitmap(output)
            }

            val usedOriginalBg = baseBmp != null
            mapOf(
                "ok" to true,
                "usedBg" to usedOriginalBg,
                "msg" to if (usedOriginalBg)
                    "Đã cập nhật khung 4x3cm lên hình nền khóa!"
                else
                    "Đã cập nhật khung 4x3cm (Hãy chọn ảnh nền gốc trong app nếu HyperOS ẩn nền cũ)"
            )
        } catch (e: Exception) {
            e.printStackTrace()
            mapOf("ok" to false, "msg" to "Lỗi: ${e.message}")
        }
    }
}
