package com.hexadigitall.makaw

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.media.MediaMetadata
import android.media.MediaMetadataRetriever
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import java.io.File
import java.util.concurrent.Executors

class MediaSessionService : Service() {

    companion object {
        const val CHANNEL_ID = "com.hexadigitall.makaw.music"
        const val NOTIFICATION_ID = 1001
        const val ACTION_SHOW = "SHOW_NOTIFICATION"
        const val ACTION_HIDE = "HIDE_NOTIFICATION"
        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_ALBUM = "album"
        const val EXTRA_FILE_PATH = "filePath"
        const val EXTRA_IS_PLAYING = "isPlaying"
        const val EXTRA_POSITION = "position"
        const val EXTRA_DURATION = "duration"
        const val CALLBACK_PLAY = "play"
        const val CALLBACK_PAUSE = "pause"
        const val CALLBACK_NEXT = "next"
        const val CALLBACK_PREV = "prev"
        const val CALLBACK_SEEK = "seek"

        var flutterCallback: ((String, Long) -> Unit)? = null
        private var currentService: MediaSessionService? = null
        private var lastTitle: String = "Unknown"
        private var lastArtist: String = ""
        private var lastAlbum: String = ""
        private var lastPositionMs: Long = 0
        private var lastFilePath: String? = null
        private var lastArtworkBitmap: Bitmap? = null
        private var lastDurationMs: Long = 0
        @Volatile private var lastIsPlaying: Boolean? = null
        @Volatile private var artworkToken: String? = null
        private val artworkExecutor = Executors.newSingleThreadExecutor()

        private val videoExtensions = listOf(
            ".mp4", ".mkv", ".webm", ".mov", ".avi", ".3gp", ".m4v", ".ts"
        )

        private fun downscale(full: Bitmap): Bitmap {
            // Embedded art can be multi-megapixel; notifications only need
            // a small thumbnail and huge bitmaps risk binder failures.
            val maxDim = 512
            val w = full.width
            val h = full.height
            return if (w > maxDim || h > maxDim) {
                val scale = maxDim.toFloat() / maxOf(w, h).toFloat()
                Bitmap.createScaledBitmap(
                    full,
                    (w * scale).toInt().coerceAtLeast(1),
                    (h * scale).toInt().coerceAtLeast(1),
                    true
                )
            } else {
                full
            }
        }

        private fun launcherArtwork(context: Context): Bitmap? {
            return try {
                val drawable = context.packageManager.getApplicationIcon(context.packageName)
                val size = 512
                val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bmp)
                drawable.setBounds(0, 0, size, size)
                drawable.draw(canvas)
                bmp
            } catch (_: Exception) {
                null
            }
        }

        /// Artwork fallback chain: embedded picture, then a video poster
        /// frame, then Makaw launcher art — so the notification player
        /// always shows the right art (never a blank or stale tile).
        private fun extractArtwork(context: Context, filePath: String?): Bitmap? {
            if (!filePath.isNullOrEmpty()) {
                val file = File(filePath)
                if (file.exists()) {
                    var retriever: MediaMetadataRetriever? = null
                    try {
                        retriever = MediaMetadataRetriever()
                        retriever.setDataSource(filePath)
                        val picture = retriever.embeddedPicture
                        if (picture != null) {
                            val full = BitmapFactory.decodeByteArray(picture, 0, picture.size)
                            if (full != null) return downscale(full)
                        }
                        val lower = filePath.lowercase()
                        if (videoExtensions.any { lower.endsWith(it) }) {
                            val frame = retriever.getFrameAtTime(
                                1_000_000,
                                MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                            )
                            if (frame != null) return downscale(frame)
                        }
                    } catch (_: Exception) {
                    } finally {
                        try { retriever?.release() } catch (_: Exception) {}
                    }
                }
            }
            return launcherArtwork(context)
        }

