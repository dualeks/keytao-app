package ink.rea.keytao_app

import android.app.Activity
import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver
import android.provider.Settings
import android.view.Window
import android.view.WindowManager
import android.widget.Toast
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

// The activity handles the system permission round trip; the editable window belongs to the overlay.
class QuickAddActivity : Activity() {
    private var engine: FlutterEngine? = null
    private var flutterView: FlutterView? = null
    private var overlay: Dialog? = null
    private var androidChannel: KeytaoAndroidChannel? = null
    private var waitingForPermission = false
    private var saving = false
    private var completed = false
    private val pending = ArrayDeque<Intent>()

    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setLayout(1, 1)
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        waitingForPermission = savedInstanceState?.getBoolean("waitingForPermission") ?: false
        savedInstanceState?.getParcelable<Intent>("currentRequest")?.let(::setIntent)
        savedInstanceState?.getParcelableArrayList<Intent>("pendingRequests")?.let(pending::addAll)
        showRequest()
    }

    private val isDirectAction: Boolean
        get() = when (intent.getStringExtra("action")) {
            "pin_candidate", "hide_candidate" -> true
            else -> false
        }

    private fun showRequest() {
        if (isDirectAction || Settings.canDrawOverlays(this)) showEditor()
        else if (!waitingForPermission) {
            AlertDialog.Builder(this)
                .setTitle("在当前应用上方编辑词条")
                .setMessage("请在系统设置中允许 KeyTao 显示在其他应用上层。关闭词条窗口即可返回输入。")
                .setNegativeButton("取消") { _, _ -> complete(false) }
                .setPositiveButton("去授权") { _, _ ->
                    waitingForPermission = true
                    runCatching {
                        startActivityForResult(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")), permissionRequest)
                    }.onFailure { fail("无法打开悬浮窗设置") }
                }
                .setOnCancelListener { complete(false) }
                .show()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean("waitingForPermission", waitingForPermission)
        outState.putParcelable("currentRequest", intent)
        outState.putParcelableArrayList("pendingRequests", ArrayList(pending))
    }

    @Deprecated("Use Activity Result API for new AndroidX activities")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == permissionRequest) {
            waitingForPermission = false
            if (Settings.canDrawOverlays(this)) showEditor() else fail("未授予悬浮窗权限")
        } else androidChannel?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        androidChannel?.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        pending.addLast(intent)
    }

    private fun showEditor() {
        if (engine != null || isFinishing) return
        try {
            val popupEngine = FlutterEngine(this).also { engine = it }
            val messenger = popupEngine.dartExecutor.binaryMessenger
            val host = MethodChannel(messenger, "keytao/android")
            androidChannel = KeytaoAndroidChannel(this, host).also { host.setMethodCallHandler(it) }
            var request: Map<String, String>? =
                fields.mapNotNull { field -> intent.getStringExtra(field)?.let { field to it } }.toMap()
            MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeRequest" -> {
                        result.success(request)
                        request = null
                    }
                    "setBusy" -> { saving = call.arguments == true; overlay?.setCancelable(!saving); result.success(null) }
                    "close" -> { result.success(null); complete(call.arguments == true) }
                    else -> result.notImplemented()
                }
            }
            val view = FlutterView(this, FlutterTextureView(this)).also { flutterView = it }
            view.attachToFlutterEngine(popupEngine)
            val dialog = Dialog(this).also { overlay = it }
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
            dialog.setContentView(view)
            dialog.setCanceledOnTouchOutside(false)
            dialog.setOnCancelListener { if (!saving) complete(false) }
            val popup = checkNotNull(dialog.window)
            @Suppress("DEPRECATION")
            if (!isDirectAction) {
                popup.setType(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE)
            }
            popup.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            popup.clearFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM or WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            popup.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            popup.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
            resize(popup)
            dialog.show()
            val assets = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            popupEngine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(assets, "quickAddMain"))
            popupEngine.lifecycleChannel.appIsResumed()
        } catch (_: Exception) {
            fail("无法显示词条窗口")
        }
    }

    private fun resize(popup: Window) {
        val display = resources.displayMetrics
        popup.setLayout(minOf((520 * display.density).roundToInt(), (display.widthPixels * 0.94).roundToInt()),
            minOf((540 * display.density).roundToInt(), (display.heightPixels * 0.83).roundToInt()))
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        overlay?.window?.let(::resize)
    }

    private fun fail(message: String) {
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        complete(false)
    }

    private fun complete(saved: Boolean) {
        if (completed) return
        completed = true
        intent.receiver()?.send(if (saved) RESULT_OK else RESULT_CANCELED, Bundle.EMPTY)
        if (pending.isEmpty()) {
            finishAndRemoveTask()
        } else {
            // Deliver the method reply before tearing down this request's Flutter engine.
            Handler(Looper.getMainLooper()).post {
                if (!isFinishing && !isDestroyed) {
                    releaseEditor()
                    setIntent(pending.removeFirst())
                    saving = false
                    completed = false
                    showRequest()
                }
            }
        }
    }

    private fun releaseEditor() {
        overlay?.dismiss()
        flutterView?.detachFromFlutterEngine()
        engine?.lifecycleChannel?.appIsDetached()
        engine?.destroy()
        overlay = null
        flutterView = null
        engine = null
        androidChannel = null
    }

    override fun onDestroy() {
        releaseEditor()
        if (isFinishing) {
            if (!completed) intent.receiver()?.send(RESULT_CANCELED, Bundle.EMPTY)
            pending.forEach { it.receiver()?.send(RESULT_CANCELED, Bundle.EMPTY) }
        }
        super.onDestroy()
    }

    companion object {
        const val channelName = "ink.rea.keytao/quick-add"
        private const val permissionRequest = 4603
        private val fields = arrayOf("action", "packageKey", "schema", "word", "code")

        @Suppress("DEPRECATION")
        private fun Intent.receiver(): ResultReceiver? = getParcelableExtra("reply")

        fun open(context: Context, request: Map<*, *>, reply: MethodChannel.Result? = null) {
            val intent = Intent(context, QuickAddActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            fields.forEach { field -> (request[field] as? String)?.let { intent.putExtra(field, it) } }
            if (reply != null) {
                intent.putExtra("reply", object : ResultReceiver(Handler(Looper.getMainLooper())) {
                    override fun onReceiveResult(code: Int, data: Bundle?) {
                        reply.success(code == RESULT_OK)
                    }
                })
            }
            context.startActivity(intent)
        }
    }
}
