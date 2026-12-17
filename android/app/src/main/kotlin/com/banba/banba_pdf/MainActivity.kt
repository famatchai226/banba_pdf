package com.banba.banba_pdf

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Reçoit les documents ouverts depuis d'autres applications (ACTION_VIEW) et les
 * transmet à Dart via le canal "banba/open_file" : le fichier est copié dans
 * le cache, Dart reçoit {path, name}.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private val EXTENSIONS = mapOf(
            "application/pdf" to "pdf",
            "text/plain" to "txt",
            "text/markdown" to "md",
            "text/x-markdown" to "md",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document" to "docx",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" to "xlsx",
            "application/vnd.ms-excel" to "xls",
            "text/csv" to "csv",
            "text/comma-separated-values" to "csv",
            "application/csv" to "csv",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation" to "pptx",
        )
    }

    private var channel: MethodChannel? = null
    private var initialIntentHandled = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "banba/open_file").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialFile" -> {
                        if (initialIntentHandled) {
                            result.success(null)
                        } else {
                            initialIntentHandled = true
                            copyFromIntent(intent, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "banba/export").setMethodCallHandler { call, result ->
            if (call.method != "saveToDownloads") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            val name = call.argument<String>("name")
            val mime = call.argument<String>("mime")
            if (path == null || name == null || mime == null) {
                result.error("args", "path, name et mime sont requis", null)
                return@setMethodCallHandler
            }
            Thread {
                try {
                    val saved = saveToDownloads(File(path), name, mime)
                    runOnUiThread { result.success(saved) }
                } catch (e: Exception) {
                    runOnUiThread { result.error("export", e.message, null) }
                }
            }.start()
        }
    }

    /**
     * Copie [source] dans Téléchargements/Banba. Renvoie le chemin public du
     * fichier (Android ajoute « (1) » si le nom existe déjà).
     */
    private fun saveToDownloads(source: File, name: String, mime: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Banba")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore a refusé le fichier")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    source.inputStream().use { it.copyTo(out) }
                } ?: throw IllegalStateException("Écriture impossible")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            var finalName = name
            resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) finalName = c.getString(0)
            }
            @Suppress("DEPRECATION")
            val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            return File(File(dir, "Banba"), finalName).absolutePath
        }
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Banba")
        dir.mkdirs()
        val base = name.substringBeforeLast('.')
        val ext = name.substringAfterLast('.', "")
        var target = File(dir, name)
        var n = 1
        while (target.exists()) {
            target = File(dir, if (ext.isEmpty()) "$base ($n)" else "$base ($n).$ext")
            n++
        }
        source.copyTo(target)
        return target.absolutePath
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val ch = channel ?: return
        Thread {
            val file = extract(intent)
            if (file != null) runOnUiThread { ch.invokeMethod("fileOpened", file) }
        }.start()
    }

    private fun copyFromIntent(intent: Intent?, result: MethodChannel.Result) {
        Thread {
            val file = try { extract(intent) } catch (e: Exception) { null }
            runOnUiThread { result.success(file) }
        }.start()
    }

    private fun extract(intent: Intent?): Map<String, String>? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null
        return try {
            val name = displayName(uri)
            val dir = File(cacheDir, "incoming").apply { mkdirs() }
            val target = File(dir, name)
            contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { input.copyTo(it) }
            } ?: return null
            mapOf("path" to target.absolutePath, "name" to name)
        } catch (e: Exception) {
            null
        }
    }

    private fun displayName(uri: Uri): String {
        var name: String? = null
        if (uri.scheme == "content") {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) name = c.getString(0)
            }
        }
        if (name.isNullOrBlank()) name = uri.lastPathSegment?.substringAfterLast('/')
        var safe = (name ?: "document").replace(Regex("[\\\\/:*?\"<>|]"), "_")
        // Ajoute l'extension d'après le type MIME si le nom n'en a pas.
        if (!safe.contains('.')) {
            val ext = EXTENSIONS[contentResolver.getType(uri)]
                ?: MimeTypeMap.getSingleton().getExtensionFromMimeType(contentResolver.getType(uri))
            if (ext != null) safe += ".$ext"
        }
        return safe
    }
}
