package com.acautomaton.receipt.tamer

import android.content.res.AssetFileDescriptor
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.Manifest
import android.content.pm.PackageManager
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.benjaminwan.ocrlibrary.OcrEngine
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.Executors
import android.os.Handler
import android.os.Looper

/**
 * MainActivity - Flutter应用主Activity
 *
 * 集成 Paddle-Lite OCR 功能 (使用 RapidOcrAndroidOnnx 库)
 * 集成 MNN LLM 功能 (使用 Qwen3.5-0.8B MNN 模型)
 */
class MainActivity : FlutterActivity() {

    companion object {
        // 延迟加载 MNN 库，避免在不支持 arm64-v8a 的进程上崩溃
        private var mnnLibLoaded = false
        private var mnnLibLoadAttempted = false
        private val mnnLoadLatch = CountDownLatch(1)

        /**
         * 检查 MNN 库是否已加载（非阻塞）
         */
        private fun isMnnLibLoaded(): Boolean {
            return mnnLibLoaded
        }

        /**
         * 等待 MNN 库加载完成（可阻塞，应在后台线程调用）
         */
        private fun waitForMnnLibLoaded(timeoutMs: Long = 10000): Boolean {
            if (mnnLibLoaded) return true
            return try {
                mnnLoadLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
                mnnLibLoaded
            } catch (e: InterruptedException) {
                LogHelper.w("APP", "等待MNN库加载被中断: ${e.message}")
                false
            }
        }

        /**
         * 同步加载 MNN 库（应在后台线程调用）
         */
        private fun loadMnnLibrarySync(nativeLibraryDir: String?): Boolean {
            if (mnnLibLoadAttempted) return mnnLibLoaded
            mnnLibLoadAttempted = true

            val installedNativeAbi = getNativeAbiFromLibraryDir(nativeLibraryDir)
            if (installedNativeAbi != "arm64-v8a") {
                LogHelper.w(
                    "LLM",
                    "MNN 需要 arm64-v8a 进程，当前 native ABI: $installedNativeAbi，nativeLibraryDir: $nativeLibraryDir，跳过加载"
                )
                mnnLoadLatch.countDown()
                return false
            }

            return try {
                System.loadLibrary("mnn_jni")
                mnnLibLoaded = true
                LogHelper.i("LLM", "MNN 库加载成功")
                mnnLoadLatch.countDown()
                true
            } catch (e: UnsatisfiedLinkError) {
                LogHelper.e("LLM", "MNN 库加载失败", e)
                mnnLoadLatch.countDown()
                false
            }
        }

        /**
         * 在后台线程预加载 MNN 库
         */
        private fun preloadMnnLibraryAsync(nativeLibraryDir: String?) {
            if (mnnLibLoadAttempted) return

            Thread {
                loadMnnLibrarySync(nativeLibraryDir)
            }.start()
        }

        private fun getNativeAbiFromLibraryDir(nativeLibraryDir: String?): String {
            val path = nativeLibraryDir.orEmpty()
            return when {
                path.contains("arm64", ignoreCase = true) -> "arm64-v8a"
                path.contains("x86_64", ignoreCase = true) -> "x86_64"
                path.contains("armeabi-v7a", ignoreCase = true) -> "armeabi-v7a"
                path.contains("armeabi", ignoreCase = true) -> "armeabi-v7a"
                else -> "unknown"
            }
        }
    }

    // Native method to disable OpenMP affinity (prevents crash on Xiaomi devices)
    private external fun setOmpAffinityDisabled()
    // Native methods for C++ log bridge
    private external fun initCppLogBridge()
    private external fun shutdownCppLogBridge()

    private val OCR_CHANNEL = "com.acautomaton.receipt.tamer/ocr"
    private val LLM_CHANNEL = "com.acautomaton.receipt.tamer/llm"
    private val STORAGE_CHANNEL = "com.acautomaton.receipt.tamer/storage"
    private val LOG_CHANNEL = "com.acautomaton.receipt.tamer/log"
    private var ocrEngine: OcrEngine? = null
    private var mnnEngine: MnnEngine? = null