        fun updatePlaybackState(isPlaying: Boolean, positionMs: Long) {
            currentService?.let { service ->
                val session = service.mediaSession ?: return@let
                lastPositionMs = positionMs
                val state = PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_STOP or PlaybackState.ACTION_SEEK_TO
                    )
                    .setState(
                        if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                        positionMs, if (isPlaying) 1.0f else 0.0f
                    )
                    .build()
                session.setPlaybackState(state)
                // Rebuilding the whole notification on every position sync
                // flickers and burns CPU; only the play/pause icon (state
                // change) needs a rebuild. Position-only syncs ride the
                // session PlaybackState above.
                if (lastIsPlaying != isPlaying) {
                    lastIsPlaying = isPlaying
                    service.updateNotificationOnly(isPlaying)
                }
            }
        }
    }

    private var mediaSession: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        currentService = this
        createChannel()
        setupMediaSession()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(NotificationManager::class.java)
            if (mgr.getNotificationChannel(CHANNEL_ID) == null) {
                val ch = NotificationChannel(CHANNEL_ID, "Music Playback", NotificationManager.IMPORTANCE_LOW)
                ch.description = "Shows currently playing music"
                mgr.createNotificationChannel(ch)
            }
        }
    }

    private fun setupMediaSession() {
        mediaSession = MediaSession(this, "MakawMediaSession")
        mediaSession?.setCallback(object : MediaSession.Callback() {
            override fun onPlay() { flutterCallback?.invoke(CALLBACK_PLAY, 0) }
            override fun onPause() { flutterCallback?.invoke(CALLBACK_PAUSE, 0) }
            override fun onSkipToNext() { flutterCallback?.invoke(CALLBACK_NEXT, 0) }
            override fun onSkipToPrevious() { flutterCallback?.invoke(CALLBACK_PREV, 0) }
            override fun onSeekTo(pos: Long) { flutterCallback?.invoke(CALLBACK_SEEK, pos) }
            override fun onStop() {
                flutterCallback?.invoke(CALLBACK_PAUSE, 0)
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        })
        mediaSession?.isActive = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_SHOW -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Unknown"
                val artist = intent.getStringExtra(EXTRA_ARTIST) ?: ""
                val album = intent.getStringExtra(EXTRA_ALBUM) ?: ""
                val isPlaying = intent.getBooleanExtra(EXTRA_IS_PLAYING, false)
                val position = intent.getLongExtra(EXTRA_POSITION, 0)
                val duration = intent.getLongExtra(EXTRA_DURATION, 0)
                val filePath = intent.getStringExtra(EXTRA_FILE_PATH)
                showNotification(title, artist, isPlaying, filePath)
                updateSession(title, artist, album, isPlaying, position, duration)
            }
            ACTION_HIDE -> {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        return START_STICKY
    }

    private fun channelBuilder(): Notification.Builder {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
    }

    private fun formatDuration(ms: Long): String {
        val totalSec = ms / 1000
        val m = totalSec / 60
        val s = totalSec % 60
        val h = m / 60
        return if (h > 0) "%d:%02d:%02d".format(h, m % 60, s) else "%d:%02d".format(m, s)
    }

    private fun contentText(): String {
        if (lastArtist.isNotBlank()) return lastArtist
        return if (lastDurationMs > 0) formatDuration(lastDurationMs) else ""
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(isPlaying: Boolean): Notification {
        val playPauseIcon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val playPauseAction = if (isPlaying) CALLBACK_PAUSE else CALLBACK_PLAY

        val openIntent = Intent(this, MainActivity::class.java).apply {
            action = "com.hexadigitall.makaw.OPEN_PLAYER"
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPendingIntent = PendingIntent.getActivity(
            this, 0, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        // Lockscreen shows only this redacted public version; track
        // titles/artist stay private-visibility on the secure lockscreen.
        val publicVersion = channelBuilder()
            .setContentTitle("Makaw")
            .setContentText("Playback in progress")
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .build()

        val builder = channelBuilder()
        builder
            .setContentTitle(lastTitle)
            .setContentText(contentText())
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setOngoing(isPlaying)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setContentIntent(contentPendingIntent)
            .setStyle(Notification.MediaStyle()
                .setMediaSession(mediaSession?.sessionToken)
                .setShowActionsInCompactView(0, 1, 2))
            .addAction(android.R.drawable.ic_media_previous, "Previous", mediaActionIntent(CALLBACK_PREV))
            .addAction(playPauseIcon, if (isPlaying) "Pause" else "Play", mediaActionIntent(playPauseAction))
            .addAction(android.R.drawable.ic_media_next, "Next", mediaActionIntent(CALLBACK_NEXT))
            .setPriority(Notification.PRIORITY_LOW)

        if (lastArtworkBitmap != null) {
            builder.setLargeIcon(lastArtworkBitmap)
        }

        return builder.build()
    }

    private fun showNotification(title: String, artist: String, isPlaying: Boolean, filePath: String? = null) {
        lastTitle = title
        lastArtist = artist
        lastIsPlaying = isPlaying
        if (!filePath.isNullOrEmpty() && filePath != lastFilePath) {
            lastFilePath = filePath
            artworkToken = filePath
            val token = filePath
            // Artwork decode on a background thread; the notification is
            // rebuilt once the (downscaled) bitmap lands, if still current.
            artworkExecutor.execute {
                val art = extractArtwork(this@MediaSessionService, token)
                if (artworkToken == token) {
                    lastArtworkBitmap = art
                    currentService?.let { svc ->
                        val playing = lastIsPlaying ?: isPlaying
                        svc.updateNotificationOnly(playing)
                        svc.updateSession(
                            lastTitle, lastArtist, lastAlbum, playing,
                            lastPositionMs, lastDurationMs
                        )
                    }
                }
            }
        }
        val notification = buildNotification(isPlaying)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID, notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    fun updateNotificationOnly(isPlaying: Boolean) {
        lastIsPlaying = isPlaying
        val mgr = getSystemService(NotificationManager::class.java)
        mgr?.notify(NOTIFICATION_ID, buildNotification(isPlaying))
    }

    private fun mediaActionIntent(action: String): PendingIntent {
        val intent = Intent(this, MediaSessionReceiver::class.java).apply {
            putExtra("mediaAction", action)
        }
        return PendingIntent.getBroadcast(
            this, action.hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun updateSession(title: String, artist: String, album: String, isPlaying: Boolean, position: Long, duration: Long) {
        lastTitle = title
        lastArtist = artist
        lastDurationMs = duration
        lastPositionMs = position
        lastIsPlaying = isPlaying
        lastAlbum = album
        val metaBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putString(MediaMetadata.METADATA_KEY_MEDIA_ID, lastFilePath ?: title)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
        lastFilePath?.let { path ->
            try {
                metaBuilder.putString(
                    MediaMetadata.METADATA_KEY_DISPLAY_ICON_URI,
                    android.net.Uri.fromFile(File(path)).toString()
                )
            } catch (_: Exception) {}
        }
        if (lastArtworkBitmap != null) {
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, lastArtworkBitmap)
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ART, lastArtworkBitmap)
        }
        mediaSession?.setMetadata(metaBuilder.build())

        val state = PlaybackState.Builder()
            .setActions(
                PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                PlaybackState.ACTION_STOP or PlaybackState.ACTION_SEEK_TO
            )
            .setState(
                if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                position, if (isPlaying) 1.0f else 0.0f
            )
            .build()
        mediaSession?.setPlaybackState(state)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }
}
