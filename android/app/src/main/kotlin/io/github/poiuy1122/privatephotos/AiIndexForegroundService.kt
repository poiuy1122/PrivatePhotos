package io.github.poiuy1122.privatephotos

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import io.flutter.plugin.common.MethodCall

/**
 * AI 索引的前台服务：应用退到后台 / 锁屏后继续跑索引。
 *
 * 只负责保活与通知，真正的推理仍在 Flutter 主隔离区执行，进度由 Dart
 * 通过 MethodChannel 推过来。任务从最近任务里划掉时（stopWithTask）服务
 * 随之停止；索引进度每 50 条写一次盘，下次打开应用会自动续跑。
 *
 * 索引期间持 PARTIAL_WAKE_LOCK，灭屏后 CPU 仍能继续跑。Android 15 对
 * dataSync 前台服务限制每天 6 小时，唤醒锁与 [onTimeout] 都按这个上限处理。
 */
class AiIndexForegroundService : Service() {

    companion object {
        private const val TAG = "AiIndexForeground"

        /** MainActivity 启动服务时附带的 action。 */
        const val ACTION_START = "io.github.poiuy1122.privatephotos.AI_INDEX_START"

        const val EXTRA_CHANNEL_NAME = "channelName"
        const val EXTRA_DONE_CHANNEL_NAME = "doneChannelName"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_CURRENT = "current"
        const val EXTRA_TOTAL = "total"

        private const val PROGRESS_CHANNEL_ID = "ai_index_progress"
        private const val DONE_CHANNEL_ID = "ai_index_done"
        private const val PROGRESS_NOTIFICATION_ID = 0x1A01
        private const val DONE_NOTIFICATION_ID = 0x1A02

        private const val WAKE_LOCK_TAG = "PrivatePhotos:AiIndex"

        /** Android 15 的 dataSync 前台服务上限为 6 小时，保持一致。 */
        private const val WAKE_LOCK_TIMEOUT_MS = 6L * 60L * 60L * 1000L

        /** 当前存活的服务实例；同一进程里由 MainActivity 直接调用更新。 */
        @Volatile
        private var instance: AiIndexForegroundService? = null

        /** Dart 侧刷新进度通知。服务没在跑时是空操作。 */
        fun update(call: MethodCall) {
            val service = instance ?: return
            service.updateNotification(
                title = call.argument<String>(EXTRA_TITLE) ?: "",
                text = call.argument<String>(EXTRA_TEXT) ?: "",
                current = call.argument<Number>(EXTRA_CURRENT)?.toInt() ?: 0,
                total = call.argument<Number>(EXTRA_TOTAL)?.toInt() ?: 0,
            )
        }

        /**
         * Dart 侧结束索引。传了 completedTitle 时再留一条完成通知；
         * 暂停 / 失败 / 应用被销毁都只移除进度通知。
         */
        fun stop(call: MethodCall, context: Context) {
            val service = instance
            if (service == null) {
                context.stopService(
                    Intent(context, AiIndexForegroundService::class.java),
                )
                return
            }
            service.finish(
                doneChannelName = call.argument<String>("doneChannelName"),
                completedTitle = call.argument<String>("completedTitle"),
                completedText = call.argument<String>("completedText"),
            )
        }
    }

    private var notificationTitle: String = ""
    private var notificationText: String = ""
    private var notificationCurrent: Int = 0
    private var notificationTotal: Int = 0
    private var progressChannelName: String = "AI 索引"
    private var doneChannelName: String = "AI 索引完成"

