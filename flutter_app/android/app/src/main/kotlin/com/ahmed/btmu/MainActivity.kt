package com.ahmed.btmu

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.pm.PackageManager
import android.content.Intent
import android.net.Uri
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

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
//   - Dart -> native `exportBackupFile {path, fileName}`: streams a
//     finished `.btmu` backup archive (can be GBs, so never bytes —
//     file_picker's saveFile needs the whole file in memory) to a
//     user-chosen destination via ACTION_CREATE_DOCUMENT (Storage
//     Access Framework: Google Drive, local storage, ...). Result
//     true = saved, false = user cancelled, error = failure. The
//     copy itself runs on a background thread in 256 KB chunks; see
//     exportBackupFile / onActivityResult below.
class MainActivity : AudioServiceActivity() {

    private var bridgeChannel: MethodChannel? = null

    // Captured at engine setup: the launching intent, before any
    // onNewIntent can replace it.
    private var launchLink: String? = null

    // In-flight exportBackupFile state, touched only on the main
    // thread (the copy thread reports back through runOnUiThread).
    // pendingExportResult != null = one export is already running
    // (picker up or copy in progress); a second call is rejected so
    // the first result can never be answered twice or lost.
    // exportAwaitingPicker separates "waiting for onActivityResult"
    // from "copying", so a stray duplicate activity result cannot
    // start a second copy.
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportFile: File? = null
    private var exportAwaitingPicker = false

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
                "exportBackupFile" -> exportBackupFile(call, result)
                else -> result.notImplemented()
            }
        }
        bridgeChannel = channel

        // Change icon (`btmu/app_icon`, see
        // lib/features/settings/app_icon_service.dart). Launcher
        // entry is an activity-alias: .MainActivityDefault (enabled
        // in the manifest, night-qualified icon follows system dark)
        // plus one disabled alias per alternate icon. Switching
        // enables the target alias first, then disables the rest,
        // so exactly one launcher alias ends up enabled and the app
        // is never left without a launcher entry mid-switch.
        val iconChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "btmu/app_icon"
        )
        iconChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getCurrent" -> result.success(currentIconId())
                "setIcon" -> {
                    val name = call.argument<String>("name")
                    if (name != null && name !in ICON_ALIASES) {
                        result.error("unknown_icon", "Unknown icon $name", null)
                    } else {
                        try {
                            applyIcon(name)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error(
                                "icon_failed",
                                e.message ?: "Could not change the icon",
                                null
                            )
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun aliasComponent(suffix: String): ComponentName =
        ComponentName(packageName, "$packageName.MainActivity$suffix")

    private fun currentIconId(): String? {
        // The enabled alternate alias, if any; default (or a state
        // where only the default alias is enabled) reads as null.
        for ((id, suffix) in ICON_ALIASES) {
            val state = packageManager.getComponentEnabledSetting(
                aliasComponent(suffix)
            )
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return id
            }
        }
        return null
    }

    private fun applyIcon(id: String?) {
        val targetSuffix = if (id == null) "Default" else ICON_ALIASES.getValue(id)
        val pm = packageManager
        // Enable the target first: at no point is every launcher
        // alias disabled. DONT_KILL_APP keeps this process (and
        // background audio) alive across the toggle.
        pm.setComponentEnabledSetting(
            aliasComponent(targetSuffix),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP
        )
        val allSuffixes = listOf("Default") + ICON_ALIASES.values
        for (suffix in allSuffixes) {
            if (suffix == targetSuffix) continue
            pm.setComponentEnabledSetting(
                aliasComponent(suffix),
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.dataString?.let { raw ->
            bridgeChannel?.invokeMethod("onLink", raw)
        }
    }

    // --- exportBackupFile (streaming backup save) ---

    private fun exportBackupFile(call: MethodCall, result: MethodChannel.Result) {
        if (pendingExportResult != null) {
            result.error(
                "export_busy",
                "A backup export is already in progress",
                null
            )
            return
        }
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
            result.error("bad_path", "exportBackupFile needs a file path", null)
            return
        }
        val file = File(path)
        if (!file.isFile) {
            result.error(
                "export_missing_file",
                "Backup file not found: $path",
                null
            )
            return
        }
        // Dart's temp archive is named `.btmu-export-<fileName>`; the
        // title extra is what the picker proposes, so it must be the
        // real fileName, stripped of any path separators.
        val requestedName = call.argument<String>("fileName")
            ?.substringAfterLast('/')
            ?.substringAfterLast('\\')
        val fileName = if (requestedName.isNullOrEmpty()) file.name else requestedName

        // ACTION_CREATE_DOCUMENT (API 19+, well under minSdk) lets the
        // user pick the destination — Drive, Downloads, an SD card —
        // and hands back a Uri we stream into. application/octet-stream
        // because .btmu is a custom extension: a zip type would make
        // some providers rename or reject it, octet-stream is accepted
        // everywhere and keeps the .btmu name from EXTRA_TITLE.
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, fileName)
        }
        pendingExportResult = result
        pendingExportFile = file
        exportAwaitingPicker = true
        try {
            startActivityForResult(intent, EXPORT_BACKUP_REQUEST_CODE)
        } catch (e: ActivityNotFoundException) {
            finishExportError(
                "export_no_handler",
                "No app on this phone can save the backup file"
            )
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != EXPORT_BACKUP_REQUEST_CODE || !exportAwaitingPicker) {
            // Not ours (or a duplicate): plugins and Flutter keep
            // their existing activity-result behaviour untouched.
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        exportAwaitingPicker = false
        val uri = data?.data
        val file = pendingExportFile
        if (resultCode != Activity.RESULT_OK || uri == null || file == null) {
            // User backed out of the picker: false = cancelled, a
            // normal outcome for Dart, not an error.
            finishExport(false)
            return
        }
        copyExportToUri(file, uri)
    }

    // Stream-copies the archive to the picked destination in 256 KB
    // chunks on a background thread — a multi-GB backup never enters
    // memory whole. The pending result stays set for the whole copy,
    // so the single-flight guard covers copying too, and it is
    // answered exactly once, back on the main thread.
    private fun copyExportToUri(file: File, uri: Uri) {
        Thread {
            try {
                // "wt" truncates first, so overwriting a larger old
                // backup cannot leave a stale tail behind. A provider
                // that refuses the mode gets the plain default instead;
                // the refusal happens before any byte is written.
                val output = try {
                    contentResolver.openOutputStream(uri, "wt")
                } catch (e: Exception) {
                    contentResolver.openOutputStream(uri)
                } ?: throw IllegalStateException("Could not open the chosen destination")
                FileInputStream(file).use { input ->
                    output.use { out ->
                        val buffer = ByteArray(256 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            out.write(buffer, 0, read)
                        }
                        out.flush()
                    }
                }
                runOnUiThread { finishExport(true) }
            } catch (e: Exception) {
                runOnUiThread {
                    finishExportError(
                        "export_failed",
                        e.message ?: "Could not save the backup file"
                    )
                }
            }
        }.start()
    }

    // Answers the pending export exactly once. Main thread only.
    // Safe to call twice: the second call finds nothing pending.
    private fun finishExport(value: Boolean) {
        val result = pendingExportResult ?: return
        pendingExportResult = null
        pendingExportFile = null
        exportAwaitingPicker = false
        result.success(value)
    }

    private fun finishExportError(code: String, message: String) {
        val result = pendingExportResult ?: return
        pendingExportResult = null
        pendingExportFile = null
        exportAwaitingPicker = false
        result.error(code, message, null)
    }

    companion object {
        // Arbitrary, unlikely to collide with a plugin's code; the
        // exportAwaitingPicker check means even a collision is only
        // consumed while our own picker is actually up.
        private const val EXPORT_BACKUP_REQUEST_CODE = 0x4254 // "BT"

        // Registry id -> .MainActivity<Suffix> launcher alias.
        // Mirrors appIconOptions in app_icon_service.dart and the
        // activity-alias entries in AndroidManifest.xml.
        private val ICON_ALIASES = mapOf(
            "obsidian" to "Obsidian",
            "deep_harbour" to "DeepHarbour",
            "bt_blue" to "BtBlue",
            "ember" to "Ember",
            "crimson" to "Crimson",
            "umber" to "Umber",
            "ivory" to "Ivory",
            "warm_neutral" to "WarmNeutral",
            "pale_harbour" to "PaleHarbour",
            "pale_terracotta" to "PaleTerracotta",
            "pale_rose" to "PaleRose",
            "stone_mist" to "StoneMist"
        )
    }
}
