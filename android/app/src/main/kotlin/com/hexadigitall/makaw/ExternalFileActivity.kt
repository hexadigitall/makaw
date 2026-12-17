package com.hexadigitall.makaw

import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.AssetFileDescriptor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Environment
import android.os.Process
import android.os.storage.StorageManager
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/** One borrowed file, one engine and one root route. No launcher, library scan,
 * notification ownership or attempt to discover/relaunch the caller. */
class ExternalFileActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val cancellation = CancellationSignal()
    @Volatile private var closed = false
    @Volatile private var staged: File? = null
    @Volatile private var reading: AssetFileDescriptor? = null

    // External apps supply VIEW data, not Flutter shell arguments, engines or routes.
    private fun viewOnly(source: Intent) = Intent(this, ExternalFileActivity::class.java).apply {
        if (source.action == Intent.ACTION_VIEW) {
            action = Intent.ACTION_VIEW
            setDataAndType(source.data, source.type)
            flags = source.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val safe = viewOnly(intent)
        if (Build.VERSION.SDK_INT >= 35) setIntent(safe, caller) else setIntent(safe)
        super.onCreate(savedInstanceState)
    }

    // Normally standard launch mode creates a new instance. A caller can still
    // explicitly request SINGLE_TOP: don't reuse the old document or URI grant.
    override fun onNewIntent(intent: Intent) {
        val next = viewOnly(intent)
        super.onNewIntent(next)
        if (Build.VERSION.SDK_INT >= 35) setIntent(next, currentCaller) else setIntent(next)
        recreate()
    }

    override fun getDartEntrypointFunctionName() = "externalFileMain"
    override fun getInitialRoute() = "/"
    override fun shouldHandleDeeplinking() = false
    override fun popSystemNavigator(): Boolean {
        finish()
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        bindVideoControls(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.hexadigitall.makaw/external_file")
        channel.setMethodCallHandler { call, result ->
            if (call.method != "describe" && call.method != "stage") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val launch = intent
            io.execute {
                try {
                    val uri = readableUri(launch)
                    val value: Any = if (call.method == "describe") {
                        describe(uri, launch.type)
                    } else {
                        stage(uri, call.argument<String>("suffix").orEmpty()).absolutePath
                    }
                    runOnUiThread { if (!closed) result.success(value) }
                } catch (e: Exception) {
                    reading = null
                    staged?.delete()
                    staged = null
                    val message = if (e is AttachmentTooLarge) "Attachment is too large to preview."
                        else "Access expired or the file could not be read."
                    runOnUiThread { if (!closed) result.error("unreadable", message, null) }
                }
            }
        }
    }

    private fun describe(uri: Uri, declared: String?): Map<String, String?> {
        val name = if (uri.scheme == "file") uri.lastPathSegment else try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null, cancellation)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        } catch (_: RuntimeException) { null }
        val title = name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .replace(Regex("[\\p{Cntrl}\\p{Cf}]"), "").take(200).ifBlank { "Attachment" }
        val mime = if (declared.isNullOrBlank() || declared.contains('*') || declared == "application/octet-stream") {
            contentResolver.getType(uri) ?: android.webkit.MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(title.substringAfterLast('.', "").lowercase()) ?: declared
        } else declared
        return mapOf("uri" to uri.toString(), "mime" to mime, "title" to title)
    }

    private fun readableUri(launch: Intent): Uri {
        require(launch.action == Intent.ACTION_VIEW)
        val uri = requireNotNull(launch.data)
        if (uri.scheme == "content") {
            // Do not let a sender borrow Makaw's own provider or broad storage
            // permissions. The chooser/caller must have granted this specific URI.
            val authority = requireNotNull(uri.authority)
            require(!authority.contains('@'))
            val provider = packageManager.resolveContentProvider(authority, 0)
            require(provider?.applicationInfo?.uid != Process.myUid())
            val read = Intent.FLAG_GRANT_READ_URI_PERMISSION
            val granted = checkUriPermission(uri, Process.myPid(), Process.myUid(), read) == PackageManager.PERMISSION_GRANTED
            // Android can omit a redundant grant (e.g. MediaStore). On API 35+
            // it can attest that the caller itself could read this delivered URI.
            require(granted || (Build.VERSION.SDK_INT >= 35 && caller?.checkContentUriPermission(uri, read) == PackageManager.PERMISSION_GRANTED))
            return uri
        }
        require(uri.scheme == "file" && uri.authority.isNullOrEmpty())
        val file = File(requireNotNull(uri.path)).canonicalFile
        val roots = if (Build.VERSION.SDK_INT >= 30) {
            getSystemService(StorageManager::class.java).storageVolumes.mapNotNull { it.directory }
        } else listOf(Environment.getExternalStorageDirectory()) + getExternalFilesDirs(null).mapNotNull {
            // Before API 30 the per-app external path identifies removable volumes.
            val suffix = "/Android/data/$packageName/files"
            it?.absolutePath?.takeIf { path -> path.endsWith(suffix) }?.removeSuffix(suffix)?.let(::File)
        }
        require(roots.any {
            val root = it.canonicalPath + File.separator
            file.path.startsWith(root) && !file.path.removePrefix(root).startsWith("Android/", ignoreCase = true)
        } && file.isFile && file.canRead())
        return Uri.fromFile(file)
    }

    // Only path-based readers stage. Never use DISPLAY_NAME, _data or an
    // untrusted document ID as a path; never modify the provider's original.
    private fun stage(uri: Uri, suffix: String): File {
        require(suffix in setOf(
            "pdf", "epub", "doc", "docx", "odt", "rtf", "txt", "img",
            "xlsx", "xlsm", "xltx", "xltm", "xls", "xlt", "ods", "ots", "csv", "tsv",
            "pptx", "pptm", "ppsx", "ppsm", "potx", "potm", "odp", "otp", "fodp", "ppt"
        ))
        staged?.let { return it }
        val dest = newStage(cacheDir, suffix)
        synchronized(this) {
            if (closed) { dest.delete(); throw IOException() }
            staged = dest
        }
        val limit = 256L * 1024 * 1024
        contentResolver.openAssetFileDescriptor(uri, "r", cancellation)?.use { asset ->
            reading = asset
            check(!closed)
            if (asset.length > limit) throw AttachmentTooLarge()
            asset.createInputStream().use { input ->
                synchronized(this) { check(!closed); dest.outputStream() }.use { out ->
                    val bytes = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        cancellation.throwIfCanceled()
                        val n = input.read(bytes)
                        if (n < 0) break
                        total += n
                        if (total > limit) throw AttachmentTooLarge()
                        out.write(bytes, 0, n)
                    }
                }
            }
        } ?: throw IOException()
        reading = null
        return dest
    }

    override fun onDestroy() {
        synchronized(this) {
            closed = true
            staged?.delete()
        }
        io.shutdownNow()
        // Cancellation can call into a slow provider. Never block final Back on it.
        Thread {
            try { reading?.close() } catch (_: IOException) {}
            cancellation.cancel()
        }.start()
        super.onDestroy()
    }

    private class AttachmentTooLarge : IOException()
    companion object {
        private var swept = false
        @Synchronized private fun newStage(cache: File, suffix: String): File {
            val dir = File(cache, "external-viewer")
            dir.mkdirs()
            if (!swept) {
                // Only on first allocation in this process, before any live file.
                dir.listFiles()?.filter { it.isFile }?.forEach { it.delete() }
                swept = true
            }
            return File.createTempFile("view-", ".$suffix", dir)
        }
    }
}
