package com.acautomaton.receipt.tamer

import android.app.DownloadManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import java.io.File
import java.io.InputStream
import androidx.annotation.RequiresApi

/**
 * DownloadHelper - 文件下载辅助类
 *
 * 使用 MediaStore API 将文件保存到公共 Download/ReceiptTamer 目录
 * - Android 10+: 使用 MediaStore API，无需权限
 * - Android 9及以下: 使用传统文件操作，需要 WRITE_EXTERNAL_STORAGE 权限
 */
object DownloadHelper {
    private const val BASE_DIR = "ReceiptTamer"

    fun saveToDownloadDirectory(
        context: Context, fileName: String, bytes: ByteArray, subDir: String = ""
    ) = save(context, fileName, subDir) { bytes.inputStream() }

    fun copyToDownloadDirectory(
        context: Context, sourcePath: String, customFileName: String? = null, subDir: String = ""
    ): Map<String, Any?> {
        val source = File(sourcePath)
        return save(context, customFileName ?: source.name, subDir) { source.inputStream() }
    }

    private fun save(
        context: Context, name: String, subDir: String, source: () -> InputStream
    ): Map<String, Any?> = try {
        require(name.isNotBlank() && File(name).name == name && name != "." && name != "..")
        require(subDir.isEmpty() || subDir.split('/').all { it.isNotBlank() && it != "." && it != ".." })
        source().use { input ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                saveWithMediaStore(context, name, input, subDir)
            } else {
                saveWithTraditionalMethod(context, name, input, subDir)
            }
        }
    } catch (e: Exception) {
        LogHelper.e("FILE", "下载目录保存失败")
        mapOf("success" to false, "error" to "无法保存文件，请检查可用空间和权限")
    }

    /**
     * 获取 Download/ReceiptTamer/[subDir] 目录路径
     * 用于在 UI 中显示保存位置
     *
     * @param subDir 子目录路径
     * @return 目录路径字符串
     */
    fun getDownloadDirectoryPath(subDir: String = ""): String {
        val basePath = "${Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)}/$BASE_DIR"
        return if (subDir.isNotEmpty()) {
            "$basePath/$subDir"
        } else {
            basePath
        }
    }

    /** 优先在系统文件管理器中定位到实际存在的目录，首次导出前退回上级。 */
    fun openFileManager(context: Context, subDir: String = ""): Boolean {
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val root = File(downloads, BASE_DIR)
        val requested = File(root, subDir)
        val directory = when {
            requested.isDirectory -> requested
            root.isDirectory -> root
            else -> downloads
        }
        val relative = directory.relativeTo(downloads).invariantSeparatorsPath
        val path = listOf(Environment.DIRECTORY_DOWNLOADS, relative)
            .filter(String::isNotEmpty).joinToString("/")
        val uri = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents", "primary:$path"
        )
        val showFolder = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
        }
        if (tryStart(context, showFolder)) return true
        if (tryOpenFileManagerWithPath(context, directory.absolutePath)) return true
        return tryStart(context, Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))
    }

    // Android 的软件包可见性限制可能使 resolveActivity 返回空，即使目标支持该操作。
    private fun tryStart(context: Context, intent: Intent): Boolean {
        return try {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: ActivityNotFoundException) {
            LogHelper.d("FILE", "系统没有对应的处理程序")
            false
        } catch (_: SecurityException) {
            LogHelper.w("FILE", "系统拒绝打开文件或目录")
            false
        }
    }

    /**
     * 尝试打开厂商文件管理器并传递路径参数
     * 注意：这是厂商特定的实现，不是标准 Android API
     */
    private fun tryOpenFileManagerWithPath(context: Context, targetPath: String): Boolean {
        // 常见文件管理器包名及其路径参数名称（厂商特定）
        val fileManagers = listOf(
            Pair("com.sec.android.app.myfiles", "path"),           // Samsung
            Pair("com.mi.android.globalFileexplorer", "current_dir"), // Xiaomi
            Pair("com.huawei.hidisk", "path"),                      // Huawei
            Pair("com.oplus.filemanager", "path"),                  // OnePlus/Oppo
            Pair("com.vivo.filemanager", "path"),                   // Vivo
        )

        for (fm in fileManagers) {
            try {
                val intent = context.packageManager.getLaunchIntentForPackage(fm.first)
                if (intent != null) {
                    intent.action = Intent.ACTION_VIEW
                    intent.putExtra(fm.second, targetPath)
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(intent)
                    LogHelper.i("FILE", "已打开文件管理器")
                    return true
                }
            } catch (e: Exception) {
                LogHelper.d("FILE", "${fm.first} 不可用")
            }
        }
        return false
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun saveWithMediaStore(
        context: Context, fileName: String, input: InputStream, subDir: String
    ): Map<String, Any?> {
        val resolver = context.contentResolver
        val folder = listOf(Environment.DIRECTORY_DOWNLOADS, BASE_DIR, subDir)
            .filter { it.isNotEmpty() }.joinToString("/")
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, getMimeType(fileName))
            put(MediaStore.Downloads.RELATIVE_PATH, folder)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
        try {
            checkNotNull(resolver.openOutputStream(uri)).use { output -> input.copyTo(output) }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            check(resolver.update(uri, values, null, null) == 1)
            // MediaStore resolves collisions itself and can also normalize a display name.
            val columns = arrayOf(MediaStore.Downloads.DISPLAY_NAME, MediaStore.Downloads.IS_PENDING)
            val name = checkNotNull(resolver.query(uri, columns, null, null, null)).use { row ->
                check(row.moveToFirst() && row.getInt(1) == 0)
                checkNotNull(row.getString(0)).also { check(it.isNotBlank()) }
            }
            return saved(File(getDownloadDirectoryPath(subDir), name), uri)
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }

    private fun saveWithTraditionalMethod(
        context: Context, fileName: String, input: InputStream, subDir: String
    ): Map<String, Any?> {
        val dir = File(getDownloadDirectoryPath(subDir))
        check(dir.isDirectory || dir.mkdirs())
        val original = File(dir, fileName)
        var target = original
        var n = 0
        val extension = original.extension.let { if (it.isEmpty()) "" else ".$it" }
        // Reserve a new path atomically. Never truncate an existing export.
        while (!target.createNewFile()) {
            target = File(dir, "${original.nameWithoutExtension} (${++n})$extension")
        }
        try {
            target.outputStream().use { output -> input.copyTo(output) }
            return saved(target, FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", target))
        } catch (e: Exception) {
            target.delete()
            throw e
        }
    }

    private fun saved(file: File, uri: Uri) = mapOf(
        "success" to true, "path" to file.absolutePath,
        "uri" to uri.toString(), "fileName" to file.name
    )

    /**
     * 根据文件扩展名获取 MIME 类型
     */
    private fun getMimeType(fileName: String): String {
        val extension = fileName.substringAfterLast(".").lowercase()
        return when (extension) {
            "pdf" -> "application/pdf"
            "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            "xls" -> "application/vnd.ms-excel"
            "zip" -> "application/zip"
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "txt" -> "text/plain"
            "json" -> "application/json"
            "apk" -> "application/vnd.android.package-archive"
            else -> "application/octet-stream"
        }
    }

    /**
     * 列出 Download/ReceiptTamer/[subDir] 目录下的文件
     * 使用 MediaStore 查询（Android 10+）或直接文件操作（Android 9及以下）
     *
     * @param context Application context
     * @param subDir 子目录路径，如 "materials/20260331"
     * @return 文件列表，每个文件包含 name、path、size、date、uri 字段
     */
    fun listFilesInDirectory(context: Context, subDir: String = ""): List<Map<String, Any?>> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            listFilesWithMediaStore(context, subDir)
        } else {
            listFilesWithTraditionalMethod(context, subDir)
        }
    }

    // Recheck the selected entry, then verify and restore the same private bytes.
    fun stageSavedDocument(context: Context, subDir: String, name: String, uri: String): String? {
        val suffix = name.substringAfterLast('.', "").lowercase()
        if (!subDir.matches(Regex("(backup|materials)(?:/[0-9]{8})?"))) return null
        if (subDir.startsWith("backup")) {
            if (suffix != "zip") return null
        } else if (suffix != "pdf" && suffix != "xlsx") return null
        val listed = listFilesInDirectory(context, subDir)
            .any { it["name"] == name && it["uri"] == uri }
        if (!listed) return null

        val target = File.createTempFile("receipt_document_", ".$suffix", context.cacheDir)
        try {
            requireNotNull(context.contentResolver.openInputStream(uri.toUri())).use { source ->
                target.outputStream().use { output -> source.copyTo(output) }
            }
            return target.path
        } catch (e: Exception) {
            target.delete()
            throw e
        }
    }

    /**
     * Android 10+: 使用 MediaStore 查询文件列表
     */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun listFilesWithMediaStore(context: Context, subDir: String): List<Map<String, Any?>> {
        val resolver = context.contentResolver

        // 构建相对路径
        val relativePath = if (subDir.isNotEmpty()) {
            "${Environment.DIRECTORY_DOWNLOADS}/$BASE_DIR/$subDir"
        } else {
            "${Environment.DIRECTORY_DOWNLOADS}/$BASE_DIR"
        }

        // 只列出当前目录的直属文件。前缀匹配会把日期子目录中的文件也
        // 返回到父目录，造成归档页看起来像是重复导出了一份。
        // MediaStore 通常会规范化为尾随斜杠，同时兼容少数实现保留原值。
        val normalizedPath = relativePath.trimEnd('/')
        val selection =
            "${MediaStore.Downloads.RELATIVE_PATH} IN (?, ?) AND " +
                "${MediaStore.Downloads.MIME_TYPE} IS NOT NULL"
        val selectionArgs = arrayOf(normalizedPath, "$normalizedPath/")

        val cursor = resolver.query(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            arrayOf(
                MediaStore.Downloads._ID,
                MediaStore.Downloads.DISPLAY_NAME,
                MediaStore.Downloads.SIZE,
                MediaStore.Downloads.DATE_MODIFIED,
                MediaStore.Downloads.RELATIVE_PATH,
                MediaStore.MediaColumns.DATA
            ),
            selection,
            selectionArgs,
            "${MediaStore.Downloads.DATE_MODIFIED} DESC"
        )

        val files = mutableListOf<Map<String, Any?>>()

        checkNotNull(cursor) { "目录查询失败" }.use {
            val idColumn = it.getColumnIndex(MediaStore.Downloads._ID)
            val nameColumn = it.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
            val sizeColumn = it.getColumnIndex(MediaStore.Downloads.SIZE)
            val dateColumn = it.getColumnIndex(MediaStore.Downloads.DATE_MODIFIED)
            val pathColumn = it.getColumnIndex(MediaStore.MediaColumns.DATA)

            while (it.moveToNext()) {
                val id = it.getLong(idColumn)
                val name = it.getString(nameColumn) ?: ""
                val size = it.getLong(sizeColumn)
                val date = it.getLong(dateColumn) * 1000 // 转换为毫秒
                val fullPath = it.getString(pathColumn) ?: ""

                // 构建内容 URI
                val uri = Uri.withAppendedPath(MediaStore.Downloads.EXTERNAL_CONTENT_URI, id.toString())

                files.add(mapOf(
                    "name" to name,
                    "path" to fullPath,
                    "size" to size,
                    "date" to date,
                    "uri" to uri.toString()
                ))
            }
        }

        LogHelper.i("FILE", "查询到 ${files.size} 个文件")
        return files
    }

    /**
     * Android 9及以下: 使用传统文件操作列出文件
     */
    private fun listFilesWithTraditionalMethod(context: Context, subDir: String): List<Map<String, Any?>> {
        val downloadDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val subPath = if (subDir.isNotEmpty()) {
            "$BASE_DIR/$subDir"
        } else {
            BASE_DIR
        }
        val targetDir = File(downloadDir, subPath)

        if (!targetDir.exists() || !targetDir.isDirectory) {
            return emptyList()
        }

        val files = checkNotNull(targetDir.listFiles()) { "文件查询失败" }

        return files
            .filter { it.isFile }
            .sortedByDescending { it.lastModified() }
            .map { file ->
                mapOf(
                    "name" to file.name,
                    "path" to file.absolutePath,
                    "size" to file.length(),
                    "date" to file.lastModified(),
                    "uri" to FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file).toString()
                )
            }
    }

    /**
     * 列出 Download/ReceiptTamer 下的所有子目录
     * 用于按日期分组显示
     *
     * @param context Application context
     * @param parentDir 父目录路径，如 "materials" 或 "backup"
     * @return 子目录列表，每个包含 name、path 字段
     */
    fun listSubDirectories(context: Context, parentDir: String = ""): List<Map<String, Any?>> {
        val basePath = if (parentDir.isNotEmpty()) "$BASE_DIR/$parentDir" else BASE_DIR
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            listSubDirsWithMediaStore(context, basePath)
        } else {
            listSubDirsTraditional(basePath)
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun listSubDirsWithMediaStore(context: Context, basePath: String): List<Map<String, Any?>> {
        val resolver = context.contentResolver
        val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/$basePath"

        val selection = "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?"
        val selectionArgs = arrayOf("$relativePath/%")

        val cursor = resolver.query(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.Downloads.RELATIVE_PATH),
            selection,
            selectionArgs,
            null
        )

        val dirs = mutableSetOf<String>()

        checkNotNull(cursor) { "目录查询失败" }.use {
            val pathColumn = it.getColumnIndex(MediaStore.Downloads.RELATIVE_PATH)
            while (it.moveToNext()) {
                val path = it.getString(pathColumn) ?: ""
                // 提取直接子目录名
                val remaining = path.removePrefix(relativePath + "/")
                val subDir = remaining.split("/").firstOrNull()
                if (subDir != null && subDir.isNotEmpty()) {
                    dirs.add(subDir)
                }
            }
        }

        // 返回相对路径（不包含 ReceiptTamer/ 前缀）
        // 例如：从 "ReceiptTamer/materials/20260331" 提取 "materials/20260331"
        val pathPrefix = "$BASE_DIR/"
        return dirs.sortedDescending().map { dir ->
            val fullPath = "$basePath/$dir"
            // 移除 ReceiptTamer/ 前缀，得到相对路径如 "materials/20260331"
            val relativePath = if (fullPath.startsWith(pathPrefix)) {
                fullPath.removePrefix(pathPrefix)
            } else {
                fullPath
            }
            mapOf(
                "name" to dir,
                "path" to relativePath
            )
        }
    }

    private fun listSubDirsTraditional(basePath: String): List<Map<String, Any?>> {
        val downloadDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val targetDir = File(downloadDir, basePath)

        if (!targetDir.exists() || !targetDir.isDirectory) {
            return emptyList()
        }

        val subDirs = checkNotNull(targetDir.listFiles()) { "目录查询失败" }.filter { it.isDirectory }
        val pathPrefix = "$BASE_DIR/"

        return subDirs
            .sortedByDescending { it.name }
            .map { dir ->
                val fullPath = "$basePath/${dir.name}"
                // 移除 ReceiptTamer/ 前缀，得到相对路径如 "materials/20260331"
                val relativePath = if (fullPath.startsWith(pathPrefix)) {
                    fullPath.removePrefix(pathPrefix)
                } else {
                    fullPath
                }
                mapOf(
                    "name" to dir.name,
                    "path" to relativePath
                )
            }
    }

    /**
     * 分享文件
     * 使用系统分享功能分享指定文件
     *
     * @param context Application context
     * @param fileUri 文件 URI（MediaStore URI 或 file:// URI）
     * @param fileName 文件名（用于显示）
     * @param mimeType 文件 MIME 类型
     * @return 是否成功启动分享
     */
    fun shareFile(context: Context, fileUri: String, fileName: String, mimeType: String): Boolean {
        return try {
            val uri = resolveShareUri(context, fileUri)
            val intent = Intent(Intent.ACTION_SEND).apply {
                setType(mimeType)
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, fileName)
                // 使用 ClipData 设置文件名显示
                val clip = android.content.ClipData.newRawUri(fileName, uri)
                setClipData(clip)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

            val chooser = Intent.createChooser(intent, "分享文件").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

            tryStart(context, chooser)
        } catch (e: Exception) {
            LogHelper.e("FILE", "分享文件失败: ${e.message}", e)
            false
        }
    }

    /**
     * 使用系统默认应用打开已保存的文件。
     */
    fun openFile(context: Context, fileUri: String, fileName: String, mimeType: String): Boolean {
        return try {
            val uri = resolveShareUri(context, fileUri)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mimeType)
                clipData = android.content.ClipData.newRawUri(fileName, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            tryStart(context, intent)
        } catch (e: Exception) {
            LogHelper.e("FILE", "打开已保存文件失败: ${e.message}", e)
            false
        }
    }

    /**
     * 在一个系统分享面板中分享多个文件。
     */
    fun shareFiles(
        context: Context,
        fileUris: List<String>,
        fileNames: List<String>
    ): Boolean {
        if (fileUris.isEmpty()) return false
        return try {
            val uris = ArrayList(fileUris.map { resolveShareUri(context, it) })
            val clipData = android.content.ClipData.newRawUri(
                fileNames.firstOrNull() ?: "报销材料",
                uris.first()
            )
            for (index in 1 until uris.size) {
                clipData.addItem(android.content.ClipData.Item(uris[index]))
            }
            val intent = Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                type = "*/*"
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                putExtra(Intent.EXTRA_SUBJECT, "报销材料")
                setClipData(clipData)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val chooser = Intent.createChooser(intent, "分享报销材料").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            tryStart(context, chooser)
        } catch (e: Exception) {
            LogHelper.e("FILE", "批量分享文件失败: ${e.message}", e)
            false
        }
    }

    private fun resolveShareUri(context: Context, value: String): Uri {
        val parsed = value.toUri()
        if (parsed.scheme == "content") return parsed
        val file = if (parsed.scheme == "file") {
            File(requireNotNull(parsed.path))
        } else {
            File(value)
        }
        return FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file
        )
    }
}
