package com.hexadigitall.makaw

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.os.Build
import android.util.Rational
import android.view.WindowManager
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

internal const val ACTION_PIP_CONTROL = "com.hexadigitall.makaw.PIP_CONTROL"
internal const val EXTRA_PIP_COMMAND = "command"

@RequiresApi(Build.VERSION_CODES.O)
private fun Activity.buildPiPParams(
    aspectW: Double,
    aspectH: Double,
    isPlaying: Boolean,
    includeActions: Boolean,
): PictureInPictureParams {
    val ratio = (aspectW / aspectH).coerceIn(0.42, 2.38)
    val rational = Rational((ratio * 100).toInt().coerceIn(42, 238), 100)
    val builder = PictureInPictureParams.Builder().setAspectRatio(rational)
    if (includeActions) {
        val rewIntent = PendingIntent.getBroadcast(
            this,
            4101,
            Intent(ACTION_PIP_CONTROL).setPackage(packageName).putExtra(EXTRA_PIP_COMMAND, "rewind"),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val toggleIntent = PendingIntent.getBroadcast(
            this,
            4102,
            Intent(ACTION_PIP_CONTROL).setPackage(packageName).putExtra(EXTRA_PIP_COMMAND, "toggle"),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val fwdIntent = PendingIntent.getBroadcast(
            this,
            4103,
            Intent(ACTION_PIP_CONTROL).setPackage(packageName).putExtra(EXTRA_PIP_COMMAND, "forward"),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val playPauseIcon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val playPauseTitle = if (isPlaying) "Pause" else "Play"
        builder.setActions(
            listOf(
                RemoteAction(
                    Icon.createWithResource(this, android.R.drawable.ic_media_rew),
                    "Rewind",
                    "Rewind",
                    rewIntent,
                ),
                RemoteAction(
                    Icon.createWithResource(this, playPauseIcon),
                    playPauseTitle,
                    playPauseTitle,
                    toggleIntent,
                ),
                RemoteAction(
                    Icon.createWithResource(this, android.R.drawable.ic_media_ff),
                    "Forward",
                    "Forward",
                    fwdIntent,
                ),
            ),
        )
    }
    return builder.build()
}

/** Each player controls its own Activity window. */
internal fun Activity.bindVideoControls(
    flutterEngine: FlutterEngine,
    enablePiPActions: Boolean = false,
): MethodChannel {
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
                val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                runOnUiThread {
                    try {
                        val params = buildPiPParams(
                            aspectW = rawW,
                            aspectH = rawH,
                            isPlaying = isPlaying,
                            includeActions = enablePiPActions,
                        )
                        val ok = enterPictureInPictureMode(params)
                        result.success(ok)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
            }
            "updatePiPState" -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                    !enablePiPActions ||
                    !isInPictureInPictureMode
                ) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                val rawW = (call.argument<Number>("aspectW")?.toDouble() ?: 16.0).coerceAtLeast(1.0)
                val rawH = (call.argument<Number>("aspectH")?.toDouble() ?: 9.0).coerceAtLeast(1.0)
                val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                runOnUiThread {
                    try {
                        val params = buildPiPParams(
                            aspectW = rawW,
                            aspectH = rawH,
                            isPlaying = isPlaying,
                            includeActions = true,
                        )
                        setPictureInPictureParams(params)
                        result.success(true)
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
