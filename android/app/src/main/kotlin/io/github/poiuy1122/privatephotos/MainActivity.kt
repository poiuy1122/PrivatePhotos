package io.github.poiuy1122.privatephotos

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Crop
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * 与 Flutter 侧通信的原生桥：gallery/native
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "gallery/native"

        /** AI 索引前台服务的通道：保活 + 进度通知。 */
        private const val AI_INDEX_CHANNEL = "privatephotos/ai_index_foreground"
        private const val REQ_PERMISSION = 0x5A01
        private const val REQ_DELETE = 0x5A02
        private const val REQ_PICK_MODEL = 0x5A03
        private const val REQ_NOTIFICATION = 0x5A04
        private const val NATIVE_PREFS = "native_prefs"
        private const val KEY_NOTIFICATION_ASKED = "ai_notification_permission_asked"
    }

    private var pendingPermission: MethodChannel.Result? = null
    private var pendingDelete: MethodChannel.Result? = null

    /**
     * 正在跑的视频导出任务。同一时间只允许一个：
     * 硬件编码器数量有限，并发导出既会互相抢资源，也无法给用户一个明确的进度。
     */
    private var activeVideoTransformer: Transformer? = null

    /** 设置页「从文件导入模型」：等待系统文件选择器的回调 */
    private var pendingPickModel: MethodChannel.Result? = null
    private var pendingPickDest: String? = null

    /**
     * 抽帧、读元数据、复制文件都是「几十到几百毫秒」的重活。
     * MethodChannel 的回调默认在主线程执行，直接干会把整帧卡掉（刚导入的视频一多就明显掉帧），
     * 所以这里用固定大小的后台线程池：并发度限制为 2，既错开主线程，又不会一次开太多
     * MediaMetadataRetriever 把内存顶爆。
     */
    private val heavyExecutor: ExecutorService = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())

    /** 在后台线程干活，结果回到主线程交给 Flutter。 */
    private fun runHeavy(result: MethodChannel.Result, block: () -> Any?) {
        heavyExecutor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (t: Throwable) {
                mainHandler.post {
                    result.error("native_error", t.message ?: t.toString(), null)
                }
            }
        }
    }

    override fun onDestroy() {
        // Flutter 引擎随 Activity 销毁，索引已经跑不了；同步停掉前台服务，
        // 别留下一条陈旧的进度通知（完成通知是另一条，不受影响）。
        runCatching {
            stopService(Intent(this, AiIndexForegroundService::class.java))
        }
        // 页面已经销毁时导出结果没人接收，先取消，别让编码器继续跑。
        runCatching { activeVideoTransformer?.cancel() }
        activeVideoTransformer = null
        heavyExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result -> handle(call, result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AI_INDEX_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleAiIndexService(call, result)
            }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getPaths" -> result.success(MediaStoreHelper.paths(this))
                "permissionStatus" -> result.success(MediaStoreHelper.permissionStatus(this))
                "requestPermission" -> requestPermission(result)
                "queryMedia" -> {
                    val type = call.argument<String>("type") ?: "all"
                    val bucketId = call.argument<Number>("bucketId")?.toLong()
                    val limit = call.argument<Number>("limit")?.toInt() ?: 0
                    val offset = call.argument<Number>("offset")?.toInt() ?: 0
                    result.success(
                        MediaStoreHelper.queryMedia(this, type, bucketId, limit, offset),
                    )
                }

                "queryBuckets" -> result.success(MediaStoreHelper.queryBuckets(this))

                "thumbnail" -> {
                    val id = call.argument<Number>("id")?.toLong()
                        ?: throw IllegalArgumentException("缺少 id")
                    val type = call.argument<String>("type") ?: "image"
                    val pixels = call.argument<Number>("pixels")?.toInt() ?: 256
                    runHeavy(result) {
                        MediaStoreHelper.thumbnail(this, id, type, pixels)
                    }
                }

                "videoThumbnail" -> {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("缺少 path")
                    val timeMs = call.argument<Number>("timeMs")?.toLong() ?: 0L
                    val pixels = call.argument<Number>("pixels")?.toInt() ?: 320
                    runHeavy(result) {
                        MediaStoreHelper.videoThumbnailFromPath(this, path, timeMs, pixels)
                    }
                }

                // 应用内图片的网格缩略图（预生成到 cache/thumbs）
                "imageThumbnail" -> {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("缺少 path")
                    val pixels = call.argument<Number>("pixels")?.toInt() ?: 480
                    runHeavy(result) {
                        MediaStoreHelper.imageThumbnailFromPath(this, path, pixels)
                    }
                }

                // 后台批量预生成：网格滚动前先把缺的图片缩略图补上
                "prewarmImageThumbnails" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    val pixels = call.argument<Number>("pixels")?.toInt() ?: 480
                    runHeavy(result) {
                        MediaStoreHelper.prewarmImageThumbnails(this, paths, pixels)
                    }
                }

                "mediaMetadata" -> {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("缺少 path")
                    runHeavy(result) { MediaStoreHelper.metadata(path) }
                }

                "seedVideoPoster" -> {
                    val id = call.argument<Number>("id")?.toLong()
                        ?: throw IllegalArgumentException("缺少 id")
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("缺少 path")
                    val pixels = call.argument<Number>("pixels")?.toInt() ?: 384
                    runHeavy(result) {
                        MediaStoreHelper.seedVideoPosterFromSystem(
                            this,
                            id,
                            path,
                            pixels,
                        )
                    }
                }

                "copyAsset" -> {
                    val id = call.argument<Number>("id")?.toLong()
                        ?: throw IllegalArgumentException("缺少 id")
                    val type = call.argument<String>("type") ?: "image"
                    val dest = call.argument<String>("destPath")
                        ?: throw IllegalArgumentException("缺少 destPath")
                    runHeavy(result) {
                        MediaStoreHelper.copyAsset(this, id, type, dest)
                    }
                }

                "exportToGallery" -> {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("缺少 path")
                    val mime = call.argument<String>("mimeType") ?: "image/jpeg"
                    val name = call.argument<String>("displayName") ?: ""
                    runHeavy(result) {
                        MediaStoreHelper.exportToGallery(this, path, mime, name)
                    }
                }

                "deleteSystemMedia" -> deleteSystemMedia(call, result)

                "storageInfo" -> result.success(MediaStoreHelper.storageInfo(this))

                // 查看器编辑模式：视频画面裁切 + 时间剪裁
                "editVideo" -> editVideo(call, result)

                // 设置页：从系统文件选择器导入 .litertlm 模型
                "pickModelFile" -> pickModelFile(call, result)

                // AI 索引：把视频音轨导出成 m4a（没有音轨时返回空串）
                "extractAudio" -> {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("缺少 path")
                    val dest = call.argument<String>("destPath")
                        ?: throw IllegalArgumentException("缺少 destPath")
                    val maxDurationMs = call.argument<Number>("maxDurationMs")?.toLong() ?: 60_000L
                    runHeavy(result) {
                        MediaStoreHelper.extractAudioToM4a(path, dest, maxDurationMs)
                    }
                }

                "requestAllFilesAccess" -> {
                    openAllFilesAccessSettings()
                    result.success(true)
                }

                // 播放器用：亮度与音量（无第三方插件，直接走系统 API）
                "setBrightness" -> {
                    val value = (call.argument<Double>("value") ?: -1.0).toFloat()
                    applyScreenBrightness(value)
                    result.success(true)
                }

                "setVolume" -> {
                    val value = (call.argument<Double>("value") ?: 1.0).toFloat()
                    applyVolume(value)
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            result.error("native_error", t.message ?: t.toString(), null)
        }
    }

    // ---------------------------------------------------------------
    // AI 索引前台服务
    // ---------------------------------------------------------------

    /**
     * 开始 / 刷新 / 结束 AI 索引前台服务。
     *
     * update / stop 直接调用同进程里的服务实例，而不是每次再走
     * startService：应用退到后台后，Android 12+ 不允许从后台启动服务。
     */
    private fun handleAiIndexService(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "start" -> {
                    requestNotificationPermissionIfNeeded()
                    val intent = Intent(this, AiIndexForegroundService::class.java).apply {
                        action = AiIndexForegroundService.ACTION_START
                        putExtra(
                            AiIndexForegroundService.EXTRA_CHANNEL_NAME,
                            call.argument<String>("channelName"),
                        )
                        putExtra(
                            AiIndexForegroundService.EXTRA_DONE_CHANNEL_NAME,
                            call.argument<String>("doneChannelName"),
                        )
                        putExtra(
                            AiIndexForegroundService.EXTRA_TITLE,
                            call.argument<String>("title"),
                        )
                        putExtra(
                            AiIndexForegroundService.EXTRA_TEXT,
                            call.argument<String>("text"),
                        )
                        putExtra(
                            AiIndexForegroundService.EXTRA_CURRENT,
                            call.argument<Number>("current")?.toInt() ?: 0,
                        )
                        putExtra(
                            AiIndexForegroundService.EXTRA_TOTAL,
                            call.argument<Number>("total")?.toInt() ?: 0,
                        )
                    }
                    try {
                        startForegroundService(intent)
                        result.success(true)
                    } catch (t: Throwable) {
                        // 典型场景：索引由后台的防抖任务触发，Android 12+
                        // 拒绝从后台启动前台服务。索引照常跑，只是没有保活。
                        android.util.Log.w(
                            "MainActivity",
                            "start AI index foreground service failed",
                            t,
                        )
                        result.success(false)
                    }
                }

                "update" -> {
                    AiIndexForegroundService.update(call)
                    result.success(true)
                }

                "stop" -> {
                    AiIndexForegroundService.stop(call, this)
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            result.error("native_error", t.message ?: t.toString(), null)
        }
    }

    /**
     * Android 13+ 通知权限只申请一次；拒绝也不影响前台服务运行，只是
     * 通知栏不显示进度（前台服务仍会出现在系统的任务管理器里）。
     */
    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val prefs = getSharedPreferences(NATIVE_PREFS, MODE_PRIVATE)
        if (prefs.getBoolean(KEY_NOTIFICATION_ASKED, false)) return
        prefs.edit().putBoolean(KEY_NOTIFICATION_ASKED, true).apply()
        try {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_NOTIFICATION,
            )
        } catch (t: Throwable) {
            android.util.Log.w(
                "MainActivity",
                "request notification permission failed",
                t,
            )
        }
    }

    // ---------------------------------------------------------------
    // 播放器：亮度与音量
    // ---------------------------------------------------------------

    /**
     * [value] 取 0f..1f 表示窗口亮度；传 -1f 表示恢复系统默认亮度。
     */
    private fun applyScreenBrightness(value: Float) {
        try {
            val params = window.attributes
            params.screenBrightness = if (value < 0f) {
                android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            } else {
                value.coerceIn(0.02f, 1f)
            }
            window.attributes = params
        } catch (t: Throwable) {
            android.util.Log.w("MainActivity", "setBrightness failed", t)
        }
    }

    private fun applyVolume(value: Float) {
        try {
            val audio = getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager
            val stream = android.media.AudioManager.STREAM_MUSIC
            val max = audio.getStreamMaxVolume(stream)
            val target = (value.coerceIn(0f, 1f) * max).toInt()
            audio.setStreamVolume(stream, target, 0)
        } catch (t: Throwable) {
            android.util.Log.w("MainActivity", "setVolume failed", t)
        }
    }

    // ---------------------------------------------------------------
    // 运行时权限
    // ---------------------------------------------------------------

    private fun requestPermission(result: MethodChannel.Result) {
        val status = MediaStoreHelper.permissionStatus(this)
        if (status == "full") {
            result.success(status)
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "已有权限请求在进行中", null)
            return
        }
        pendingPermission = result
        requestPermissions(MediaStoreHelper.requiredPermissions(), REQ_PERMISSION)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_PERMISSION) return
        val result = pendingPermission
        pendingPermission = null
        result?.success(MediaStoreHelper.permissionStatus(this))
    }

    // ---------------------------------------------------------------
    // 「所有文件访问」权限（用于把媒体放到 /storage/emulated/0/ 下）
    // ---------------------------------------------------------------

    private fun openAllFilesAccessSettings() {
        if (Build.VERSION.SDK_INT < 30) return
        val appIntent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .setData(Uri.parse("package:$packageName"))
        val allIntent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(appIntent)
        } catch (t: Throwable) {
            try {
                startActivity(allIntent)
            } catch (ignored: Throwable) {
                // 系统设置不可用时静默失败，由 Flutter 侧提示
            }
        }
    }

    // ---------------------------------------------------------------
    // 删除系统相册中的媒体
    // ---------------------------------------------------------------

    private fun deleteSystemMedia(call: MethodCall, result: MethodChannel.Result) {
        if (pendingDelete != null) {
            result.error("busy", "已有删除请求在进行中", null)
            return
        }
        val ids = call.argument<List<Number>>("ids")?.map { it.toLong() } ?: emptyList()
        val types = call.argument<List<String>>("types") ?: emptyList()
        if (ids.isEmpty()) {
            result.success(mapOf("deleted" to 0, "confirmed" to false))
            return
        }
        val uris = MediaStoreHelper.deleteUris(ids, types)
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                val request = MediaStore.createDeleteRequest(contentResolver, uris)
                pendingDelete = result
                @Suppress("DEPRECATION")
                startIntentSenderForResult(request.intentSender, REQ_DELETE, null, 0, 0, 0)
            } catch (t: Throwable) {
                pendingDelete = null
                result.error("delete_failed", t.message ?: t.toString(), null)
            }
        } else {
            val deleted = MediaStoreHelper.deleteDirect(this, uris)
            result.success(mapOf("deleted" to deleted, "confirmed" to (deleted > 0)))
        }
    }

    // ---------------------------------------------------------------
    // 视频编辑：画面裁切 + 时间剪裁
    // ---------------------------------------------------------------

    /**
     * 用 Media3 Transformer 导出一个「裁切画面 + 剪取片段」的新视频。
     *
     * 坐标约定与 Media3 的 `Crop` 完全一致：-1..1 的归一化设备坐标，
     * 左/右/下/上顺序。时间参数为毫秒；[trimEnd] 不大于 [trimStart] 时
     * 不剪时间。导出期间 Transformer 必须一直有强引用，否则会被 GC 掉，
     * 所以挂在 [activeVideoTransformer] 上，完成/失败后再释放。
     */
    @androidx.annotation.OptIn(UnstableApi::class)
    private fun editVideo(call: MethodCall, result: MethodChannel.Result) {
        val sourcePath = call.argument<String>("sourcePath")
            ?: throw IllegalArgumentException("缺少 sourcePath")
        val destPath = call.argument<String>("destPath")
            ?: throw IllegalArgumentException("缺少 destPath")
        val cropLeft = call.argument<Number>("cropLeft")?.toFloat() ?: -1f
        val cropRight = call.argument<Number>("cropRight")?.toFloat() ?: 1f
        val cropBottom = call.argument<Number>("cropBottom")?.toFloat() ?: -1f
        val cropTop = call.argument<Number>("cropTop")?.toFloat() ?: 1f
        val trimStart = call.argument<Number>("trimStartMs")?.toLong() ?: 0L
        val trimEnd = call.argument<Number>("trimEndMs")?.toLong() ?: 0L

        if (activeVideoTransformer != null) {
            result.error("video_edit_busy", "已有一个视频正在导出，请稍候", null)
            return
        }
        val source = File(sourcePath)
        if (!source.exists()) {
            result.error("video_edit_failed", "原视频不存在", null)
            return
        }
        val dest = File(destPath)
        dest.parentFile?.mkdirs()
        if (dest.exists() && !dest.delete()) {
            result.error("video_edit_failed", "无法覆盖临时视频文件", null)
            return
        }

        // 只有真的剪短了才加 ClippingConfiguration：完整时长走同一条
        // 导出管线，避免不同分支在音频/关键帧处理上出现差异。
        val mediaItemBuilder = MediaItem.Builder().setUri(Uri.fromFile(source))
        if (trimEnd > 0 && trimEnd > trimStart) {
            mediaItemBuilder.setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(trimStart.coerceAtLeast(0L))
                    .setEndPositionMs(trimEnd)
                    .build(),
            )
        }

        val editedBuilder = EditedMediaItem.Builder(mediaItemBuilder.build())
        // 全画面时跳过 Crop，省一次着色器处理；容差留给浮点转换。
        val fullCrop = cropLeft <= -0.999f &&
            cropRight >= 0.999f &&
            cropBottom <= -0.999f &&
            cropTop >= 0.999f
        if (!fullCrop) {
            editedBuilder.setEffects(
                Effects(
                    emptyList(),
                    listOf<androidx.media3.common.Effect>(
                        Crop(cropLeft, cropRight, cropBottom, cropTop),
                    ),
                ),
            )
        }

        val listener = object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                activeVideoTransformer = null
                mainHandler.post { result.success(dest.absolutePath) }
            }

            override fun onError(
                composition: Composition,
                exportResult: ExportResult,
                exportException: ExportException,
            ) {
                activeVideoTransformer = null
                runCatching { if (dest.exists()) dest.delete() }
                val message = exportException.message ?: "视频导出失败"
                mainHandler.post {
                    result.error("video_edit_failed", message, null)
                }
            }
        }

        try {
            val transformer = Transformer.Builder(this)
                .addListener(listener)
                .build()
            activeVideoTransformer = transformer
            // 异步开始；完成/失败都通过上面的 Listener 回到主线程。
            transformer.start(editedBuilder.build(), dest.absolutePath)
        } catch (t: Throwable) {
            activeVideoTransformer = null
            runCatching { if (dest.exists()) dest.delete() }
            result.error("video_edit_failed", t.message ?: t.toString(), null)
        }
    }

    // ---------------------------------------------------------------
    // 从系统文件选择器导入模型
    // ---------------------------------------------------------------

    private fun pickModelFile(call: MethodCall, result: MethodChannel.Result) {
        if (pendingPickModel != null) {
            result.error("busy", "已有文件选择在进行中", null)
            return
        }
        val dest = call.argument<String>("destPath")
        if (dest.isNullOrBlank()) {
            result.error("bad_args", "缺少 destPath", null)
            return
        }
        pendingPickModel = result
        pendingPickDest = dest
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            // .litertlm 没有公开 MIME，交给系统按文件名选择
            type = "*/*"
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_MODEL)
        } catch (t: Throwable) {
            pendingPickModel = null
            pendingPickDest = null
            result.error("pick_failed", t.message ?: t.toString(), null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_MODEL) {
            val result = pendingPickModel
            val dest = pendingPickDest
            pendingPickModel = null
            pendingPickDest = null
            if (result == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || dest.isNullOrBlank()) {
                result.success(null)
                return
            }
            runHeavy(result) {
                val target = File(dest)
                target.parentFile?.mkdirs()
                contentResolver.openInputStream(uri)?.use { input ->
                    target.outputStream().use { output -> input.copyTo(output) }
                } ?: throw IllegalStateException("无法读取所选文件")
                target.absolutePath
            }
            return
        }
        if (requestCode != REQ_DELETE) return
        val result = pendingDelete
        pendingDelete = null
        val confirmed = resultCode == Activity.RESULT_OK
        result?.success(
            mapOf("deleted" to if (confirmed) -1 else 0, "confirmed" to confirmed),
        )
    }
}
