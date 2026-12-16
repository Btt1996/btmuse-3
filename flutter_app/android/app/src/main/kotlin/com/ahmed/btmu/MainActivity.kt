package com.ahmed.btmu

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// audio_service requires AudioServiceActivity: with a plain FlutterActivity
// AudioService.init() throws a PlatformException (wrong Activity / engine),
// which used to kill main() before runApp() and leave a white screen.
//
// 3.2: this activity also implements the `btmu/native_bridge` method
// channel (see lib/core/deep_link.dart), mirroring AppDelegate.swift.
// Before this the channel did not exist on Android at all, so the
// Telegram bot-link import threw MissingPluginException on every send
// and Telegram never opened. Methods:
//   - Dart -> native `getInitialLink`: the intent data that
//     cold-launched the app, if any.
//   - Dart -> native `openExternalUrl {url}`: opens an http(s) URL in
//     whatever app claims it (Telegram for t.me links). Errors carry a
//     code Dart can turn into a clear sentence: `bad_url`,
//     `no_handler`.
//   - Native -> Dart `onLink <raw>`: a link that arrived while running
//     (singleTop, so it lands in onNewIntent).
class MainActivity : AudioServiceActivity() {

    private var bridgeChannel: MethodChannel? = null

    // Captured at engine setup: the launching intent, before any
    // onNewIntent can replace it.
    private var launchLink: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (launchLink == null) {
            launchLink = intent?.dataString
        }
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "btmu/native_bridge"
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> result.success(launchLink)
                "openExternalUrl" -> {
                    val raw = call.argument<String>("url")
                    val uri = raw?.let { Uri.parse(it) }
                    if (uri == null || (uri.scheme != "http" && uri.scheme != "https")) {
                        result.error("bad_url", "Not an http(s) URL", null)
                    } else {
                        try {
                            // No resolveActivity check: Android 11+ package
                            // visibility would need a <queries> entry, and
                            // ACTION_VIEW for https needs none. A missing
                            // handler throws, and that throw is the answer.
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (e: ActivityNotFoundException) {
                            result.error(
                                "no_handler",
                                "No app on this phone can open that link",
                                null
                            )
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        bridgeChannel = channel
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.dataString?.let { raw ->
            bridgeChannel?.invokeMethod("onLink", raw)
        }
    }
}
