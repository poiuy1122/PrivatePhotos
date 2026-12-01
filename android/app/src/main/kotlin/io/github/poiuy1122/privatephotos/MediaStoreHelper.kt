package io.github.poiuy1122.privatephotos

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Process
import android.provider.MediaStore
import android.util.Size
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import kotlin.math.roundToInt

/**
 * 封装 MediaStore（系统相册）的读写能力：
 *  - 读取系统图片/视频（含分相册分组、缩略图）
 *  - 把系统媒体复制进应用私有目录（导入）
 *  - 把应用里的媒体写入系统相册（导出）
 *  - 读取本地视频元数据 / 抽帧（应用内视频封面）
 */
object MediaStoreHelper {

    const val TYPE_IMAGE = 1
    const val TYPE_VIDEO = 3

    /** 应用导出到系统相册时使用的相册目录名 */
    const val EXPORT_ALBUM = "PrivatePhotos"

    /** 应用自己的媒体目录名，位于 /storage/emulated/0/ 下 */
    const val PUBLIC_DIR = "PrivatePhotos"

    // ---------------------------------------------------------------
    // 路径 & 权限
    // ---------------------------------------------------------------

    fun paths(context: Context): Map<String, Any?> {
        val external = context.getExternalFilesDir(null)
        return mapOf(
            "documents" to (external?.absolutePath ?: context.filesDir.absolutePath),
            "cache" to context.cacheDir.absolutePath,
            "externalAvailable" to (external != null),
        )
    }

    /** 公共存储下的媒体根目录：/storage/emulated/0/PrivatePhotos */
    fun publicRoot(context: Context): File =
        File(Environment.getExternalStorageDirectory(), PUBLIC_DIR)

    /** 旧版本使用的应用私有外部目录：/storage/emulated/0/Android/data/<pkg>/files/gallery */
    fun privateRoot(context: Context): File =
        File(context.getExternalFilesDir(null) ?: context.filesDir, "gallery")

    /** Android 11+ 是否已授予「所有文件访问权限」 */
    fun hasAllFilesAccess(): Boolean =
        if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager() else true

    /** 能否直接写 /storage/emulated/0/PrivatePhotos */
    fun canWritePublic(context: Context): Boolean {
        if (hasAllFilesAccess()) return true
        if (Build.VERSION.SDK_INT <= 28) {
            return granted(context, Manifest.permission.WRITE_EXTERNAL_STORAGE)
        }
        // Android 10 可以通过 requestLegacyExternalStorage 直接写公共目录
        return Build.VERSION.SDK_INT == 29
    }

    /**
     * 存储信息：
     *  - publicRoot   公共媒体目录（用户可见）
     *  - privateRoot  旧版私有目录（迁移来源）
     *  - writable     当前是否可以写入公共目录
     */
    fun storageInfo(context: Context): Map<String, Any?> {
        val public = publicRoot(context)
        val writable = canWritePublic(context) &&
            runCatching {
                if (!public.exists()) public.mkdirs()
                public.canWrite()
            }.getOrDefault(false)
        return mapOf(
            "publicRoot" to public.absolutePath,
            "privateRoot" to privateRoot(context).absolutePath,
            "writable" to writable,
            "allFilesAccess" to hasAllFilesAccess(),
            "sdk" to Build.VERSION.SDK_INT,
        )
    }

    fun requiredPermissions(): Array<String> {
        return when {
            Build.VERSION.SDK_INT >= 34 -> arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
            )

            Build.VERSION.SDK_INT >= 33 -> arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
            )