    // LLM 加载状态
    private var isLlmLoading = false
    private var llmLoadError: String? = null
    private var archNotSupported = false
    private val llmLoadLatch = CountDownLatch(1)

    // 保存AssetFileDescriptor引用，防止被GC
    private val assetFds = mutableListOf<AssetFileDescriptor>()

    // 后台线程执行器（用于OCR等耗时操作）
    private val ocrExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var inbox: ReceiptShareInbox? = null

    private fun applyLegacyGestureNavigationEdgeToEdge() {
        if (Build.VERSION.SDK_INT in Build.VERSION_CODES.O..Build.VERSION_CODES.P) {
            WindowCompat.setDecorFitsSystemWindows(window, false)
            val isDarkMode =
                resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                    Configuration.UI_MODE_NIGHT_YES
            WindowCompat.getInsetsController(window, window.decorView)
                .isAppearanceLightNavigationBars = !isDarkMode
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        AssistantProgress.consumeOpen(this, intent)
        // 在后台线程预加载 MNN 库，不阻塞 UI 渲染
        // 库会在 Flutter 引擎启动期间加载完成
        preloadMnnLibraryAsync(applicationInfo.nativeLibraryDir)

        // 由收件箱单独处理分享，避免把文件 URI 当成 Flutter 路由。
        val share = intent?.takeIf { ReceiptShareInbox.accepts(it) }
        if (share != null) setIntent(android.content.Intent(android.content.Intent.ACTION_MAIN))
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Flutter paints the focused control. Android's default highlight
            // on the host view would outline the entire window after Tab.
            findViewById<android.view.View>(FlutterActivity.FLUTTER_VIEW_ID)
                ?.setDefaultFocusHighlightEnabled(false)
        }
        if (share != null && savedInstanceState == null &&
            share.flags and android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            inbox?.accept(share)
        }
        // Flutter 的 edgeToEdge 模式从 Android 10 才生效；FlutterActivity 又会在
        // onCreate 中重设 decor flags，因此在 super 之后为 Android 8/9 的厂商
        // 手势导航提供 best-effort 兜底。Android 10+ 交由 Flutter 标准路径处理。
        applyLegacyGestureNavigationEdgeToEdge()
        LogHelper.d("APP", "onCreate: Activity创建")
    }

    override fun onStart() {
        super.onStart()
        AssistantProgress.visible = true
        LogHelper.d("APP", "onStart: Activity启动")
    }

    override fun onResume() {
        super.onResume()
        LogHelper.d("APP", "onResume: Activity恢复")
    }

    override fun onPostResume() {
        super.onPostResume()
        // FlutterActivity 会在 onPostResume 恢复自己的 systemUiVisibility；
        // 之后重新应用旧版厂商手势导航兜底，避免从后台返回时失效。
        applyLegacyGestureNavigationEdgeToEdge()
    }

    override fun onPause() {
        super.onPause()
        LogHelper.d("APP", "onPause: Activity暂停")
    }

    override fun onStop() {
        AssistantProgress.visible = false
        super.onStop()
        LogHelper.d("APP", "onStop: Activity停止")
    }

    // All storage requests arrive on the main thread. Coalesce requests from a
    // three-material export, and never ask on startup or on scoped storage.
    private val downloads = Executors.newSingleThreadExecutor()
    private val legacyAccess = mutableListOf<(Boolean) -> Unit>()
    private val downloadPermissionCode = 6421

    private fun withDownloads(
        result: MethodChannel.Result, write: Boolean = false, run: () -> Any?
    ) {
        fun dispatch() {
            downloads.execute {
                try {
                    result.success(run())
                } catch (e: Exception) {
                    result.error("DOWNLOAD_FAILED", "无法访问下载目录", null)
                }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            dispatch()
            return
        }
        val required = if (write) Manifest.permission.WRITE_EXTERNAL_STORAGE
            else Manifest.permission.READ_EXTERNAL_STORAGE
        if (checkSelfPermission(required) == PackageManager.PERMISSION_GRANTED) {
            dispatch()
            return
        }
        legacyAccess.add { active ->
            if (active && checkSelfPermission(required) == PackageManager.PERMISSION_GRANTED) {
                dispatch()
            } else {
                result.error("STORAGE_PERMISSION", "需要存储权限才能访问下载目录", null)
            }
        }
        if (legacyAccess.size == 1) {
            try {
                val permissions = if (write) arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, required)
                    else arrayOf(required)
                requestPermissions(permissions, downloadPermissionCode)
            } catch (e: Exception) {
                finishDownloadPermission(false)
            }
        }
    }