    private var wakeLock: PowerManager.WakeLock? = null
    private var finished = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != ACTION_START) {
            stopSelf(startId)
            return START_NOT_STICKY
        }

        finished = false
        notificationTitle = intent.getStringExtra(EXTRA_TITLE) ?: ""
        notificationText = intent.getStringExtra(EXTRA_TEXT) ?: ""
        notificationCurrent = intent.getIntExtra(EXTRA_CURRENT, 0)
        notificationTotal = intent.getIntExtra(EXTRA_TOTAL, 0)
        progressChannelName =
            intent.getStringExtra(EXTRA_CHANNEL_NAME) ?: progressChannelName
        doneChannelName =
            intent.getStringExtra(EXTRA_DONE_CHANNEL_NAME) ?: doneChannelName

        ensureChannel(
            PROGRESS_CHANNEL_ID,
            progressChannelName,
            NotificationManager.IMPORTANCE_LOW,
        )
        startForeground(
            PROGRESS_NOTIFICATION_ID,
            buildProgressNotification(),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
        )
        acquireWakeLock()
        return START_NOT_STICKY
    }

    /**
     * Android 15 的 dataSync 前台服务到达每日上限时回调。
     *
     * 这里主动停下服务并释放唤醒锁，别让系统按超时未停处理。索引本身会被
     * 冻结或杀掉，已建好的部分每 50 条落一次盘，下次打开应用续跑。
     */
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "dataSync foreground service timed out; stopping")
        finish(doneChannelName = null, completedTitle = null, completedText = null)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 划掉最近任务时 stopWithTask 会停掉服务；这里兜底释放唤醒锁。
        releaseWakeLock()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        instance = null
        releaseWakeLock()
        runCatching { stopForeground(STOP_FOREGROUND_REMOVE) }
        super.onDestroy()
    }

    // ---------------------------------------------------------------
    // 通知
    // ---------------------------------------------------------------

    private fun updateNotification(
        title: String,
        text: String,
        current: Int,
        total: Int,
    ) {
        if (finished) return
        notificationTitle = title
        notificationText = text
        notificationCurrent = current
        notificationTotal = total
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(PROGRESS_NOTIFICATION_ID, buildProgressNotification())
    }

    private fun buildProgressNotification(): Notification {
        val builder = Notification.Builder(this, PROGRESS_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ai_index)
            .setContentTitle(notificationTitle)
            .setContentText(notificationText)
            .setContentIntent(openAppIntent())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setShowWhen(false)
        if (notificationTotal > 0) {
            builder.setProgress(
                notificationTotal,
                notificationCurrent.coerceIn(0, notificationTotal),
                false,
            )
        } else {
            builder.setProgress(0, 0, true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // 应用在前台时也立刻显示，否则系统会延迟约 10 秒。
            builder.setForegroundServiceBehavior(
                Notification.FOREGROUND_SERVICE_IMMEDIATE,
            )
        }
        return builder.build()
    }

    /**
     * 停止前台服务。只在本次真的跑完时传 [completedTitle]，此时额外留
     * 一条可点击的完成通知。
     */
    private fun finish(
        doneChannelName: String?,
        completedTitle: String?,
        completedText: String?,
    ) {
        if (finished) return
        finished = true
        val title = completedTitle
        if (!title.isNullOrBlank()) {
            val channel = doneChannelName ?: this.doneChannelName
            ensureChannel(
                DONE_CHANNEL_ID,
                channel,
                NotificationManager.IMPORTANCE_DEFAULT,
            )
            val notification = Notification.Builder(this, DONE_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_ai_index)
                .setContentTitle(title)
                .setContentText(completedText ?: "")
                .setContentIntent(openAppIntent())
                .setAutoCancel(true)
                .setShowWhen(false)
                .build()
            val manager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(DONE_NOTIFICATION_ID, notification)
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        releaseWakeLock()
        stopSelf()
    }

    private fun ensureChannel(id: String, name: String, importance: Int) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(id) != null) return
        val channel = NotificationChannel(id, name, importance).apply {
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    private fun openAppIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    // ---------------------------------------------------------------
    // 保活
    // ---------------------------------------------------------------

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = power.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                WAKE_LOCK_TAG,
            ).apply {
                setReferenceCounted(false)
                acquire(WAKE_LOCK_TIMEOUT_MS)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "acquire wake lock failed", t)
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (t: Throwable) {
            Log.w(TAG, "release wake lock failed", t)
        } finally {
            wakeLock = null
        }
    }
}