            Build.VERSION.SDK_INT <= 28 -> arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            )

            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    /**
     * full     —— 可读取全部图片与视频（含「所有文件访问」）
     * partial  —— Android 14+ 用户只授权了部分照片
     * denied   —— 尚未授权
     *
     * 只按权限位判断，不再探测 MediaStore 能否查到行：没有相册权限时也能
     * 查到应用自己导出/拥有的媒体，探测会把「完全没授权」误判成 partial。
     */
    fun permissionStatus(context: Context): String {
        // 「所有文件访问」授予后 MediaStore 全部可读，等同完全授权。
        // 不能直接用 hasAllFilesAccess()：它在 API < 30 返回 true（那是给
        // 写公共目录用的），而读取仍取决于下面的运行时权限。
        if (Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager()) {
            return "full"
        }
        val imageGranted = granted(context, Manifest.permission.READ_MEDIA_IMAGES) ||
            granted(context, Manifest.permission.READ_EXTERNAL_STORAGE)
        val videoGranted = granted(context, Manifest.permission.READ_MEDIA_VIDEO) ||
            granted(context, Manifest.permission.READ_EXTERNAL_STORAGE)
        if (imageGranted && videoGranted) return "full"
        // Android 14+ 的「仅选中的照片」：READ_MEDIA_IMAGES/VIDEO 未授予，
        // 但系统会授予 READ_MEDIA_VISUAL_USER_SELECTED。
        if (Build.VERSION.SDK_INT >= 34 &&
            granted(context, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        ) {
            return "partial"
        }
        return "denied"
    }

    private fun granted(context: Context, permission: String): Boolean {
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    }

    // ---------------------------------------------------------------
    // 查询
    // ---------------------------------------------------------------

    private val fullProjection = arrayOf(
        MediaStore.MediaColumns._ID,
        MediaStore.MediaColumns.DISPLAY_NAME,
        MediaStore.MediaColumns.MIME_TYPE,
        MediaStore.MediaColumns.SIZE,
        MediaStore.MediaColumns.DATE_ADDED,
        MediaStore.MediaColumns.DATE_MODIFIED,
        "datetaken",
        MediaStore.MediaColumns.WIDTH,
        MediaStore.MediaColumns.HEIGHT,
        MediaStore.MediaColumns.BUCKET_ID,
        MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
        MediaStore.MediaColumns.RELATIVE_PATH,
        MediaStore.Files.FileColumns.MEDIA_TYPE,
        MediaStore.MediaColumns.DURATION,
    )

    private val fallbackProjection = arrayOf(
        MediaStore.MediaColumns._ID,
        MediaStore.MediaColumns.DISPLAY_NAME,
        MediaStore.MediaColumns.MIME_TYPE,
        MediaStore.MediaColumns.SIZE,
        MediaStore.MediaColumns.DATE_ADDED,
        MediaStore.MediaColumns.DATE_MODIFIED,
        MediaStore.Files.FileColumns.MEDIA_TYPE,
    )

    /**
     * 查询系统媒体。
     * @param type "image" / "video" / "all"
     * @param bucketId 可选，按系统相册分组过滤
     */
    fun queryMedia(
        context: Context,
        type: String,
        bucketId: Long?,
        limit: Int,
        offset: Int,
    ): List<Map<String, Any?>> {
        val selection = StringBuilder()
        val args = ArrayList<String>()
        when (type) {
            "image" -> selection.append("media_type = ${TYPE_IMAGE}")
            "video" -> selection.append("media_type = ${TYPE_VIDEO}")
            else -> selection.append("media_type IN (${TYPE_IMAGE},${TYPE_VIDEO})")
        }
        selection.append(" AND _size > 0")
        if (bucketId != null) {
            selection.append(" AND bucket_id = ?")
            args.add(bucketId.toString())
        }
        // Android 15+ 的 MediaProvider 会拒绝 sortOrder 中的 LIMIT / OFFSET
        // （java.lang.IllegalArgumentException: Invalid token LIMIT），因此分页在内存里做。
        val sort = "date_added DESC"

        val uri = MediaStore.Files.getContentUri("external")
        val collected = runCatching {
            readRows(context, uri, fullProjection, selection.toString(), args.toTypedArray(), sort)
        }.getOrElse {
            runCatching {
                readRows(
                    context, uri, fallbackProjection, selection.toString(),
                    args.toTypedArray(), sort,
                )
            }.getOrElse { emptyList() }
        }
        val start = offset.coerceAtLeast(0)
        val paged = if (limit > 0) {
            collected.drop(start).take(limit)
        } else {
            collected.drop(start)
        }
        return paged.mapNotNull { it.toAsset() }
    }

    private fun readRows(
        context: Context,
        uri: Uri,
        projection: Array<String>,
        selection: String,
        args: Array<String>?,
        sort: String,
    ): List<Map<String, String>> {
        val rows = ArrayList<Map<String, String>>()
        val cursor = context.contentResolver.query(uri, projection, selection, args, sort)
            ?: return rows
        cursor.use { c ->
            while (c.moveToNext()) {
                val row = HashMap<String, String>(projection.size)
                for (column in projection) {
                    val index = c.getColumnIndex(column)
                    if (index >= 0 && !c.isNull(index)) {
                        row[column] = c.getString(index)
                    }
                }
                rows.add(row)
            }
        }
        return rows
    }

    private fun Map<String, String>.toAsset(): Map<String, Any?>? {
        val id = this["_id"]?.toLongOrNull() ?: return null
        val mediaType = this["media_type"]?.toIntOrNull() ?: return null
        val isVideo = mediaType == TYPE_VIDEO
        val uri = ContentUris.withAppendedId(
            if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            id,
        )
        val added = (this["date_added"]?.toLongOrNull() ?: 0L) * 1000L
        val modified = (this["date_modified"]?.toLongOrNull() ?: 0L) * 1000L
        val taken = this["datetaken"]?.toLongOrNull() ?: 0L
        val bucketId = this["bucket_id"]?.toLongOrNull() ?: 0L
        return mapOf(
            "id" to id,
            "type" to if (isVideo) "video" else "image",
            "uri" to uri.toString(),
            "name" to (this["_display_name"] ?: "未命名"),
            "mimeType" to (this["mime_type"] ?: if (isVideo) "video/mp4" else "image/jpeg"),
            "size" to (this["_size"]?.toLongOrNull() ?: 0L),
            "dateAdded" to added,
            "dateModified" to modified,
            "dateTaken" to taken,
            "durationMs" to (this["duration"]?.toLongOrNull() ?: 0L),
            "width" to (this["width"]?.toIntOrNull() ?: 0),
            "height" to (this["height"]?.toIntOrNull() ?: 0),
            "bucketId" to bucketId,
            "bucketName" to (this["bucket_display_name"] ?: "系统相册"),
            "relativePath" to (this["relative_path"] ?: ""),
        )
    }

    /** 系统相册分组（按 bucket 归并），每组最多取 4 张缩略图作为封面参考 */
    fun queryBuckets(context: Context): List<Map<String, Any?>> {
        val rows = runCatching {
            readRows(
                context,
                MediaStore.Files.getContentUri("external"),
                arrayOf(
                    MediaStore.MediaColumns._ID,
                    MediaStore.Files.FileColumns.MEDIA_TYPE,
                    MediaStore.MediaColumns.BUCKET_ID,
                    MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
                    MediaStore.MediaColumns.DATE_ADDED,
                ),
                "media_type IN (${TYPE_IMAGE},${TYPE_VIDEO})",
                null,
                "date_added DESC",
            )
        }.getOrElse { emptyList() }

        data class Bucket(
            val id: Long,
            val name: String,
            var count: Int = 0,
            var covers: MutableList<Map<String, Any?>> = ArrayList(),
        )

        val buckets = LinkedHashMap<Long, Bucket>()
        for (row in rows) {
            val id = row["bucket_id"]?.toLongOrNull() ?: 0L
            val name = row["bucket_display_name"] ?: "系统相册"
            val bucket = buckets.getOrPut(id) { Bucket(id, name) }
            bucket.count += 1
            if (bucket.covers.size < 4) {
                val mediaId = row["_id"]?.toLongOrNull() ?: 0L
                val type = row["media_type"]?.toIntOrNull() ?: TYPE_IMAGE
                bucket.covers.add(mapOf("id" to mediaId, "type" to if (type == TYPE_VIDEO) "video" else "image"))
            }
        }
        return buckets.values.map {
            mapOf(
                "bucketId" to it.id,
                "bucketName" to it.name,
                "count" to it.count,
                "covers" to it.covers,
            )
        }
    }

    // ---------------------------------------------------------------
    // 缩略图
    // ---------------------------------------------------------------

    private fun thumbFile(context: Context, key: String): File {
        val dir = File(context.cacheDir, "thumbs")
        if (!dir.exists()) dir.mkdirs()
        return File(dir, key)
    }

    fun thumbnail(context: Context, id: Long, type: String, pixels: Int): String {
        val safePx = if (pixels <= 0) 256 else pixels.coerceAtMost(1024)
        val target = thumbFile(context, "sys_${type}_${id}_$safePx.jpg")
        if (target.exists() && target.length() > 0) return target.absolutePath

        val isVideo = type == "video"
        val uri = ContentUris.withAppendedId(
            if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            id,
        )
        var bitmap: Bitmap? = null
        if (Build.VERSION.SDK_INT >= 29) {
            bitmap = runCatching {
                context.contentResolver.loadThumbnail(uri, Size(safePx, safePx), null)
            }.getOrNull()
        }
        if (bitmap == null) {
            bitmap = runCatching {
                val options = BitmapFactory.Options().apply { inSampleSize = 2 }
                if (isVideo) {
                    MediaStore.Video.Thumbnails.getThumbnail(
                        context.contentResolver, id,
                        MediaStore.Video.Thumbnails.MINI_KIND, options,
                    )
                } else {
                    MediaStore.Images.Thumbnails.getThumbnail(
                        context.contentResolver, id,
                        MediaStore.Images.Thumbnails.MINI_KIND, options,
                    )
                }
            }.getOrNull()
        }
        val result = bitmap ?: return ""
        return try {
            FileOutputStream(target).use { out ->
                result.compress(Bitmap.CompressFormat.JPEG, 86, out)
            }
            if (!result.isRecycled) result.recycle()
            target.absolutePath
        } catch (e: IOException) {
            ""
        }
    }

    /** 为应用内的视频文件抽一帧作为封面（结果缓存到 cache/thumbs） */
    fun videoThumbnailFromPath(context: Context, path: String, timeMs: Long, pixels: Int): String {
        val file = File(path)
        if (!file.exists()) return ""
        val safePx = if (pixels <= 0) 320 else pixels.coerceAtMost(1080)
        val key = "vid_${file.absolutePath.hashCode()}_${file.length()}_${timeMs}_$safePx.jpg"
        val target = thumbFile(context, key)
        if (target.exists() && target.length() > 0) return target.absolutePath

        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            val raw = if (Build.VERSION.SDK_INT >= 27) {
                retriever.getScaledFrameAtTime(
                    timeMs * 1000L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    safePx, safePx,
                )
            } else {
                retriever.getFrameAtTime(timeMs * 1000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            } ?: return ""
            FileOutputStream(target).use { out ->
                raw.compress(Bitmap.CompressFormat.JPEG, 86, out)
            }
            raw.recycle()
            target.absolutePath
        } catch (t: Throwable) {
            ""
        } finally {
            runCatching { retriever.release() }
        }
    }

    /**
     * 为应用内的图片生成网格缩略图（结果缓存到 cache/thumbs）。
     *
     * 网格原先每次滚动都用 `Image.file` + `cacheWidth` 现场解码原图：一张
     * 4K 照片即使只显示 480px，也要先把整张图读出来再缩放。预生成一次小
     * JPEG 之后，滚动只剩读一个几十 KB 的缓存文件，首屏之外不再有解码尖峰。
     *
     * 文件名带文件长度与修改时间：图片被编辑 / 外部同名替换后会自动生成
     * 新文件，Flutter 侧不需要到处清缓存。
     */
    fun imageThumbnailFromPath(context: Context, path: String, pixels: Int): String {
        val file = File(path)
        if (!file.exists() || file.length() <= 0) return ""
        val safePx = if (pixels <= 0) 480 else pixels.coerceAtMost(2048)
        val key = "img_${file.absolutePath.hashCode()}_${file.length()}_" +
            "${file.lastModified()}_$safePx.jpg"
        val target = thumbFile(context, key)
        if (target.exists() && target.length() > 0) return target.absolutePath

        val bitmap = decodeImageThumbnail(file, safePx) ?: return ""
        // 预生成批次与网格的按需请求可能同时命中同一张图：各自解码后先写
        // 独立的临时文件，再原子替换正式文件，避免两股流交错写出半截 JPEG。
        val temp = File(target.parentFile, "${target.name}.${Thread.currentThread().id}.tmp")
        return try {
            // 带透明通道的图片（PNG / WebP）压成 JPEG 会变黑底：先铺一层
            // 白底再压。纯照片没有 alpha，直接压，省一次整图拷贝。
            val flattened = flattenAlpha(bitmap)
            try {
                FileOutputStream(temp).use { out ->
                    flattened.compress(Bitmap.CompressFormat.JPEG, 86, out)
                }
                if (temp.length() <= 0) {
                    runCatching { temp.delete() }
                    ""
                } else if (temp.renameTo(target) || run {
                        runCatching { target.delete() }
                        temp.renameTo(target)
                    }) {
                    target.absolutePath
                } else {
                    // 极端文件系统不支持覆盖改名：临时文件本身也是完整
                    // JPEG，直接交给 Flutter 显示，下次会重新生成正式文件。
                    temp.absolutePath
                }
            } finally {
                if (!flattened.isRecycled) flattened.recycle()
                if (flattened !== bitmap && !bitmap.isRecycled) bitmap.recycle()
            }
        } catch (t: Throwable) {
            runCatching { temp.delete() }
            ""
        }
    }

    /**
     * 缩略图目标尺寸：宽度不超过 [maxWidth]，高度再加一道防爆上限。
     *
     * 宽度语义与 Flutter 的 `cacheWidth` 一致：竖图也按 480 宽缩，查看器
     * 底部的小缩略图才能直接复用同一份文件。高度上限是给长截图 / 全景图
     * 兜底，避免 480 宽 × 上万高把解码内存顶爆。
     */
    private fun targetSize(width: Int, height: Int, maxWidth: Int): Pair<Int, Int> {
        if (width <= 0 || height <= 0) return width to height
        val maxHeight = maxWidth * 4
        var scale = if (width > maxWidth) maxWidth.toFloat() / width else 1f
        if (height * scale > maxHeight) scale = maxHeight.toFloat() / height
        if (scale >= 1f) return width to height
        return (width * scale).roundToInt().coerceAtLeast(1) to
            (height * scale).roundToInt().coerceAtLeast(1)
    }

    /** 解码并按目标宽度缩放；ImageDecoder 解不了的格式退回 BitmapFactory。 */
    private fun decodeImageThumbnail(file: File, maxEdge: Int): Bitmap? {
        return try {
            val source = ImageDecoder.createSource(file)
            ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                val width = info.size.width
                val height = info.size.height
                val (targetWidth, targetHeight) = targetSize(width, height, maxEdge)
                if (targetWidth != width || targetHeight != height) {
                    decoder.setTargetSize(targetWidth, targetHeight)
                }
                // 软件位图才能 compress；硬件位图调用 compress 会抛异常。
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } catch (t: Throwable) {
            decodeWithBitmapFactory(file, maxEdge)
        }
    }

    /**
     * BitmapFactory 兜底：ImageDecoder 不支持的旧格式 / 损坏文件。
     *
     * BitmapFactory 不会自动按 EXIF 旋转，这里自己读方向并变换，否则竖拍
     * 照片的缩略图会躺倒（原图经 Flutter 解码时是正的）。
     */
    private fun decodeWithBitmapFactory(file: File, maxEdge: Int): Bitmap? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            // 按宽度降采样：竖图不会因为「最长边」判据被采得过小，
            // 之后再精确缩到 targetSize。
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= maxEdge) {
                sample *= 2
            }
            val decoded = BitmapFactory.decodeFile(
                file.absolutePath,
                BitmapFactory.Options().apply { inSampleSize = sample },
            ) ?: return null
            val oriented = applyExifOrientation(file, decoded)
            val (targetWidth, targetHeight) = targetSize(
                oriented.width,
                oriented.height,
                maxEdge,
            )
            if (targetWidth == oriented.width && targetHeight == oriented.height) {
                return oriented
            }
            val scaled = Bitmap.createScaledBitmap(
                oriented,
                targetWidth,
                targetHeight,
                true,
            )
            if (scaled !== oriented && !oriented.isRecycled) oriented.recycle()
            scaled
        } catch (t: Throwable) {
            null
        }
    }

    /** 按 EXIF 方向旋转 / 翻转位图；没有方向信息时原样返回。 */
    private fun applyExifOrientation(file: File, bitmap: Bitmap): Bitmap {
        val orientation = runCatching {
            ExifInterface(file.absolutePath).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
            else -> return bitmap
        }
        return try {
            val transformed = Bitmap.createBitmap(
                bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true,
            )
            if (transformed !== bitmap && !bitmap.isRecycled) bitmap.recycle()
            transformed
        } catch (t: Throwable) {
            bitmap
        }
    }

    /** 把透明像素压到白底上；没有 alpha 的位图直接返回，避免多余拷贝。 */
    private fun flattenAlpha(bitmap: Bitmap): Bitmap {
        if (!bitmap.hasAlpha()) return bitmap
        return try {
            val flattened = Bitmap.createBitmap(
                bitmap.width,
                bitmap.height,
                Bitmap.Config.ARGB_8888,
            )
            val canvas = Canvas(flattened)
            canvas.drawColor(Color.WHITE)
            canvas.drawBitmap(bitmap, 0f, 0f, null)
            if (!bitmap.isRecycled) bitmap.recycle()
            flattened
        } catch (t: Throwable) {
            bitmap
        }
    }

    /**
     * 批量预生成图片缩略图（由网格滚动之外的后台任务调用）。
     *
     * 逐张串行生成，避免同时开多条解码把人像 / 高像素照片的内存顶爆；
     * 线程优先级临时降到 BACKGROUND，生成期间不会和前台滚动、视频抽帧
     * 抢 CPU。返回成功生成的「原图路径 → 缓存文件路径」列表。
     */
    fun prewarmImageThumbnails(
        context: Context,
        paths: List<String>,
        pixels: Int,
    ): List<Map<String, String?>> {
        val previousPriority = Process.getThreadPriority(Process.myTid())
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
        val results = ArrayList<Map<String, String?>>(paths.size)
        try {
            for (path in paths) {
                if (path.isEmpty()) continue
                val thumb = imageThumbnailFromPath(context, path, pixels)
                if (thumb.isNotEmpty()) {
                    results.add(mapOf("path" to path, "thumb" to thumb))
                }
            }
        } finally {
            Process.setThreadPriority(previousPriority)
        }
        return results
    }

    /**
     * 把视频里的音轨导出成 m4a，供 EmbeddingGemma 2 做音频向量。
     *
     * 只取开头 [maxDurationMs]，长视频不整段解码；没有音轨或编码不被
     * MediaMuxer 支持时返回空串，由 Flutter 侧跳过这条音频。
     */
    fun extractAudioToM4a(path: String, dest: String, maxDurationMs: Long): String {
        val file = File(path)
        if (!file.exists()) return ""
        val target = File(dest)
        target.parentFile?.mkdirs()
        if (target.exists() && !target.delete()) return ""

        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        return try {
            extractor.setDataSource(file.absolutePath)
            var audioTrack = -1
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrack = i
                    break
                }
            }
            if (audioTrack < 0) return ""

            extractor.selectTrack(audioTrack)
            val format = extractor.getTrackFormat(audioTrack)
            val maxInputSize = if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
            } else {
                256 * 1024
            }
            muxer = MediaMuxer(target.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val outTrack = muxer.addTrack(format)
            muxer.start()

            val buffer = ByteBuffer.allocateDirect(maxInputSize.coerceAtLeast(64 * 1024))
            val info = MediaCodec.BufferInfo()
            val limitUs = if (maxDurationMs > 0) maxDurationMs * 1000L else Long.MAX_VALUE
            while (true) {
                val size = extractor.readSampleData(buffer, 0)
                if (size < 0) break
                val timeUs = extractor.sampleTime
                if (timeUs > limitUs) break
                info.offset = 0
                info.size = size
                info.presentationTimeUs = timeUs.coerceAtLeast(0)
                info.flags = extractor.sampleFlags
                muxer.writeSampleData(outTrack, buffer, info)
                if (!extractor.advance()) break
            }
            target.absolutePath
        } catch (t: Throwable) {
            runCatching { target.delete() }
            ""
        } finally {
            runCatching { muxer?.stop() }
            runCatching { muxer?.release() }
            runCatching { extractor.release() }
        }
    }

    /**
     * 用系统相册里「已经缓存的缩略图」给应用内视频预置封面。
     *
     * 目标文件名与 [videoThumbnailFromPath] 完全一致（timeMs = 0），
     * 所以导入时预置好之后，网格再请求封面会直接命中文件、不再抽帧。
     */
    fun seedVideoPosterFromSystem(
        context: Context,
        sourceId: Long,
        path: String,
        pixels: Int,
    ): String {
        val file = File(path)
        if (!file.exists()) return ""
        val safePx = if (pixels <= 0) 384 else pixels.coerceAtMost(1080)
        val key = "vid_${file.absolutePath.hashCode()}_${file.length()}_0_$safePx.jpg"
        val target = thumbFile(context, key)
        if (target.exists() && target.length() > 0) return target.absolutePath
        return try {
            val uri = ContentUris.withAppendedId(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                sourceId,
            )
            val bitmap = if (Build.VERSION.SDK_INT >= 29) {
                context.contentResolver.loadThumbnail(uri, Size(safePx, safePx), null)
            } else {
                MediaStore.Video.Thumbnails.getThumbnail(
                    context.contentResolver,
                    sourceId,
                    MediaStore.Video.Thumbnails.MINI_KIND,
                    null,
                )
            } ?: return ""
            FileOutputStream(target).use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 86, out)
            }
            bitmap.recycle()
            target.absolutePath
        } catch (t: Throwable) {
            ""
        }
    }

    /** 读取本地媒体元数据（视频时长、分辨率） */
    fun metadata(path: String): Map<String, Any?> {
        val file = File(path)
        if (!file.exists()) return emptyMap()
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            fun number(key: Int): Long =
                retriever.extractMetadata(key)?.toLongOrNull() ?: 0L
            mapOf(
                "durationMs" to number(MediaMetadataRetriever.METADATA_KEY_DURATION),
                "width" to number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH),
                "height" to number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT),
                "mimeType" to (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) ?: ""),
            )
        } catch (t: Throwable) {
            emptyMap()
        } finally {
            runCatching { retriever.release() }
        }
    }

    // ---------------------------------------------------------------
    // 导入 / 导出
    // ---------------------------------------------------------------

    fun mediaUri(id: Long, type: String): Uri {
        return ContentUris.withAppendedId(
            if (type == "video") MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            id,
        )
    }

    /** 把系统媒体复制到应用目录，返回实际写入的字节数 */
    fun copyAsset(context: Context, id: Long, type: String, destPath: String): Long {
        val dest = File(destPath)
        dest.parentFile?.mkdirs()
        val uri = mediaUri(id, type)
        val input = context.contentResolver.openInputStream(uri)
            ?: throw IOException("无法读取系统文件")
        input.use { source ->
            FileOutputStream(dest).use { out -> source.copyTo(out) }
        }
        return dest.length()
    }

    private fun uniqueDisplayName(name: String): String = name

    /** 把应用私有目录里的媒体写入系统相册，返回新 Uri 与路径 */
    fun exportToGallery(
        context: Context,
        path: String,
        mimeType: String,
        displayName: String,
    ): Map<String, Any?> {
        val source = File(path)
        if (!source.exists()) throw IOException("文件不存在：$path")
        val isVideo = mimeType.startsWith("video")
        val safeName = uniqueDisplayName(displayName.ifBlank { source.name })

        if (Build.VERSION.SDK_INT >= 29) {
            val collection = if (isVideo) {
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } else {
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            }
            val relative = ((if (isVideo) Environment.DIRECTORY_MOVIES
            else Environment.DIRECTORY_PICTURES) + "/" + EXPORT_ALBUM + "/")
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = context.contentResolver.insert(collection, values)
                ?: throw IOException("系统相册拒绝了写入请求")
            try {
                context.contentResolver.openOutputStream(uri)?.use { out ->
                    source.inputStream().use { it.copyTo(out) }
                } ?: throw IOException("无法写入系统相册")
                val publish = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                context.contentResolver.update(uri, publish, null, null)
            } catch (t: Throwable) {
                runCatching { context.contentResolver.delete(uri, null, null) }
                throw t
            }
            return mapOf("uri" to uri.toString(), "path" to relative, "displayName" to safeName)
        }

        // Android 9 及以下：直接写入公共目录并通知媒体扫描
        @Suppress("DEPRECATION")
        val baseDir = Environment.getExternalStoragePublicDirectory(
            if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES,
        )
        val dir = File(baseDir, EXPORT_ALBUM)
        if (!dir.exists()) dir.mkdirs()
        var target = File(dir, safeName)
        var index = 1
        val dot = safeName.lastIndexOf('.')
        val stem = if (dot > 0) safeName.substring(0, dot) else safeName
        val ext = if (dot > 0) safeName.substring(dot) else ""
        while (target.exists()) {
            target = File(dir, "$stem($index)$ext")
            index++
        }
        source.inputStream().use { input ->
            FileOutputStream(target).use { out -> input.copyTo(out) }
        }
        android.media.MediaScannerConnection.scanFile(
            context, arrayOf(target.absolutePath), arrayOf(mimeType), null,
        )
        return mapOf(
            "uri" to Uri.fromFile(target).toString(),
            "path" to target.absolutePath,
            "displayName" to target.name,
        )
    }

    /** 批量删除系统媒体所用的 Uri 列表 */
    fun deleteUris(ids: List<Long>, types: List<String>): List<Uri> {
        val uris = ArrayList<Uri>(ids.size)
        ids.forEachIndexed { index, id ->
            val type = types.getOrElse(index) { "image" }
            uris.add(mediaUri(id, type))
        }
        return uris
    }

    /** Android 11 以下没有「删除请求」对话框，直接调用 ContentResolver */
    fun deleteDirect(context: Context, uris: List<Uri>): Int {
        var deleted = 0
        for (uri in uris) {
            deleted += runCatching { context.contentResolver.delete(uri, null, null) }.getOrDefault(0)
        }
        return deleted
    }
}
