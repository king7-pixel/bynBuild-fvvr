package com.bashar.bashar_downloader

import android.app.DownloadManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.database.Cursor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.bashar.downloader/native"
    private var pendingShare: Map<String, String?>? = null
    private var methodChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialShare" -> {
                    result.success(pendingShare)
                    pendingShare = null
                }
                "saveSharedVideo" -> {
                    val uriText = call.argument<String>("uri")
                    if (uriText.isNullOrBlank()) {
                        result.error("NO_SHARED_FILE", "لم يتم استلام ملف فيديو", null)
                    } else {
                        try {
                            result.success(copySharedVideo(Uri.parse(uriText)))
                        } catch (e: Exception) {
                            result.error("SAVE_SHARED_FILE", e.message ?: "تعذر حفظ الملف المشترك", null)
                        }
                    }
                }
                "startDownload" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) result.error("BAD_URL", "رابط غير صالح", null)
                    else try { result.success(enqueueDownload(url)) }
                    catch (e: Exception) { result.error("DOWNLOAD_ERROR", e.message ?: "تعذر بدء التنزيل", null) }
                }
                "getDownloads" -> result.success(queryDownloads())
                "openUrl" -> {
                    val target = call.arguments as? String
                    if (target.isNullOrBlank()) result.error("BAD_URL", "رابط غير صالح", null)
                    else try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(target)))
                        result.success(true)
                    } catch (e: Exception) { result.error("OPEN_URL_ERROR", e.message ?: "تعذر فتح الرابط", null) }
                }
                else -> result.notImplemented()
            }
        }
        pendingShare = pendingShare ?: extractShare(intent)
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        pendingShare = extractShare(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val shared = extractShare(intent)
        if (shared != null) {
            pendingShare = shared
            methodChannel?.invokeMethod("sharedContentReceived", shared)
        }
    }

    private fun extractShare(source: Intent?): Map<String, String?>? {
        if (source == null) return null
        return when (source.action) {
            Intent.ACTION_SEND -> {
                val text = source.getStringExtra(Intent.EXTRA_TEXT)
                val stream = if (Build.VERSION.SDK_INT >= 33) {
                    source.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    source.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                }
                if (text.isNullOrBlank() && stream == null) null
                else mapOf("text" to text, "uri" to stream?.toString(), "mimeType" to source.type)
            }
            Intent.ACTION_VIEW -> mapOf("text" to source.dataString, "uri" to null, "mimeType" to null)
            else -> null
        }
    }

    private fun copySharedVideo(source: Uri): String {
        val resolver = contentResolver
        val mime = resolver.getType(source) ?: "video/mp4"
        require(mime.startsWith("video/")) { "الملف المشارك ليس فيديو" }
        val displayName = resolver.query(source, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        } ?: "shared_video.mp4"
        val safeName = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "shared_video.mp4" }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, "BASHAR_$safeName")
                put(MediaStore.Video.Media.MIME_TYPE, mime)
                put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/BASHAR")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val target = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("تعذر إنشاء ملف في مجلد التنزيلات")
            try {
                resolver.openInputStream(source).use { input ->
                    requireNotNull(input) { "تعذر قراءة الملف المشارك" }
                    resolver.openOutputStream(target).use { output ->
                        requireNotNull(output) { "تعذر كتابة الملف" }
                        input.copyTo(output)
                    }
                }
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                resolver.update(target, done, null, null)
            } catch (e: Exception) {
                resolver.delete(target, null, null)
                throw e
            }
            return "تم حفظ $safeName في Downloads/BASHAR"
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "BASHAR")
            if (!dir.exists()) dir.mkdirs()
            val target = File(dir, "BASHAR_$safeName")
            resolver.openInputStream(source).use { input ->
                requireNotNull(input) { "تعذر قراءة الملف المشارك" }
                FileOutputStream(target).use { output -> input.copyTo(output) }
            }
            return "تم حفظ $safeName في Downloads/BASHAR"
        }
    }

    private fun enqueueDownload(rawUrl: String): Long {
        val uri = Uri.parse(rawUrl.trim())
        require(uri.scheme == "https" || uri.scheme == "http") { "يسمح بروابط HTTP وHTTPS فقط" }
        val path = uri.lastPathSegment ?: "video.mp4"
        val safeName = path.substringBefore('?').replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "bashar_video.mp4" }
        val extension = safeName.substringAfterLast('.', "").lowercase()
        require(extension in listOf("mp4", "m4v", "mov", "webm", "3gp")) {
            "هذا ليس رابط ملف فيديو مباشر بامتداد معروف. رابط المنشور وحده لا يكفي للتنزيل."
        }
        val request = DownloadManager.Request(uri)
            .setTitle(safeName)
            .setDescription("BASHAR Downloader")
            .setMimeType("video/*")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(false)
            .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, "BASHAR_$safeName")
        val manager = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        return manager.enqueue(request)
    }

    private fun queryDownloads(): List<Map<String, Any?>> {
        val manager = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        val cursor: Cursor = manager.query(DownloadManager.Query())
        val result = mutableListOf<Map<String, Any?>>()
        cursor.use {
            val idCol = it.getColumnIndex(DownloadManager.COLUMN_ID)
            val titleCol = it.getColumnIndex(DownloadManager.COLUMN_TITLE)
            val statusCol = it.getColumnIndex(DownloadManager.COLUMN_STATUS)
            val bytesCol = it.getColumnIndex(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
            val totalCol = it.getColumnIndex(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
            val uriCol = it.getColumnIndex(DownloadManager.COLUMN_LOCAL_URI)
            val reasonCol = it.getColumnIndex(DownloadManager.COLUMN_REASON)
            while (it.moveToNext()) result.add(mapOf(
                "id" to it.getLong(idCol), "title" to it.getString(titleCol),
                "status" to it.getInt(statusCol), "downloaded" to it.getLong(bytesCol),
                "total" to it.getLong(totalCol), "localUri" to it.getString(uriCol),
                "reason" to it.getInt(reasonCol)
            ))
        }
        return result
    }
}
