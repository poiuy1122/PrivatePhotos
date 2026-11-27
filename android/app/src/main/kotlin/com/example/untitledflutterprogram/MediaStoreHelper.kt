package com.example.untitledflutterprogram

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Size
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer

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
