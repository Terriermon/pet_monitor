package app.petmonitor.pet_monitor

import com.cloudwebrtc.webrtc.FlutterRTCVideoRenderer
import org.webrtc.VideoTrack
import android.Manifest.permission
import android.content.Intent
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : BaseActivity() {
    private val viewingKey by lazy { ViewingKey(this) }
    private var requestedToken: String? = null
    private var pending: MethodChannel.Result? = null
    private var audio = false
    private var share = false

    private var preview: FlutterRTCVideoRenderer? = null
    private var textureId: Long? = null
    private var attachPreview: ((VideoTrack?) -> Unit)? = null

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        if (MonitorService.previewChanged === attachPreview) MonitorService.previewChanged = null
        preview?.Dispose()
        preview = null
        textureId = null
        super.cleanUpFlutterEngine(engine)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        attachPreview = { track ->
            if (track == null) {
                preview?.Dispose()
                preview = null
                textureId = null
            } else {
                if (preview == null) {
                    val producer = engine.renderer.createSurfaceProducer()
                    preview = FlutterRTCVideoRenderer(producer)
                    textureId = producer.id()
                }
                preview?.setVideoTrack(track)
            }
        }
        MonitorService.previewChanged = attachPreview
        attachPreview?.invoke(MonitorService.videoTrack)
        MethodChannel(engine.dartExecutor.binaryMessenger, "pet_monitor/host").setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(MonitorService.status() + mapOf("hasKey" to viewingKey.configured, "network" to networkType(this), "textureId" to textureId))
                "switchCamera" -> MonitorService.switchCamera(result)
                "initializeKey", "saveKey" -> {
                    if (MonitorService.active || pending != null) result.error("busy", "请先停止监听", null)
                    else if (call.method == "initializeKey" && viewingKey.configured) result.success(null)
                    else try {
                        viewingKey.save(call.arguments as String)
                        result.success(null)
                    } catch (e: Exception) { result.error("key", "密钥保存失败", null) }
                }
                "stop" -> {
                    if (MonitorService.active) startService(Intent(this, MonitorService::class.java).setAction("stop"))
                    result.success(null)
                }
                "start" -> {
                    val token = call.argument<String>("token")
                    if (token == null || !viewingKey.accepts(token)) {
                        result.error("key", "请先设置密钥，并输入已保存的密钥", null)
                    } else if (pending != null || MonitorService.active) {
                        result.error("busy", "监控正在启动或运行", null)
                    } else {
                        requestedToken = token
                        pending = result
                        audio = call.argument<Boolean>("audio") == true
                        share = call.argument<Boolean>("share") == true
                        val required = mutableListOf(permission.CAMERA)
                        if (audio) required.add(permission.RECORD_AUDIO)
                        if (Build.VERSION.SDK_INT >= 33) required.add(permission.POST_NOTIFICATIONS)
                        val missing = required.filter { checkSelfPermission(it) != PERMISSION_GRANTED }
                        if (missing.isEmpty()) startApproved() else requestPermissions(missing.toTypedArray(), 302)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 302 && pending != null) startApproved()
    }

    private fun startApproved() {
        val result = pending ?: return
        pending = null
        val token = requestedToken
        requestedToken = null
        if (checkSelfPermission(permission.CAMERA) != PERMISSION_GRANTED) {
            result.error("camera", "需要相机权限才能开始监控", null)
            return
        }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(permission.POST_NOTIFICATIONS) != PERMISSION_GRANTED) {
            result.error("notification", "开启持续通知后可启动监控", null)
            return
        }
        val enabled = audio && checkSelfPermission(permission.RECORD_AUDIO) == PERMISSION_GRANTED
        val intent = Intent(this, MonitorService::class.java).putExtra("audio", enabled)
            .putExtra("token", token).putExtra("audioDenied", audio && !enabled).putExtra("share", share)
        try {
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
            result.success(null)
        } catch (e: RuntimeException) {
            result.error("foreground", "请在应用可见时重新启动", null)
        }
    }
}
