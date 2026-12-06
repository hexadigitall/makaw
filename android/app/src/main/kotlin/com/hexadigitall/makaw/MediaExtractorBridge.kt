package com.hexadigitall.makaw

import android.app.Activity
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Handler
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService

/**
 * Lossless off-UI-thread audio track extraction & A-B clip trimmer (`MP3`)
 * backing `MediaExtractionService` over `com.hexadigitall.makaw/media_extract`.
 */
internal fun Activity.bindMediaExtractChannel(
    flutterEngine: FlutterEngine,
    executor: ExecutorService,
    mainHandler: Handler,
) {
    val channel = MethodChannel(
        flutterEngine.dartExecutor.binaryMessenger,
        "com.hexadigitall.makaw/media_extract",
    )
    channel.setMethodCallHandler { call, result ->
        if (call.method != "extractAudioToM4a") {
            result.notImplemented()
            return@setMethodCallHandler
        }
        val sourcePath = call.argument<String>("sourcePath") ?: ""
        val destPath = call.argument<String>("destPath") ?: ""
        val startMs = call.argument<Number>("startMs")?.toLong()
        val endMs = call.argument<Number>("endMs")?.toLong()
        if (sourcePath.isEmpty() || destPath.isEmpty()) {
            result.success(mapOf("ok" to false, "error" to "Missing source or destination path"))
            return@setMethodCallHandler
        }

        executor.execute {
            val out = extractAudioToM4aSync(sourcePath, destPath, startMs, endMs)
            mainHandler.post { result.success(out) }
        }
    }
}

private fun extractAudioToM4aSync(
    sourcePath: String,
    destPath: String,
    startMs: Long?,
    endMs: Long?,
): Map<String, Any?> {
    var extractor: MediaExtractor? = null
    var muxer: MediaMuxer? = null
    var muxerStarted = false
    var samplesWritten = 0
    val destFile = File(destPath)

    try {
        destFile.parentFile?.mkdirs()
        extractor = MediaExtractor()
        extractor.setDataSource(sourcePath)

        var selectedTrack = -1
        var selectedFormat: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val fmt = extractor.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
            if (mime.startsWith("audio/")) {
                selectedTrack = i
                selectedFormat = fmt
                if (mime.equals("audio/mp4a-latm", ignoreCase = true)) {
                    break
                }
            }
        }
        if (selectedTrack < 0 || selectedFormat == null) {
            return mapOf("ok" to false, "error" to "No compatible audio track found")
        }

        extractor.selectTrack(selectedTrack)
        muxer = MediaMuxer(destPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val dstTrack = muxer.addTrack(selectedFormat)
        muxer.start()
        muxerStarted = true

        val startUs = if (startMs != null && startMs > 0L) startMs * 1000L else null
        val endUs = if (endMs != null && endMs > 0L) endMs * 1000L else null
        if (startUs != null) {
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
        }

        val maxBufSize = if (selectedFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
            selectedFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE).coerceIn(64 * 1024, 1024 * 1024)
        } else {
            256 * 1024
        }
        val buffer = ByteBuffer.allocate(maxBufSize)
        val bufferInfo = MediaCodec.BufferInfo()
        var basePts: Long? = null

        while (true) {
            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) break
            val pts = extractor.sampleTime
            if (endUs != null && pts > endUs) break
            if (basePts == null) {
                basePts = pts
            }
            bufferInfo.offset = 0
            bufferInfo.size = size
            bufferInfo.presentationTimeUs = (pts - basePts).coerceAtLeast(0L)
            bufferInfo.flags = if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                MediaCodec.BUFFER_FLAG_KEY_FRAME
            } else {
                0
            }
            muxer.writeSampleData(dstTrack, buffer, bufferInfo)
            samplesWritten++
            extractor.advance()
        }

        if (samplesWritten <= 0) {
            return mapOf("ok" to false, "error" to "No audio samples found in requested range")
        }
    } catch (e: Exception) {
        try {
            if (destFile.exists()) destFile.delete()
        } catch (_: Exception) {}
        return mapOf("ok" to false, "error" to (e.message ?: "Extraction failed"))
    } finally {
        if (muxerStarted) {
            try {
                muxer?.stop()
            } catch (_: Exception) {}
        }
        try {
            muxer?.release()
        } catch (_: Exception) {}
        try {
            extractor?.release()
        } catch (_: Exception) {}
    }

    if (samplesWritten <= 0 || !destFile.exists() || destFile.length() <= 0L) {
        try {
            if (destFile.exists()) destFile.delete()
        } catch (_: Exception) {}
        return mapOf("ok" to false, "error" to "Extracted audio file was empty")
    }
    return mapOf(
        "ok" to true,
        "outputPath" to destFile.absolutePath,
        "bytes" to destFile.length(),
    )
}
