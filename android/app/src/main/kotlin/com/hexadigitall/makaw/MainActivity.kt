package com.hexadigitall.makaw

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import androidx.core.content.ContextCompat
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.media.MediaPlayer
import android.media.MediaScannerConnection
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.hexadigitall.makaw/intent"
    private val SYSTEM_CHANNEL = "com.hexadigitall.makaw/system"
    private val MEDIA_CHANNEL = "com.hexadigitall.makaw/media"
    private val AUDIO_FX_CHANNEL = "com.hexadigitall.makaw/audio_fx"
    private val APP_UPDATE_CHANNEL = "com.hexadigitall.makaw/app_update"
    private val metadataExecutor = Executors.newFixedThreadPool(3)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var metadataChannelRef: MethodChannel? = null
    private var videoControlChannelRef: MethodChannel? = null
    private val dirtyMediaKinds = mutableSetOf<String>()
    private var mediaNotifyRunnable: Runnable? = null
    private val mediaObservers = mutableListOf<ContentObserver>()
    private var serviceStarted = false
    private var eq: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null
    private var attachedAudioSessionId: Int = -1
    private var pipActionReceiver: BroadcastReceiver? = null
    private var mediaChannelRef: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MediaSessionService.flutterCallback = { action, position ->
            mediaChannelRef?.invokeMethod(
                "onMediaAction", mapOf("action" to action, "position" to position)
            )
        }

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            if (call.method == "getInitialIntent") {
                val intent = intent
                result.success(buildIntentMap(intent))
            } else {
                result.notImplemented()
            }
        }
        val systemChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_CHANNEL)
        systemChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getAndroidSdkInt" -> result.success(Build.VERSION.SDK_INT)
                "moveTaskToBack" -> {
                    moveTaskToBack(true)
                    result.success(true)
                }
                "setNavigationBarColor" -> {
                    val argb = (call.argument<Number>("color")?.toInt()) ?: 0
                    try {
                        window.navigationBarColor = argb
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            window.decorView.windowInsetsController?.apply {
                                setSystemBarsAppearance(0, android.view.WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS)
                            }
                        }
                        @Suppress("DEPRECATION")
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION)
                            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("NAV_BAR", e.message, null)
                    }
                }
                "scanMediaFiles" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    try {
                        MediaScannerConnection.scanFile(
                            applicationContext,
                            paths.toTypedArray(),
                            null,
                            null
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SCAN_MEDIA", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        val metadataChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.hexadigitall.makaw/metadata")
        metadataChannelRef = metadataChannel
        registerMediaStoreObservers()
        metadataChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "extractMetadataBatch" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    metadataExecutor.execute {
                        val results = extractMetadataBatchSync(paths)
                        mainHandler.post { result.success(results) }
                    }
                }
                "getVideoDurations" -> {
                    metadataExecutor.execute {
                        val durations = queryVideoDurationsSync()
                        mainHandler.post { result.success(durations) }
                    }
                }
                "extractArtwork" -> {
                    val path = call.argument<String>("path") ?: ""
                    metadataExecutor.execute {
                        val pic = extractArtworkSync(path)
                        mainHandler.post { result.success(pic) }
                    }
                }
                "extractVideoThumbnail" -> {
                    val path = call.argument<String>("path") ?: ""
                    metadataExecutor.execute {
                        val thumb = extractVideoThumbnailSync(path)
                        mainHandler.post { result.success(thumb) }
                    }
                }
                else -> result.notImplemented()
            }
        }

        videoControlChannelRef = bindVideoControls(flutterEngine, enablePiPActions = true)
        unregisterPiPActionReceiver()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                val cmd = intent?.getStringExtra(EXTRA_PIP_COMMAND) ?: return
                try {
                    videoControlChannelRef?.invokeMethod("onPiPAction", mapOf("action" to cmd))
                } catch (_: Exception) {}
            }
        }
        ContextCompat.registerReceiver(
            this,
            receiver,
            IntentFilter(ACTION_PIP_CONTROL),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        pipActionReceiver = receiver
        bindMediaExtractChannel(flutterEngine, metadataExecutor, mainHandler)

        val mediaChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL)
        mediaChannelRef = mediaChannel
        mediaChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startForeground" -> {
                    val title = call.argument<String>("title") ?: "Unknown"
                    val artist = call.argument<String>("artist") ?: ""
                    val album = call.argument<String>("album") ?: ""
                    val filePath = call.argument<String>("filePath") ?: ""
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val position = (call.argument<Number>("position")?.toLong() ?: 0L)
                    val duration = (call.argument<Number>("duration")?.toLong() ?: 0L)
                    val intent = Intent(this, MediaSessionService::class.java).apply {
                        action = MediaSessionService.ACTION_SHOW
                        putExtra(MediaSessionService.EXTRA_TITLE, title)
                        putExtra(MediaSessionService.EXTRA_ARTIST, artist)
                        putExtra(MediaSessionService.EXTRA_ALBUM, album)
                        putExtra(MediaSessionService.EXTRA_FILE_PATH, filePath)
                        putExtra(MediaSessionService.EXTRA_IS_PLAYING, isPlaying)
                        putExtra(MediaSessionService.EXTRA_POSITION, position)
                        putExtra(MediaSessionService.EXTRA_DURATION, duration)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    serviceStarted = true
                    result.success(true)
                }
                "updateNotification" -> {
                    if (serviceStarted) {
                        val title = call.argument<String>("title") ?: "Unknown"
                        val artist = call.argument<String>("artist") ?: ""
                        val album = call.argument<String>("album") ?: ""
                        val filePath = call.argument<String>("filePath") ?: ""
                        val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                        val position = (call.argument<Number>("position")?.toLong() ?: 0L)
                        val duration = (call.argument<Number>("duration")?.toLong() ?: 0L)
                        val intent = Intent(this, MediaSessionService::class.java).apply {
                            action = MediaSessionService.ACTION_SHOW
                            putExtra(MediaSessionService.EXTRA_TITLE, title)
                            putExtra(MediaSessionService.EXTRA_ARTIST, artist)
                            putExtra(MediaSessionService.EXTRA_ALBUM, album)
                            putExtra(MediaSessionService.EXTRA_FILE_PATH, filePath)
                            putExtra(MediaSessionService.EXTRA_IS_PLAYING, isPlaying)
                            putExtra(MediaSessionService.EXTRA_POSITION, position)
                            putExtra(MediaSessionService.EXTRA_DURATION, duration)
                        }
                        startService(intent)
                    }
                    result.success(true)
                }
                "updatePlaybackState" -> {
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val position = (call.argument<Number>("position")?.toLong() ?: 0L)
                    MediaSessionService.updatePlaybackState(isPlaying, position)
                    result.success(true)
                }
                "stopForeground" -> {
                    if (serviceStarted) {
                        val intent = Intent(this, MediaSessionService::class.java).apply {
                            action = MediaSessionService.ACTION_HIDE
                        }
                        startService(intent)
                        serviceStarted = false
                    }
                    result.success(true)
                }
                "getNotificationChannelImportance" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            val manager = getSystemService(android.app.NotificationManager::class.java)
                            val channel = manager.getNotificationChannel(MediaSessionService.CHANNEL_ID)
                            if (channel != null) {
                                result.success(channel.importance.toString())
                            } else {
                                result.success("not_found")
                            }
                        } catch (e: Exception) {
                            result.success("error:${e.message}")
                        }
                    } else {
                        result.success("pre_o")
                    }
                }
                else -> result.notImplemented()
            }
        }

        val audioFxChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_FX_CHANNEL)
        audioFxChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "attachSession" -> {
                    val sessionId = call.argument<Int>("sessionId") ?: 0
                    if (sessionId <= 0) {
                        result.success(mapOf("supported" to false))
                        return@setMethodCallHandler
                    }
                    try {
                        if (attachedAudioSessionId != sessionId) {
                            eq?.release()
                            bassBoost?.release()
                            loudnessEnhancer?.release()
                            eq = Equalizer(0, sessionId)
                            bassBoost = BassBoost(0, sessionId)
                            loudnessEnhancer = try {
                                LoudnessEnhancer(sessionId)
                            } catch (_: Exception) {
                                null
                            }
                            attachedAudioSessionId = sessionId
                        }
                        val e = eq!!
                        val bands = e.numberOfBands.toInt()
                        val minLevel = e.bandLevelRange[0].toInt()
                        val maxLevel = e.bandLevelRange[1].toInt()
                        val freqs = (0 until bands).map { e.getCenterFreq(it.toShort()) / 1000 }
                        val levels = (0 until bands).map { e.getBandLevel(it.toShort()).toInt() }
                        result.success(mapOf(
                            "supported" to true,
                            "bands" to bands,
                            "minLevel" to minLevel,
                            "maxLevel" to maxLevel,
                            "freqsHz" to freqs,
                            "levels" to levels,
                        ))
                    } catch (ex: Exception) {
                        result.success(mapOf("supported" to false, "error" to (ex.message ?: "")))
                    }
                }
                "setEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    try {
                        eq?.enabled = enabled
                        bassBoost?.enabled = enabled
                        loudnessEnhancer?.enabled = enabled
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "setBandLevel" -> {
                    val band = (call.argument<Int>("band") ?: 0).toShort()
                    val level = (call.argument<Int>("level") ?: 0).toShort()
                    try {
                        eq?.setBandLevel(band, level)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "setBassBoost" -> {
                    val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000).toShort()
                    try {
                        if (bassBoost?.strengthSupported == true) {
                            bassBoost?.setStrength(strength)
                        }
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "setLoudnessGain" -> {
                    val gainMb = (call.argument<Int>("gainMb") ?: 0).coerceIn(0, 1000)
                    try {
                        loudnessEnhancer?.setTargetGain(gainMb)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        val appUpdateChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_UPDATE_CHANNEL)
        appUpdateChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPrimaryAbi" -> {
                    val supported = Build.SUPPORTED_ABIS ?: emptyArray()
                    val mapped = supported.firstOrNull { abi ->
                        abi == "arm64-v8a" || abi == "armeabi-v7a" || abi == "x86_64"
                    } ?: "arm64-v8a"
                    result.success(mapped)
                }
                "canInstallPackages" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }
                "installApk" -> {
                    val path = call.argument<String>("path") ?: ""
                    val file = File(path)
                    if (!file.exists() || file.length() <= 0L || !path.endsWith(".apk", ignoreCase = true)) {
                        result.success(mapOf("status" to "error", "message" to "APK file not found"))
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        try {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                            result.success(mapOf("status" to "needs_permission"))
                        } catch (e: Exception) {
                            result.success(mapOf("status" to "error", "message" to (e.message ?: "Permission screen failed")))
                        }
                        return@setMethodCallHandler
                    }
                    try {
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "${applicationContext.packageName}.fileprovider",
                            file,
                        )
                        @Suppress("DEPRECATION")
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success(mapOf("status" to "started"))
                    } catch (e: Exception) {
                        result.success(mapOf("status" to "error", "message" to (e.message ?: "Install launch failed")))
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val engine = flutterEngine ?: return
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel.invokeMethod("onNewIntent", buildIntentMap(intent))
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        try {
            videoControlChannelRef?.invokeMethod(
                "onPiPChanged",
                mapOf("inPiP" to isInPictureInPictureMode),
            )
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        try {
            unregisterPiPActionReceiver()
            mediaNotifyRunnable?.let { mainHandler.removeCallbacks(it) }
            mediaNotifyRunnable = null
            unregisterMediaStoreObservers()
            metadataChannelRef = null
            videoControlChannelRef = null
            mediaChannelRef = null
            metadataExecutor.shutdown()
            eq?.release()
            bassBoost?.release()
            loudnessEnhancer?.release()
            loudnessEnhancer = null
        } catch (_: Exception) {}
        MediaSessionService.flutterCallback = null
        super.onDestroy()
    }

    private fun unregisterPiPActionReceiver() {
        pipActionReceiver?.let { receiver ->
            try {
                unregisterReceiver(receiver)
            } catch (_: Exception) {}
        }
        pipActionReceiver = null
    }

    private fun registerMediaStoreObservers() {
        unregisterMediaStoreObservers()
        val targets = listOf(
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI to "video",
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI to "audio",
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI to "images",
        )
        for ((uri, kind) in targets) {
            try {
                val observer = object : ContentObserver(mainHandler) {
                    override fun onChange(selfChange: Boolean) {
                        scheduleMediaStoreNotify(kind)
                    }

                    override fun onChange(selfChange: Boolean, changedUri: Uri?) {
                        scheduleMediaStoreNotify(kind)
                    }
                }
                contentResolver.registerContentObserver(uri, true, observer)
                mediaObservers.add(observer)
            } catch (_: Exception) {}
        }
    }

    private fun unregisterMediaStoreObservers() {
        for (observer in mediaObservers) {
            try {
                contentResolver.unregisterContentObserver(observer)
            } catch (_: Exception) {}
        }
        mediaObservers.clear()
    }

    private fun scheduleMediaStoreNotify(kind: String) {
        synchronized(dirtyMediaKinds) {
            dirtyMediaKinds.add(kind)
        }
        mediaNotifyRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = Runnable {
            val kindsSnapshot: List<String> = synchronized(dirtyMediaKinds) {
                val copy = dirtyMediaKinds.toList()
                dirtyMediaKinds.clear()
                copy
            }
            if (kindsSnapshot.isNotEmpty()) {
                try {
                    metadataChannelRef?.invokeMethod(
                        "onMediaStoreChanged",
                        mapOf("kinds" to kindsSnapshot),
                    )
                } catch (_: Exception) {}
            }
        }
        mediaNotifyRunnable = runnable
        mainHandler.postDelayed(runnable, 1200L)
    }

    private fun extractMetadataBatchSync(paths: List<String>): List<Map<String, Any?>> {
        val mediaStoreMap = mutableMapOf<String, Map<String, Any?>>()
        try {
            val cursor = contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                arrayOf(
                    MediaStore.Audio.Media.DATA,
                    MediaStore.Audio.Media.TITLE,
                    MediaStore.Audio.Media.ARTIST,
                    MediaStore.Audio.Media.ALBUM,
                    MediaStore.Audio.Media.DURATION,
                ),
                null, null, null
            )
            cursor?.use {
                while (it.moveToNext()) {
                    val filePath = it.getString(it.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)) ?: continue
                    val title = it.getString(it.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)) ?: ""
                    val artist = it.getString(it.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)) ?: ""
                    val album = it.getString(it.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)) ?: ""
                    val duration = it.getLong(it.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION))
                    mediaStoreMap[filePath] = mapOf(
                        "path" to filePath,
                        "title" to title,
                        "artist" to artist,
                        "album" to album,
                        "duration" to duration,
                    )
                }
            }
            Log.d("MakawMetadata", "MediaStore returned ${mediaStoreMap.size} audio files")
        } catch (e: Exception) {
            Log.e("MakawMetadata", "MediaStore query failed: ${e.message}")
        }

        val results = mutableListOf<Map<String, Any?>>()
        for (path in paths) {
            val fromStore = mediaStoreMap[path]
            if (fromStore != null) {
                val msArtist = fromStore["artist"] as? String ?: ""
                val msAlbum = fromStore["album"] as? String ?: ""
                if (msArtist.isNotEmpty() && msArtist != "<unknown>" && msAlbum.isNotEmpty() && msAlbum != "<unknown>") {
                    results.add(fromStore)
                    continue
                }
                try {
                    val retriever = android.media.MediaMetadataRetriever()
                    try {
                        retriever.setDataSource(path)
                        val title = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_TITLE) ?: ""
                        val artist = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_ARTIST) ?: ""
                        val album = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_ALBUM) ?: ""
                        val durationStr = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION) ?: "0"
                        results.add(mapOf(
                            "path" to path,
                            "title" to (title.ifEmpty { fromStore["title"] as? String ?: "" }),
                            "artist" to artist,
                            "album" to album,
                            "duration" to (durationStr.toLongOrNull() ?: (fromStore["duration"] as? Long ?: 0L)),
                        ))
                    } finally {
                        retriever.release()
                    }
                    continue
                } catch (_: Exception) {
                    results.add(fromStore)
                    continue
                }
            }
            var retriever: android.media.MediaMetadataRetriever? = null
            var success = false
            try {
                retriever = android.media.MediaMetadataRetriever()
                retriever.setDataSource(path)
                success = extractAndAdd(results, retriever, path)
            } catch (_: Exception) {}
            if (!success) {
                try {
                    retriever?.release()
                    retriever = android.media.MediaMetadataRetriever()
                    val file = java.io.File(path)
                    android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                        retriever.setDataSource(pfd.fileDescriptor)
                        success = extractAndAdd(results, retriever, path)
                    }
                } catch (_: Exception) {}
            }
            if (!success) {
                Log.e("MakawMetadata", "All methods failed for $path")
                results.add(mapOf("path" to path))
            }
            retriever?.release()
        }
        return results
    }

    private fun queryVideoDurationsSync(): Map<String, Long> {
        val durations = mutableMapOf<String, Long>()
        try {
            val cursor = contentResolver.query(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                arrayOf(
                    MediaStore.Video.Media.DATA,
                    MediaStore.Video.Media.DURATION,
                ),
                null, null, null
            )
            cursor?.use {
                val dataIdx = it.getColumnIndex(MediaStore.Video.Media.DATA)
                val durIdx = it.getColumnIndex(MediaStore.Video.Media.DURATION)
                if (dataIdx >= 0 && durIdx >= 0) {
                    while (it.moveToNext()) {
                        val filePath = it.getString(dataIdx) ?: continue
                        val duration = it.getLong(durIdx)
                        if (duration > 0L) {
                            durations[filePath] = duration
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.e("MakawMetadata", "Video duration query failed: ${e.message}")
        }
        return durations
    }

    private fun extractArtworkSync(path: String): ByteArray? {
        var retriever: android.media.MediaMetadataRetriever? = null
        var decoded: Bitmap? = null
        var scaled: Bitmap? = null
        return try {
            retriever = android.media.MediaMetadataRetriever()
            try {
                retriever.setDataSource(path)
            } catch (_: Exception) {
                val file = java.io.File(path)
                android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                    retriever.setDataSource(pfd.fileDescriptor)
                }
            }
            val pic = retriever.embeddedPicture ?: return null
            if (pic.size <= 120 * 1024) return pic

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(pic, 0, pic.size, bounds)
            var sampleSize = 1
            val maxDim = 384
            while (bounds.outWidth / sampleSize > maxDim || bounds.outHeight / sampleSize > maxDim) {
                sampleSize *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            decoded = BitmapFactory.decodeByteArray(pic, 0, pic.size, opts) ?: return pic
            scaled = downscaleBitmap(decoded, maxDim)
            val stream = java.io.ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 80, stream)
            stream.toByteArray()
        } catch (_: Exception) {
            null
        } finally {
            if (scaled != null && scaled !== decoded && !scaled.isRecycled) {
                scaled.recycle()
            }
            if (decoded != null && !decoded.isRecycled) {
                decoded.recycle()
            }
            try { retriever?.release() } catch (_: Exception) {}
        }
    }

    private fun extractVideoThumbnailSync(path: String): ByteArray? {
        var retriever: android.media.MediaMetadataRetriever? = null
        var bitmap: Bitmap? = null
        var scaled: Bitmap? = null
        return try {
            retriever = android.media.MediaMetadataRetriever()
            try {
                retriever.setDataSource(path)
            } catch (_: Exception) {
                val file = java.io.File(path)
                android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                    retriever.setDataSource(pfd.fileDescriptor)
                }
            }
            bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                retriever.getScaledFrameAtTime(
                    1_000_000L,
                    android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    320,
                    320,
                ) ?: retriever.frameAtTime
            } else {
                retriever.getFrameAtTime(
                    1_000_000L,
                    android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                ) ?: retriever.frameAtTime
            }
            val raw = bitmap ?: return null
            scaled = downscaleBitmap(raw, 320)
            val stream = java.io.ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 72, stream)
            stream.toByteArray()
        } catch (_: Exception) {
            null
        } finally {
            if (scaled != null && scaled !== bitmap && !scaled.isRecycled) {
                scaled.recycle()
            }
            if (bitmap != null && !bitmap.isRecycled) {
                bitmap.recycle()
            }
            try { retriever?.release() } catch (_: Exception) {}
        }
    }

    private fun downscaleBitmap(src: Bitmap, maxDim: Int): Bitmap {
        val w = src.width
        val h = src.height
        if (w <= maxDim && h <= maxDim) return src
        val ratio = maxDim.toFloat() / maxOf(w, h).toFloat()
        val dstW = maxOf(1, (w * ratio).toInt())
        val dstH = maxOf(1, (h * ratio).toInt())
        return Bitmap.createScaledBitmap(src, dstW, dstH, true)
    }

    private fun buildIntentMap(intent: Intent?): Map<String, Any?> {
        // ACTION_VIEW belongs to ExternalFileActivity, never the launcher.
        if (intent == null) return mapOf("action" to "")
        val action = intent.action
        if (action == "com.hexadigitall.makaw.OPEN_PLAYER") {
            return mapOf("action" to "OPEN_PLAYER")
        }
        if (action == Intent.ACTION_SEND && intent.type?.startsWith("text/") == true) {
            return mapOf(
                "action" to "SHARE_URL",
                "text" to intent.getStringExtra(Intent.EXTRA_TEXT),
                "subject" to intent.getStringExtra(Intent.EXTRA_SUBJECT),
            )
        }
        return mapOf("action" to "")
    }

    private fun extractAndAdd(results: MutableList<Map<String, Any?>>, retriever: android.media.MediaMetadataRetriever, path: String): Boolean {
        val title = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_TITLE)
        val artist = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_ARTIST)
        val album = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_ALBUM)
        val duration = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)
        results.add(mapOf(
            "path" to path,
            "title" to (title ?: ""),
            "artist" to (artist ?: ""),
            "album" to (album ?: ""),
            "duration" to (duration?.toLongOrNull() ?: 0L),
        ))
        return true
    }
}
