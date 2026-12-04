package app.petmonitor.pet_monitor

import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import io.flutter.plugin.common.MethodChannel

/** Keeps the logged-in call engine's process foreground while the activity is covered. */
class CallService : Service() {
    data class State(val phase: String, val peer: String, val id: String, val auto: Boolean)
    companion object {
        var state: State? = null
        var bridge: MethodChannel? = null
        private var instance: CallService? = null
        private const val SERVICE_ID = 108
        private const val RING_ID = 109

        fun update(context: Context, next: State, visible: Boolean) {
            state = next
            val service = instance
            if (service != null) {
                service.publish(next)
            } else if (visible) {
                val intent = Intent(context, CallService::class.java)
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            }
        }
        fun stop(context: Context) {
            state = null
            context.stopService(Intent(context, CallService::class.java))
        }
    }
    private val manager get() = getSystemService(NotificationManager::class.java)
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("calls_online", "后台通话", NotificationManager.IMPORTANCE_LOW))
            manager.createNotificationChannel(NotificationChannel("calls_incoming", "来电", NotificationManager.IMPORTANCE_HIGH))
        }
    }
    private fun builder(channel: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, channel) else Notification.Builder(this)

    private fun action(kind: String, id: String): PendingIntent {
        val intent = Intent(this, CallService::class.java).setAction(kind)
            .setData(Uri.Builder().scheme("petcall").authority("action").appendPath(id).build())
        return PendingIntent.getService(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
    }
    private fun publish(current: State) {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        val ongoing = builder("calls_online").setContentIntent(open)
            .setSmallIcon(android.R.drawable.sym_call_incoming).setOngoing(true).setOnlyAlertOnce(true)
        if (current.phase == "idle") {
            ongoing.setContentTitle("${getString(R.string.app_name)} 通话待机")
                .setContentText(if (current.auto) "来电将自动接听" else "等待来电")
        } else {
            ongoing.setContentTitle(current.peer)
                .setContentText(if (current.phase == "active") "视频通话中" else "正在连接通话")
                .addAction(android.R.drawable.ic_delete, "挂断", action("hang", current.id))
        }
        if (Build.VERSION.SDK_INT >= 30) {
            startForeground(SERVICE_ID, ongoing.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else startForeground(SERVICE_ID, ongoing.build())
        if (current.phase == "ringing" && !current.auto) {
            val incoming = builder("calls_incoming").setSmallIcon(android.R.drawable.sym_call_incoming)
                .setCategory(Notification.CATEGORY_CALL).setContentTitle("视频来电").setContentText(current.peer)
                .setContentIntent(open).setOngoing(true)
                .addAction(android.R.drawable.sym_action_call, "接听", action("accept", current.id))
                .addAction(android.R.drawable.ic_delete, "拒接", action("hang", current.id))
            manager.notify(RING_ID, incoming.build())
        } else manager.cancel(RING_ID)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val current = state
        if (current == null || bridge == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action != null) {
            val id = intent.data?.lastPathSegment
            if (id == current.id && id.isNotEmpty() && intent.action in listOf("accept", "hang")) {
                bridge?.invokeMethod(intent.action!!, id)
            }
        } else {
            try { publish(current) }
            catch (_: SecurityException) {
                bridge?.invokeMethod("unavailable", null)
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }
    override fun onDestroy() {
        instance = null
        manager.cancel(RING_ID)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
