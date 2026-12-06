package APP_NAMESPACE

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import com.google.firebase.FirebaseApp
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private companion object {
        const val ID_CARD_SAVE_REQUEST = 5401
        const val ID_CARD_FILENAME = "School-ID-Card.pdf"
    }
    private var pendingIdCardSave: Pair<ByteArray, MethodChannel.Result>? = null

    private fun saveIdCard(bytes: ByteArray, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            Thread {
                val resolver = contentResolver
                var destination: android.net.Uri? = null
                try {
                    val values = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, ID_CARD_FILENAME)
                        put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
                        put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                    }
                    val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: error("Downloads folder unavailable")
                    destination = uri
                    resolver.openOutputStream(uri)?.use { it.write(bytes) }
                        ?: error("Download could not be opened")
                    if (resolver.update(uri, ContentValues().apply {
                        put(MediaStore.MediaColumns.IS_PENDING, 0)
                    }, null, null) != 1) error("Download could not be published")
                    runOnUiThread { result.success(true) }
                } catch (e: Exception) {
                    destination?.let { runCatching { resolver.delete(it, null, null) } }
                    runOnUiThread { result.error("ID_CARD_SAVE", "Could not save ID card", null) }
                }
            }.start()
            return
        }
        if (pendingIdCardSave != null) {
            result.error("ID_CARD_SAVE", "A save is already open", null)
            return
        }
        pendingIdCardSave = bytes to result
        try {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/pdf")
                .putExtra(Intent.EXTRA_TITLE, ID_CARD_FILENAME), ID_CARD_SAVE_REQUEST)
        } catch (e: Exception) {
            pendingIdCardSave = null
            result.error("ID_CARD_SAVE", "Could not open file picker", null)
        }
    }

    @Deprecated("Android document picker callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != ID_CARD_SAVE_REQUEST) return
        val (bytes, result) = pendingIdCardSave ?: return
        pendingIdCardSave = null
        val destination = data?.data
        if (resultCode != Activity.RESULT_OK || destination == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                contentResolver.openOutputStream(destination, "wt")?.use { it.write(bytes) }
                    ?: error("Selected file could not be opened")
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("ID_CARD_SAVE", "Could not save ID card", null) }
            }
        }.start()
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "vidyasaarthi/id_card_download")
            .setMethodCallHandler { call, result ->
                val bytes = call.arguments as? ByteArray
                when {
                    call.method != "save" -> result.notImplemented()
                    bytes == null || bytes.isEmpty() -> result.error("ID_CARD_SAVE", "Invalid ID card", null)
                    else -> saveIdCard(bytes, result)
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "vidyasaarthi/school_messaging")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceInfo" -> result.success("${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL} • Android ${android.os.Build.VERSION.RELEASE} (SDK ${android.os.Build.VERSION.SDK_INT})")
                    "prepare" -> {
                        val data = call.arguments as? Map<*, *>
                        val project = data?.get("projectId") as? String
                        val sender = data?.get("messagingSenderId") as? String
                        val appId = data?.get("appId") as? String
                        val apiKey = data?.get("apiKey") as? String
                        if (project == null || sender == null || appId == null || apiKey == null ||
                            !project.matches(Regex("^[a-z][a-z0-9-]{4,61}[a-z0-9]$")) ||
                            !sender.matches(Regex("^[0-9]+$")) || !appId.startsWith("1:$sender:android:") ||
                            !apiKey.startsWith("AIza")) {
                            result.error("SCHOOL_CONFIG", "Invalid school Firebase configuration", null)
                        } else {
                            val current = FirebaseApp.getApps(applicationContext)
                                .firstOrNull { it.name == FirebaseApp.DEFAULT_APP_NAME }?.options
                            val saved = getSharedPreferences("saarthi_school_firebase", Context.MODE_PRIVATE)
                                .edit().putString("projectId", project).putString("appId", appId)
                                .putString("messagingSenderId", sender).putString("apiKey", apiKey).commit()
                            if (!saved) result.error("SCHOOL_CONFIG", "Could not save school configuration", null)
                            else result.success(current != null &&
                                (current.projectId != project || current.applicationId != appId || current.apiKey != apiKey))
                        }
                    }
                    "restart" -> {
                        result.success(null)
                        Handler(Looper.getMainLooper()).postDelayed({
                            startActivity(Intent(this, com.vidyasaarthi.runtime.SchoolRestartActivity::class.java)
                                .putExtra("previousPid", Process.myPid()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        }, 250)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
