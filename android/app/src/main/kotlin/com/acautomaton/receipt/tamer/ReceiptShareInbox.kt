package com.acautomaton.receipt.tamer

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.core.content.IntentCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Accept streams while their grant is live, independently of Dart startup. */
internal class ReceiptShareInbox(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.acautomaton.receipt.tamer/inbox")
    private val ui = Handler(Looper.getMainLooper())
    private val resolver = context.contentResolver
    private val root = File(context.noBackupFilesDir, "receipt_inbox")
    private var ready = false
    // Keep the live intent separate from files deferred before process startup.
    private val received = linkedSetOf<File>()
    private var failed = 0
    @Volatile private var closed = false

    companion object {
        // Finish a pending copy before the next Activity enumerates the inbox.
        private val worker = Executors.newSingleThreadExecutor()

        fun accepts(intent: Intent?) = intent?.action == Intent.ACTION_SEND ||
            intent?.action == Intent.ACTION_SEND_MULTIPLE
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> worker.execute {
                    try {
                        val files = pending()
                        val batch = batch(files, received, failed)
                        received.clear()
                        failed = 0
                        ready = true
                        ui.post { if (!closed) result.success(batch) }
                    } catch (_: Exception) {
                        ui.post { if (!closed) result.error("INBOX_READ", "无法读取待办", null) }
                    }
                }
                "remove" -> {
                    val paths = (call.arguments as? List<*>)?.filterIsInstance<String>()?.toSet().orEmpty()
                    worker.execute {
                        val removed = paths.filter { path ->
                            val file = File(path)
                            val folder = file.parentFile
                            if (folder == null || folder.parentFile != root || !folder.name.matches(Regex("[0-9a-f]{64}")) ||
                                file.name == "." || file.name == "..") return@filter false
                            runCatching {
                                val done = !file.exists() || (file.isFile && file.delete())
                                if (done) folder.delete() // Only succeeds for an empty folder.
                                done
                            }.getOrDefault(false)
                        }
                        ui.post { if (!closed) result.success(removed) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        closed = true
        channel.setMethodCallHandler(null)
    }

    fun accept(intent: Intent) {
        worker.execute {
            val uris = linkedSetOf<Uri>()
            try {
                // System UI can restore a share task after a package update
                // with just the action and MIME type, without any new files.
                if (intent.clipData == null && !intent.hasExtra(Intent.EXTRA_STREAM)) return@execute
                if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                    IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                        ?.filterIsInstance<Uri>()?.let { uris.addAll(it) }
                } else {
                    IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                        ?.let { uris.add(it) }
                }
            } catch (_: Exception) {
                // A bad EXTRA_STREAM must not hide grants supplied via ClipData.
            }
            try {
                intent.clipData?.let { clip ->
                    for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            } catch (_: Exception) {
                // A malformed intent must never abort the Activity.
            }
            val loaded = uris.mapNotNull { uri ->
                try { stage(uri) } catch (_: Exception) { null }
            }
            val errors = if (uris.isEmpty()) 1 else uris.size - loaded.size
            val files = loaded.distinct()
            if (!ready) {
                received.addAll(files)
                failed += errors
            } else {
                val next = batch(files, files, errors)
                ui.post { if (!closed) channel.invokeMethod("received", next) }
            }
        }
    }

    private fun pending(): List<File> {
        if (!root.exists()) return emptyList()
        val files = mutableListOf<File>()
        for (entry in requireNotNull(root.listFiles())) {
            if (entry.isFile && entry.name.endsWith(".part")) {
                entry.delete()
            } else if (entry.isDirectory) {
                val children = entry.listFiles().orEmpty()
                files.addAll(children.filter { it.isFile })
                if (children.isEmpty()) entry.delete()
            }
        }
        return files.sortedBy { it.lastModified() }
    }

    private fun batch(files: List<File>, incoming: Collection<File>, errors: Int) = mapOf(
        "paths" to files.map { it.absolutePath },
        "incomingPaths" to incoming.map { it.absolutePath },
        "failed" to errors
    )

    private fun stage(uri: Uri): File {
        require(uri.scheme == "content")
        if (!root.exists()) check(root.mkdirs())
        val tmp = File.createTempFile("stream-", ".part", root)
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            requireNotNull(resolver.openInputStream(uri)).use { stream ->
                DigestInputStream(stream, digest).use { input ->
                    tmp.outputStream().buffered().use { output -> input.copyTo(output) }
                }
            }
            val format = formatOf(tmp)
            val name = displayName(uri, format)
            val key = digest.digest().joinToString("") { "%02x".format(it) }
            val folder = File(root, key)
            if (!folder.exists()) check(folder.mkdir())
            // A second provider may send the same bytes with a different name.
            folder.listFiles()?.firstOrNull { it.isFile }?.let { return it }
            val file = File(folder, name)
            if (!file.exists()) check(tmp.renameTo(file))
            return file
        } finally {
            tmp.delete()
        }
    }

    private fun formatOf(file: File): String {
        val header = file.inputStream().use { input ->
            val bytes = ByteArray(1024)
            String(bytes, 0, input.read(bytes).coerceAtLeast(0), Charsets.ISO_8859_1)
        }
        if (header.contains("%PDF-")) {
            val input = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            val document = try {
                PdfRenderer(input)
            } catch (_: SecurityException) {
                // Android may need a password. Keep the original for manual entry.
                input.close()
                return "pdf"
            } catch (error: Exception) {
                input.close()
                throw error
            }
            document.use { require(it.pageCount > 0) }
            return "pdf"
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0)
        return when (bounds.outMimeType) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            "image/bmp" -> "bmp"
            "image/heif", "image/heic" -> "heic"
            "image/avif" -> "avif"
            else -> "img"
        }
    }

    private fun displayName(uri: Uri, format: String): String {
        val raw = runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull().orEmpty()
        val clean = raw.replace(Regex("""[/\\\p{Cc}\p{Cf}]"""), "_").trim().trim('.')
        val ext = clean.substringAfterLast('.', "").lowercase()
        val stem = clean.substringBeforeLast('.').ifBlank { "分享文件" }
        val suffix = if (ext == format || (ext == "jpeg" && format == "jpg")) clean.substringAfterLast('.') else format
        val name = "$stem.$suffix"
        return if (name.toByteArray().size <= 255) name else "${stem.take(60)}.$suffix"
    }
}
