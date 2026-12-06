package ink.rea.keytao_app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var androidChannel: KeytaoAndroidChannel? = null
    private var appLinkChannel: MethodChannel? = null
    private var playBilling: KeytaoPlayBilling? = null

    private fun takeAppUrl(intent: Intent?): String? {
        if (intent?.getStringExtra("keytao_page") != "ai-subscribe") return null
        intent.removeExtra("keytao_page")
        return "keytao://ime/ai-subscribe"
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        appLinkChannel?.let { channel ->
            takeAppUrl(intent)?.let { channel.invokeMethod("openAppUrl", it) }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        playBilling?.dispose()
        playBilling = KeytaoPlayBilling(this, flutterEngine.dartExecutor.binaryMessenger)
        appLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "keytao/app-links")
            .apply {
                setMethodCallHandler { call, result ->
                    if (call.method == "takeAppUrl") result.success(takeAppUrl(intent))
                    else result.notImplemented()
                }
            }
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "keytao/android")
        val channel = KeytaoAndroidChannel(this, methodChannel)
        androidChannel = channel
        methodChannel.setMethodCallHandler(channel)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, QuickAddActivity.channelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "open") {
                    runCatching {
                        QuickAddActivity.open(this, call.arguments as? Map<*, *> ?: emptyMap<String, String>(), result)
                    }.onFailure { result.error("quick_add", "无法打开词条窗口", null) }
                } else result.notImplemented()
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        androidChannel?.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        androidChannel?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        KeytaoAndroidPaths.retryResolution()
        super.onCreate(savedInstanceState)
        KeytaoRuntimeLog.adoptAppLoggerIfEnabled()
    }

    override fun onResume() {
        super.onResume()
        playBilling?.resume()
        KeytaoAndroidPaths.retryResolution()
        KeytaoRuntimeLog.adoptAppLoggerIfEnabled()
    }

    override fun onDestroy() {
        playBilling?.dispose()
        androidChannel?.dispose()
        super.onDestroy()
    }
}
