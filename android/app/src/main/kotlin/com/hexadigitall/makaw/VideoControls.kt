package com.hexadigitall.makaw

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioManager
import android.os.Build
import android.util.Rational
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Each player controls its own Activity window. */
internal fun Activity.bindVideoControls(flutterEngine: FlutterEngine): MethodChannel {
    val videoChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.hexadigitall.makaw/video_control")
    videoChannel.setMethodCallHandler { call, result ->
        val audioMgr = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        when (call.method) {
            "getMaxVolume" -> {
                result.success(audioMgr.getStreamMaxVolume(AudioManager.STREAM_MUSIC))
            }
            "getVolume" -> {
                result.success(audioMgr.getStreamVolume(AudioManager.STREAM_MUSIC))
            }
            "setVolume" -> {
                val vol = (call.argument<Number>("volume")?.toInt()) ?: 0
                val maxVol = audioMgr.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                audioMgr.setStreamVolume(AudioManager.STREAM_MUSIC, vol.coerceIn(0, maxVol), 0)
                result.success(true)
            }
            "getScreenBrightness" -> {
                val lp = window.attributes
                val brightness = if (lp.screenBrightness < 0) 0.5f else lp.screenBrightness
                result.success(brightness.toDouble())
            }
            "setScreenBrightness" -> {
                val brightness = (call.argument<Number>("brightness")?.toFloat()) ?: 0.5f
                val lp = window.attributes
                lp.screenBrightness = brightness.coerceIn(0.01f, 1.0f)
                window.attributes = lp
                result.success(true)
            }
            "setKeepScreenOn" -> {
                val keep = call.argument<Boolean>("keep") ?: true
                runOnUiThread {
                    if (keep) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                result.success(true)
            }
            "isPiPSupported" -> {
                val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                result.success(supported)
            }
            "isInPiP" -> {
                val inPiP = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
                result.success(inPiP)
            }
            "enterPiP" -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                    !packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                ) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                val rawW = (call.argument<Number>("aspectW")?.toDouble() ?: 16.0).coerceAtLeast(1.0)
                val rawH = (call.argument<Number>("aspectH")?.toDouble() ?: 9.0).coerceAtLeast(1.0)
                val ratio = (rawW / rawH).coerceIn(0.42, 2.38)
                val rational = Rational((ratio * 100).toInt().coerceIn(42, 238), 100)
                runOnUiThread {
                    try {
                        val params = PictureInPictureParams.Builder()
                            .setAspectRatio(rational)
                            .build()
                        val ok = enterPictureInPictureMode(params)
                        result.success(ok)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }
    return videoChannel
}