    private fun finishDownloadPermission(active: Boolean) {
        val requests = legacyAccess.toList()
        legacyAccess.clear()
        requests.forEach { it(active) }
    }

    override fun onDestroy() {
        finishDownloadPermission(false)
        downloads.shutdown()
        inbox?.detach()
        inbox = null
        AssistantProgress.detach()
        LogHelper.d("APP", "onDestroy: Activity销毁")
        // 关闭C++层日志桥接
        if (mnnLibLoaded) {
            try {
                shutdownCppLogBridge()
                LogHelper.i("APP", "C++ log bridge 已关闭")
            } catch (e: UnsatisfiedLinkError) {
                LogHelper.w("APP", "shutdownCppLogBridge 调用失败: ${e.message}")
            }
        }
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        if (requestCode == downloadPermissionCode) {
            finishDownloadPermission(!isFinishing && !isDestroyed)
            return
        }
        if (AssistantProgress.permissionResult(requestCode)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onNewIntent(intent: android.content.Intent) {
        AssistantProgress.consumeOpen(this, intent)
        // 由收件箱单独处理分享，避免把文件 URI 当成 Flutter 路由。
        if (ReceiptShareInbox.accepts(intent)) {
            inbox?.accept(intent)
            return
        }
        super.onNewIntent(intent)
        // 更新当前Activity的intent，让插件能够访问新的Intent数据
        setIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        inbox = ReceiptShareInbox(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        DeepSeekVault.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        AssistantProgress.attach(this, flutterEngine.dartExecutor.binaryMessenger)

        // 初始化日志MethodChannel
        val logChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOG_CHANNEL)
        LogHelper.setMethodChannel(logChannel)
        LogHelper.i("APP", "日志 MethodChannel 初始化完成")

        // 初始化C++层日志桥接（将C++日志转发到Flutter）
        if (mnnLibLoaded) {
            try {
                initCppLogBridge()
                LogHelper.i("APP", "C++ log bridge 初始化完成")
            } catch (e: UnsatisfiedLinkError) {
                LogHelper.w("APP", "initCppLogBridge 调用失败: ${e.message}")
            }
        }

        // OCR MethodChannel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OCR_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> {
                    // 异步初始化 OCR，避免阻塞主线程
                    initializeOcrAsync { success ->
                        result.success(success)
                    }
                }
                "recognize" -> {
                    val imageBytes = call.argument<ByteArray>("imageBytes")
                    if (imageBytes != null) {
                        recognizeText(imageBytes) { text, error ->
                            if (text != null) {
                                result.success(mapOf(
                                    "success" to true,
                                    "text" to text
                                ))
                            } else {
                                result.success(mapOf(
                                    "success" to false,
                                    "error" to (error ?: "OCR 识别失败")
                                ))
                            }
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "imageBytes is null", null)
                    }
                }
                "recognizeRaw" -> {
                    val imageBytes = call.argument<ByteArray>("imageBytes")
                    if (imageBytes != null) {
                        recognizeRaw(imageBytes) { textBlocks, error ->
                            if (textBlocks != null) {
                                result.success(mapOf(
                                    "success" to true,
                                    "textBlocks" to textBlocks
                                ))
                            } else {
                                result.success(mapOf(
                                    "success" to false,
                                    "error" to (error ?: "OCR 识别失败")
                                ))
                            }
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "imageBytes is null", null)
                    }
                }
                "dispose" -> {
                    disposeOcr()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // LLM MethodChannel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LLM_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> {
                    val modelPath = call.argument<String>("modelPath")
                    if (modelPath != null) {
                        val status = initializeLlmAsync(modelPath)
                        result.success(status)
                    } else {
                        result.error("INVALID_ARGUMENT", "modelPath is null", null)
                    }
                }
                "waitForLoaded" -> {
                    val timeoutArg = call.argument<Number>("timeoutMs")
                    val timeoutMs = timeoutArg?.toLong() ?: 120000L
                    Thread {
                        val success = waitForLlmLoaded(timeoutMs)
                        runOnUiThread {
                            result.success(success)
                        }
                    }.start()
                }
                "getStatus" -> {
                    result.success(getLlmStatus())
                }
                "extractOrder" -> {
                    val ocrText = call.argument<String>("ocrText")
                    if (ocrText != null) {
                        extractOrderInfo(ocrText) { jsonResult, error ->
                            if (jsonResult != null) {
                                result.success(mapOf(
                                    "success" to true,
                                    "result" to jsonResult
                                ))
                            } else {
                                result.success(mapOf(
                                    "success" to false,
                                    "error" to (error ?: "LLM提取失败")
                                ))
                            }
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "ocrText is null", null)
                    }
                }
                "extractInvoice" -> {
                    val ocrText = call.argument<String>("ocrText")
                    if (ocrText != null) {
                        extractInvoiceInfo(ocrText) { jsonResult, error ->
                            if (jsonResult != null) {
                                result.success(mapOf(
                                    "success" to true,
                                    "result" to jsonResult
                                ))
                            } else {
                                result.success(mapOf(
                                    "success" to false,
                                    "error" to (error ?: "LLM提取失败")
                                ))
                            }
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "ocrText is null", null)
                    }
                }
                "generate" -> {
                    val prompt = call.argument<String>("prompt")
                    val maxTokens = call.argument<Number>("maxTokens")?.toInt() ?: 256
                    val temperature = call.argument<Number>("temperature")?.toFloat() ?: 0.0f
                    val topP = call.argument<Number>("topP")?.toFloat() ?: 1.0f
                    if (prompt != null) {
                        generateCompletion(prompt, maxTokens, temperature, topP) { completion, error ->
                            if (completion != null) {
                                result.success(completion)
                            } else {
                                result.success(mapOf(
                                    "success" to false,
                                    "error" to (error ?: "LLM生成失败")
                                ))
                            }
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "prompt is null", null)
                    }
                }
                "disposeLlm" -> {
                    disposeLlm {
                        result.success(null)
                    }
                }
                "isInitialized" -> {
                    result.success(isLlmInitialized())
                }
                else -> result.notImplemented()
            }
        }

