package app.petmonitor.pet_monitor

import android.os.Build
import android.Manifest.permission
import android.content.pm.PackageManager.PERMISSION_GRANTED
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

open class BaseActivity : FlutterActivity() {
    private val media = mutableMapOf(permission.CAMERA to "摄像头", permission.RECORD_AUDIO to "麦克风").apply {
        if (Build.VERSION.SDK_INT >= 33) put(permission.POST_NOTIFICATIONS, "通话通知")
    }
    private var visible = false
    override fun onResume() { super.onResume(); visible = true }
    override fun onPause() { visible = false; super.onPause() }
    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        CallService.stop(this)
        CallService.bridge?.setMethodCallHandler(null)
        CallService.bridge = null
        super.cleanUpFlutterEngine(engine)
    }
    private var reply: MethodChannel.Result? = null
    private fun missing() = media.keys.filter { checkSelfPermission(it) != PERMISSION_GRANTED }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val calls = MethodChannel(engine.dartExecutor.binaryMessenger, "pet_monitor/background_calls")
        CallService.bridge = calls
        calls.setMethodCallHandler { call, result ->
            when (call.method) {
                "stop" -> { CallService.stop(this); result.success(null) }
                "sync" -> {
                    if (checkSelfPermission(permission.CAMERA) != PERMISSION_GRANTED ||
                        checkSelfPermission(permission.RECORD_AUDIO) != PERMISSION_GRANTED) {
                        CallService.stop(this)
                        result.success(null)
                    } else try {
                        CallService.update(this, CallService.State(call.argument<String>("phase") ?: "idle",
                            call.argument<String>("peer").orEmpty(), call.argument<String>("id").orEmpty(),
                            call.argument<Boolean>("auto") == true), visible)
                        result.success(null)
                    } catch (_: RuntimeException) {
                        result.error("background_calls", "请回到应用开启后台通话", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "pet_monitor/permissions").setMethodCallHandler { call, result ->
            val needed = missing()
            if (call.method == "request" && needed.isNotEmpty() && reply == null) {
                reply = result
                requestPermissions(needed.toTypedArray(), 714)
            } else result.success(needed.map { media[it] })
        }
    }
    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 714) {
            reply?.success(missing().map { media[it] })
            reply = null
        }
    }
}
