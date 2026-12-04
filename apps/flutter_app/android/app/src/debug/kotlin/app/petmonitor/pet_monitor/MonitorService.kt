package app.petmonitor.pet_monitor

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.*
import android.util.Log
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.webrtc.VideoSink
import org.webrtc.VideoTrack
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.concurrent.atomic.AtomicLong

class MonitorService : Service() {
    companion object {
        var active = false
            private set
        private var state = "已停止"
        private val frames = AtomicLong()
        private var runtime: MethodChannel? = null
        var videoTrack: VideoTrack? = null
            private set(value) {
                field = value
                previewChanged?.invoke(value)
            }
        var previewChanged: ((VideoTrack?) -> Unit)? = null
        fun switchCamera(result: MethodChannel.Result) {
            val bridge = runtime
            if (videoTrack == null || bridge == null) result.error("camera", "摄像头尚未就绪", null)
            else bridge.invokeMethod("switchCamera", null, result)
        }
        @Volatile private var aspectRatio = 4.0 / 3.0
        fun status() = mapOf("aspectRatio" to aspectRatio, "active" to active, "state" to state, "frames" to frames.get())
    }

    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private val sink = VideoSink {
        aspectRatio = it.rotatedWidth.toDouble() / it.rotatedHeight
        val count = frames.incrementAndGet()
        if (count == 1L || count % 50L == 0L) Log.i("PetMonitorHost", "frames=$count")
    }
    private val main = Handler(Looper.getMainLooper())
    private var closing = false
    private var failure: String? = null
    private var audio = false
    private var denied = false
    private var share = false
    private val startupTimeout = Runnable { stop("采集启动超时") }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop" || intent == null) {
            stop(null)
            return START_NOT_STICKY
        }
        if (active) return START_NOT_STICKY
        if (!ViewingKey(this).accepts(intent.getStringExtra("token"))) {
            stopSelf()
            return START_NOT_STICKY
        }
        active = true
        state = "启动中"
        frames.set(0)
        audio = intent.getBooleanExtra("audio", false)
        share = intent.getBooleanExtra("share", false)
        denied = intent.getBooleanExtra("audioDenied", false)
        try {
            val notification = notification()
            if (Build.VERSION.SDK_INT >= 30) {
                val types = ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or
                    (if (audio) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0)
                startForeground(104, notification, types)
            } else startForeground(104, notification)
            val worker = FlutterEngine(applicationContext)
            engine = worker
            channel = MethodChannel(worker.dartExecutor.binaryMessenger, "pet_monitor/runtime").also { bridge ->
                bridge.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "config" -> result.success(mapOf("address" to probeAddress(), "audio" to audio, "share" to share))
                        "network" -> result.success(networkType(this))
                        "verifyKey" -> result.success(ViewingKey(this).accepts(call.arguments as? String))
                        "attach" -> {
                            val plugin = worker.plugins.get(FlutterWebRTCPlugin::class.java) as? FlutterWebRTCPlugin
                            val video = plugin?.getTrackForId(call.arguments as String, null) as? VideoTrack
                            if (closing || video == null) result.error("track", "视频轨不可用", null)
                            else {
                                videoTrack = video
                                video.addSink(sink)
                                result.success(null)
                            }
                        }
                        "ready" -> {
                            if (!closing) {
                                main.removeCallbacks(startupTimeout)
                                state = "运行中（${call.arguments}）" + if (denied) "，麦克风未授权" else ""
                                Log.i("PetMonitorHost", "ready")
                            }
                            result.success(null)
                        }
                        "failed" -> { result.success(null); stop(call.arguments as String) }
                        else -> result.notImplemented()
                    }
                }
            }
            runtime = channel
            val path = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            worker.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(path, "hostMain"))
            main.postDelayed(startupTimeout, 30000)
        } catch (e: RuntimeException) {
            stop("前台服务初始化失败")
        }
        return START_NOT_STICKY
    }

    private fun probeAddress(): String {
        // Bind only to the VPN address, or to loopback when testing without a VPN.
        return NetworkInterface.getNetworkInterfaces().toList().filter { it.name.startsWith("tun") }
            .flatMap { it.inetAddresses.toList() }.filterIsInstance<Inet4Address>()
            .firstOrNull { it.address[0].toInt() == 100 && (it.address[1].toInt() and 255) in 64..127 }
            ?.hostAddress ?: "127.0.0.1"
    }

    private fun notification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("monitor", "监控服务", NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, "monitor")
        } else Notification.Builder(this)
        val stop = PendingIntent.getService(this, 1, Intent(this, MonitorService::class.java).setAction("stop"), PendingIntent.FLAG_IMMUTABLE)
        val open = PendingIntent.getActivity(this, 2, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return builder.setSmallIcon(android.R.drawable.ic_menu_camera).setContentTitle("${getString(R.string.app_name)} 正在监控")
            .setContentText(if (share) "已允许测试查看端连接" else if (audio) "相机和麦克风已启用" else "相机已启用，仅统计采集帧")
            .setContentIntent(open).addAction(android.R.drawable.ic_delete, "停止监控", stop)
            .setOngoing(true).build()
    }

    private fun stop(reason: String?) {
        if (closing) return
        closing = true
        failure = reason
        state = "停止中"
        main.removeCallbacks(startupTimeout)
        videoTrack?.removeSink(sink)
        videoTrack = null
        val bridge = channel
        if (bridge == null) { stopSelf(); return }
        main.postDelayed({ stopSelf() }, 5000)
        bridge.invokeMethod("shutdown", null, object : MethodChannel.Result {
            override fun success(result: Any?) = stopSelf()
            override fun error(code: String, msg: String?, details: Any?) = stopSelf()
            override fun notImplemented() = stopSelf()
        })
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        videoTrack?.removeSink(sink)
        videoTrack = null
        runtime = null
        channel?.setMethodCallHandler(null)
        engine?.destroy()
        engine = null
        state = failure ?: "已停止"
        Log.i("PetMonitorHost", "stopped frames=${frames.get()} state=$state")
        active = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