        // Storage MethodChannel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "showsClipboardPreview" -> result.success(Build.VERSION.SDK_INT >= 33)
                "getFilesDirPath" -> {
                    result.success(filesDir.absolutePath)
                }
                "saveToDownloadDirectory" -> {
                    val fileName = call.argument<String>("fileName")
                    val bytes = call.argument<ByteArray>("bytes")
                    val subDir = call.argument<String>("subDir") ?: ""
                    if (fileName != null && bytes != null) {
                        val app = applicationContext
                        withDownloads(result, write = true) {
                            DownloadHelper.saveToDownloadDirectory(
                                app,
                                fileName,
                                bytes,
                                subDir
                            )
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "fileName or bytes is null", null)
                    }
                }
                "copyToDownloadDirectory" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val customFileName = call.argument<String>("customFileName")
                    val subDir = call.argument<String>("subDir") ?: ""
                    if (sourcePath != null) {
                        val app = applicationContext
                        withDownloads(result, write = true) {
                            DownloadHelper.copyToDownloadDirectory(
                                app,
                                sourcePath,
                                customFileName,
                                subDir
                            )
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "sourcePath is null", null)
                    }
                }
                "getDownloadDirectoryPath" -> {
                    val subDir = call.argument<String>("subDir") ?: ""
                    result.success(DownloadHelper.getDownloadDirectoryPath(subDir))
                }
                "openFileManager" -> {
                    val subDir = call.argument<String>("subDir") ?: ""
                    val success = DownloadHelper.openFileManager(applicationContext, subDir)
                    result.success(success)
                }
                "stageSavedDocument" -> {
                    val dir = call.argument<String>("subDir").orEmpty()
                    val name = call.argument<String>("fileName").orEmpty()
                    val uri = call.argument<String>("fileUri").orEmpty()
                    val app = applicationContext
                    withDownloads(result) { DownloadHelper.stageSavedDocument(app, dir, name, uri) }
                }
                "listFilesInDirectory", "listSubDirectories" -> {
                    val files = call.method == "listFilesInDirectory"
                    val dir = call.argument<String>(if (files) "subDir" else "parentDir").orEmpty()
                    val app = applicationContext
                    withDownloads(result) {
                        if (files) DownloadHelper.listFilesInDirectory(app, dir)
                        else DownloadHelper.listSubDirectories(app, dir)
                    }
                }
                "shareFile" -> {
                    val fileUri = call.argument<String>("fileUri")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (fileUri != null && fileName != null) {
                        val success = DownloadHelper.shareFile(applicationContext, fileUri, fileName, mimeType)
                        result.success(success)
                    } else {
                        result.error("INVALID_ARGUMENT", "fileUri or fileName is null", null)
                    }
                }
                "openDownloadedFile" -> {
                    val fileUri = call.argument<String>("fileUri")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (fileUri != null && fileName != null) {
                        val success = DownloadHelper.openFile(
                            applicationContext,
                            fileUri,
                            fileName,
                            mimeType
                        )
                        result.success(success)
                    } else {
                        result.error("INVALID_ARGUMENT", "fileUri or fileName is null", null)
                    }
                }
                "shareFiles" -> {
                    val fileUris = call.argument<List<String>>("fileUris")
                    val fileNames = call.argument<List<String>>("fileNames")
                    if (fileUris != null && fileNames != null) {
                        val success = DownloadHelper.shareFiles(
                            applicationContext,
                            fileUris,
                            fileNames
                        )
                        result.success(success)
                    } else {
                        result.error("INVALID_ARGUMENT", "fileUris or fileNames is null", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    // ==================== OCR 相关方法 ====================

    /**
     * 异步初始化 OCR 引擎（在后台线程执行，避免阻塞UI）
     */
    private fun initializeOcrAsync(callback: (Boolean) -> Unit) {
        ocrExecutor.execute {
            try {
                // Disable OpenMP affinity BEFORE creating OcrEngine to prevent crash on Xiaomi devices
                // 仅在 arm64-v8a 上调用 native 方法
                if (mnnLibLoaded) {
                    try {
                        setOmpAffinityDisabled()
                    } catch (e: UnsatisfiedLinkError) {
                        LogHelper.w("APP", "setOmpAffinityDisabled 调用失败: ${e.message}")
                    }
                }

                if (ocrEngine == null) {
                    ocrEngine = OcrEngine(applicationContext)
                }
                LogHelper.d("APP", "OCR引擎初始化成功 (RapidOcrAndroidOnnx)")
                mainHandler.post { callback(true) }
            } catch (e: LinkageError) {
                // A prebuilt OCR library may not load on this ABI or page size.
                // Return the usual unavailable result so manual entry stays usable.
                LogHelper.e("OCR", "OCR 原生库加载失败", e)
                mainHandler.post { callback(false) }
            } catch (e: Exception) {
                LogHelper.e("OCR", "OCR初始化失败", e)
                mainHandler.post { callback(false) }
            }
        }
    }

    /**
     * 初始化 OCR 引擎（同步方法，已弃用，请使用 initializeOcrAsync）
     * @deprecated 使用 initializeOcrAsync 替代，避免阻塞主线程
     */
    @Deprecated("Use initializeOcrAsync instead", ReplaceWith("initializeOcrAsync(callback)"))
    private fun initializeOcr(): Boolean {
        return try {
            // Disable OpenMP affinity BEFORE creating OcrEngine to prevent crash on Xiaomi devices
            // 仅在 arm64-v8a 上调用 native 方法
            if (mnnLibLoaded) {
                try {
                    setOmpAffinityDisabled()
                } catch (e: UnsatisfiedLinkError) {
                    LogHelper.w("APP", "setOmpAffinityDisabled 调用失败: ${e.message}")
                }
            }

            if (ocrEngine == null) {
                ocrEngine = OcrEngine(applicationContext)
            }
            LogHelper.d("APP", "OCR引擎初始化成功 (RapidOcrAndroidOnnx)")
            true
        } catch (e: Exception) {
            LogHelper.e("OCR", "OCR初始化失败", e)
            false
        }
    }

    /**
     * 执行 OCR 识别（在后台线程执行，避免阻塞UI）
     */
    private fun recognizeText(imageBytes: ByteArray, callback: (String?, String?) -> Unit) {
        ocrExecutor.execute {
            try {
                val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
                if (bitmap == null) {
                    LogHelper.w("OCR", "无法解码图片")
                    mainHandler.post { callback(null, "无法解码图片") }
                    return@execute
                }

                // 创建输出Bitmap（与输入相同大小）
                val outputBitmap = bitmap.copy(bitmap.config ?: Bitmap.Config.ARGB_8888, true)

                // 执行 OCR 识别，maxSideLen设为1024
                val ocrResult = ocrEngine?.detect(bitmap, outputBitmap, 1024)

                if (ocrResult != null) {
                    mainHandler.post { callback(ocrResult.strRes, null) }
                } else {
                    LogHelper.w("OCR", "OCR引擎未初始化")
                    mainHandler.post { callback(null, "OCR引擎未初始化") }
                }

                outputBitmap.recycle()

            } catch (e: Exception) {
                LogHelper.e("OCR", "OCR 识别异常", e)
                mainHandler.post { callback(null, "OCR 识别异常: ${e.message}") }
            }
        }
    }

    /**
     * 执行 OCR 识别并返回原始结果（包含坐标和置信度）
     * 在后台线程执行，避免阻塞UI
     */
    private fun recognizeRaw(imageBytes: ByteArray, callback: (List<Map<String, Any?>>?, String?) -> Unit) {
        ocrExecutor.execute {
            try {
                val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
                if (bitmap == null) {
                    LogHelper.w("OCR", "无法解码图片")
                    mainHandler.post { callback(null, "无法解码图片") }
                    return@execute
                }

                // 创建输出Bitmap（与输入相同大小）
                val outputBitmap = bitmap.copy(bitmap.config ?: Bitmap.Config.ARGB_8888, true)

                val startTime = System.currentTimeMillis()
                // 执行 OCR 识别，maxSideLen设为1024
                val ocrResult = ocrEngine?.detect(bitmap, outputBitmap, 1024)

                if (ocrResult != null) {
                    val textBlocks = mutableListOf<Map<String, Any?>>()

                    for (block in ocrResult.textBlocks) {
                        val points = mutableListOf<Map<String, Int>>()
                        val boxPoint = block.boxPoint

                        // 添加四个角点
                        if (boxPoint != null && boxPoint.size >= 4) {
                            points.add(mapOf("x" to boxPoint[0].x, "y" to boxPoint[0].y))
                            points.add(mapOf("x" to boxPoint[1].x, "y" to boxPoint[1].y))
                            points.add(mapOf("x" to boxPoint[2].x, "y" to boxPoint[2].y))
                            points.add(mapOf("x" to boxPoint[3].x, "y" to boxPoint[3].y))
                        }

                        textBlocks.add(mapOf(
                            "text" to block.text,
                            "boundingBox" to points,
                            "confidence" to block.boxScore
                        ))
                    }

                    LogHelper.d("APP", "OCR 识别完成，耗时: ${System.currentTimeMillis() - startTime}ms，识别到 ${textBlocks.size} 个文本块")
                    mainHandler.post { callback(textBlocks, null) }
                } else {
                    LogHelper.w("OCR", "OCR引擎未初始化")
                    mainHandler.post { callback(null, "OCR引擎未初始化") }
                }

                outputBitmap.recycle()

            } catch (e: Exception) {
                LogHelper.e("OCR", "OCR 识别异常", e)
                mainHandler.post { callback(null, "OCR 识别异常: ${e.message}") }
            }
        }
    }

    /**
     * 释放 OCR 资源
     */
    private fun disposeOcr() {
        ocrEngine = null
        ocrExecutor.shutdown()
        LogHelper.i("APP", "OCR资源释放完成")
    }

    // ==================== LLM 相关方法 ====================

    /**
     * 获取设备架构
     */
    private fun getDeviceArch(): String {
        return Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
    }

    /**
     * 获取设备支持的 ABI 列表
     */
    private fun getSupportedAbiList(): String {
        return Build.SUPPORTED_ABIS.joinToString(",")
    }

    /**
     * 获取当前安装包 native 库目录对应的 ABI。
     */
    private fun getInstalledNativeAbi(): String {
        return getNativeAbiFromLibraryDir(applicationInfo.nativeLibraryDir)
    }

    /**
     * 检查当前进程是否实际使用 arm64-v8a native 库。
     */
    private fun isCurrentProcessArm64V8(): Boolean {
        return getInstalledNativeAbi() == "arm64-v8a"
    }

    /**
     * 检查模型目录是否有效
     * 必需文件: llm_config.json, llm.mnn, llm.mnn.weight, tokenizer.txt
     */
    private fun isModelDirValid(modelDir: File): Boolean {
        if (!modelDir.exists() || !modelDir.isDirectory) {
            return false
        }

        // 检查所有必需文件是否存在
        val requiredFiles = listOf(
            "llm_config.json",
            "llm.mnn",
            "llm.mnn.weight",
            "tokenizer.txt"
        )

        for (fileName in requiredFiles) {
            val file = File(modelDir, fileName)
            if (!file.exists()) {
                LogHelper.w("APP", "模型文件缺失: $fileName")
                return false
            }
        }

        // 检查权重文件大小合理（约450MB）
        val weightFile = File(modelDir, "llm.mnn.weight")
        if (weightFile.length() < 400_000_000) {
            LogHelper.w("APP", "权重文件大小不足: ${weightFile.length()} bytes")
            return false
        }

        return true
    }

    /**
     * 获取 LLM 加载状态
     */
    private fun getLlmStatus(): Map<String, Any?> {
        return mapOf(
            "isLoading" to isLlmLoading,
            "isInitialized" to (mnnEngine?.isInitialized() ?: false),
            "archNotSupported" to archNotSupported,
            "error" to llmLoadError,
            "deviceArch" to getDeviceArch(),
            "supportedAbis" to getSupportedAbiList(),
            "installedNativeAbi" to getInstalledNativeAbi(),
            "nativeLibraryDir" to applicationInfo.nativeLibraryDir
        )
    }

    /**
     * 等待 LLM 加载完成
     */
    private fun waitForLlmLoaded(timeoutMs: Long): Boolean {
        if (mnnEngine?.isInitialized() == true) {
            return true
        }
        if (archNotSupported) {
            return false
        }
        return try {
            llmLoadLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
            mnnEngine?.isInitialized() ?: false
        } catch (e: InterruptedException) {
            LogHelper.e("LLM", "等待LLM加载被中断", e)
            false
        }
    }

    /**
     * 异步初始化 LLM 引擎
     * 立即返回，不阻塞主线程
     * 返回状态Map，包含isLoading、archNotSupported、error等信息
     */
    private fun initializeLlmAsync(modelPath: String): Map<String, Any?> {
        // ABI 检查（快速非阻塞检查）
        if (!isCurrentProcessArm64V8()) {
            val abiList = getSupportedAbiList()
            val installedNativeAbi = getInstalledNativeAbi()
            archNotSupported = true
            llmLoadError = "当前安装 ABI 为 $installedNativeAbi，无法加载 arm64-v8a MNN；设备 ABI 列表: $abiList"
            LogHelper.w("APP", llmLoadError!!)
            return mapOf(
                "isLoading" to false,
                "archNotSupported" to true,
                "error" to llmLoadError,
                "deviceArch" to getDeviceArch(),
                "supportedAbis" to abiList,
                "installedNativeAbi" to installedNativeAbi,
                "nativeLibraryDir" to applicationInfo.nativeLibraryDir
            )
        }

        // 已加载检查
        if (mnnEngine?.isInitialized() == true) {
            LogHelper.i("APP", "LLM已初始化，跳过重复加载")
            return mapOf(
                "isLoading" to false,
                "isInitialized" to true,
                "archNotSupported" to false
            )
        }

        // 正在加载检查
        if (isLlmLoading) {
            LogHelper.i("APP", "LLM正在加载中...")
            return mapOf(
                "isLoading" to true,
                "archNotSupported" to false
            )
        }

        // 开始异步加载
        isLlmLoading = true
        llmLoadError = null
        archNotSupported = false

        Thread {
            try {
                // 等待 MNN 库加载完成（在后台线程等待，不阻塞主线程）
                if (!waitForMnnLibLoaded()) {
                    llmLoadError = "MNN库加载超时"
                    LogHelper.w("LLM", llmLoadError!!)
                    return@Thread
                }

                // 获取MnnEngine单例
                if (mnnEngine == null) {
                    mnnEngine = MnnEngine.getInstance()
                }

                // 构建目标路径（应用内部存储目录）
                val destModelDir = File(filesDir, "qwen3.5-0.8b").absolutePath
                val modelDir = File(destModelDir)

                // 检查模型目录是否已存在且有效
                if (!isModelDirValid(modelDir)) {
                    llmLoadError = "本地模型未安装或文件不完整: $destModelDir"
                    LogHelper.w("LLM", llmLoadError!!)
                    return@Thread
                }
                LogHelper.i("LLM", "本地模型目录有效: $destModelDir")

                // 加载模型
                LogHelper.i("LLM", "开始在后台线程加载MNN模型...")
                val loadSuccess = mnnEngine?.loadModel(destModelDir, 4) ?: false

                if (loadSuccess) {
                    LogHelper.i("LLM", "LLM引擎初始化成功 (MNN)")
                } else {
                    llmLoadError = "MNN模型加载失败"
                    LogHelper.w("LLM", llmLoadError!!)
                }
            } catch (e: Exception) {
                llmLoadError = "LLM初始化异常: ${e.message}"
                LogHelper.e("LLM", "LLM初始化异常", e)
            } finally {
                isLlmLoading = false
                llmLoadLatch.countDown()
            }
        }.start()

        return mapOf(
            "isLoading" to true,
            "archNotSupported" to false
        )
    }

    /**
     * 使用 LLM 提取订单信息
     */
    private fun extractOrderInfo(ocrText: String, callback: (String?, String?) -> Unit) {
        if (mnnEngine == null || !mnnEngine!!.isInitialized()) {
            LogHelper.w("LLM", "LLM引擎未初始化")
            callback(null, "LLM引擎未初始化")
            return
        }

        mnnEngine?.extractOrderInfo(ocrText) { result, error ->
            callback(result, error)
        }
    }

    /**
     * 使用 LLM 提取发票信息
     */
    private fun extractInvoiceInfo(ocrText: String, callback: (String?, String?) -> Unit) {
        if (mnnEngine == null || !mnnEngine!!.isInitialized()) {
            LogHelper.w("LLM", "LLM引擎未初始化")
            callback(null, "LLM引擎未初始化")
            return
        }

        mnnEngine?.extractInvoiceInfo(ocrText) { result, error ->
            callback(result, error)
        }
    }

    private fun generateCompletion(
        prompt: String,
        maxTokens: Int,
        temperature: Float,
        topP: Float,
        callback: (Map<String, Any?>?, String?) -> Unit
    ) {
        if (mnnEngine == null || !mnnEngine!!.isInitialized()) {
            callback(null, "LLM引擎未初始化")
            return
        }

        mnnEngine?.generateCompletion(prompt, maxTokens, temperature, topP) { result, error ->
            callback(result, error)
        }
    }

    /**
     * 释放 LLM 资源
     */
    private fun disposeLlm(onComplete: () -> Unit) {
        val engine = mnnEngine
        if (engine == null) {
            mainHandler.post { onComplete() }
            return
        }

        try {
            engine.disposeAsync {
                mnnEngine = null
                isLlmLoading = false
                LogHelper.i("APP", "LLM资源释放完成")
                mainHandler.post { onComplete() }
            }
        } catch (e: Exception) {
            mnnEngine = null
            isLlmLoading = false
            LogHelper.e("APP", "LLM资源释放失败: ${e.message}", e)
            mainHandler.post { onComplete() }
        }
    }

    /**
     * 检查 LLM 是否已初始化
     */
    private fun isLlmInitialized(): Boolean {
        return mnnEngine?.isInitialized() ?: false
    }

}
