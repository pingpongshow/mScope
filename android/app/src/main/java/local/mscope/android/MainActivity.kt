package local.mscope.android

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.MediaStore
import android.util.Base64
import android.util.Log
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebViewAssetLoader
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Android shell for mScope. The UI and image pipeline are the shared web core (assets/web);
 * this class supplies what a web page cannot do itself: camera permission, file pickers and
 * saving captures into the device's Pictures / Movies / Download collections.
 */
class MainActivity : Activity() {
    private lateinit var web: WebView
    private var pendingPermission: PermissionRequest? = null
    private var pendingChooser: ValueCallback<Array<Uri>>? = null

    private companion object {
        const val TAG = "mScope"
        const val ORIGIN = "https://appassets.androidplatform.net"
        const val START = "$ORIGIN/assets/web/index.html"
        const val REQ_CAMERA = 1
        const val REQ_CHOOSER = 2
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val assets = WebViewAssetLoader.Builder()
            .addPathHandler("/assets/", WebViewAssetLoader.AssetsPathHandler(this))
            .build()

        web = WebView(this)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                assets.shouldInterceptRequest(request.url)

            // The app only ever shows its own bundled page.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !request.url.toString().startsWith("$ORIGIN/assets/web/")
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) {
                val wantsCamera = request.resources.contains(PermissionRequest.RESOURCE_VIDEO_CAPTURE)
                if (!wantsCamera || !request.origin.toString().startsWith(ORIGIN)) { request.deny(); return }
                if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                    request.grant(arrayOf(PermissionRequest.RESOURCE_VIDEO_CAPTURE))
                } else {
                    pendingPermission?.deny()
                    pendingPermission = request
                    requestPermissions(arrayOf(Manifest.permission.CAMERA), REQ_CAMERA)
                }
            }

            override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                pendingChooser?.onReceiveValue(null)
                pendingChooser = callback
                val intent = Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*")
                return try {
                    startActivityForResult(Intent.createChooser(intent, "Open image"), REQ_CHOOSER); true
                } catch (e: Exception) {
                    pendingChooser = null; false
                }
            }
        }
        web.addJavascriptInterface(Host(), "AndroidHost")
        setContentView(web)
        if (savedInstanceState == null) web.loadUrl(START) else web.restoreState(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        web.saveState(outState)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode != REQ_CAMERA) return
        val request = pendingPermission ?: return
        pendingPermission = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            request.grant(arrayOf(PermissionRequest.RESOURCE_VIDEO_CAPTURE))
        } else {
            request.deny()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQ_CHOOSER) return
        val uri = if (resultCode == RESULT_OK) data?.data else null
        pendingChooser?.onReceiveValue(if (uri != null) arrayOf(uri) else null)
        pendingChooser = null
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        moveTaskToBack(true)   // keep the session (and any recording) alive
    }

    override fun onDestroy() {
        web.destroy()
        super.onDestroy()
    }

    /** Methods callable from the page as window.AndroidHost. They run on WebView's bridge thread. */
    inner class Host {
        private inner class Open(val temp: File, val raf: RandomAccessFile, val name: String, val mime: String, val sub: String)

        private val files = ConcurrentHashMap<Int, Open>()
        private val nextId = AtomicInteger(1)

        private fun safe(s: String) = s.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").take(120)

        @JavascriptInterface
        fun args(): String {
            val o = JSONObject()
            if (intent.getBooleanExtra("selftest", false)) o.put("selftest", true)
            if (intent.getBooleanExtra("camera", false)) o.put("camera", true)
            intent.getStringExtra("open")?.let { o.put("open", it) }
            return o.toString()
        }

        @JavascriptInterface
        fun openFile(name: String, mime: String, subfolder: String): Int = try {
            val id = nextId.getAndIncrement()
            val temp = File.createTempFile("capture", ".part", cacheDir)
            files[id] = Open(temp, RandomAccessFile(temp, "rw"), safe(name), mime.ifEmpty { "application/octet-stream" }, safe(subfolder))
            id
        } catch (e: Exception) {
            Log.e(TAG, "openFile failed", e); 0
        }

        @JavascriptInterface
        fun writeAt(id: Int, position: String, base64: String): Boolean {
            val f = files[id] ?: return false
            return try {
                val bytes = Base64.decode(base64, Base64.DEFAULT)
                synchronized(f) { f.raf.seek(position.toLong()); f.raf.write(bytes) }
                true
            } catch (e: Exception) {
                Log.e(TAG, "writeAt failed", e); false
            }
        }

        /** Moves the finished file into the shared media collections. Returns a label such as "Pictures/mScope/x.png". */
        @JavascriptInterface
        fun closeFile(id: Int, discard: Boolean): String? {
            val f = files.remove(id) ?: return null
            try {
                f.raf.close()
                if (discard) return null
                val (collection, root) = when {
                    f.mime.startsWith("image/") -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI to "Pictures"
                    f.mime.startsWith("video/") -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI to "Movies"
                    else -> MediaStore.Downloads.EXTERNAL_CONTENT_URI to "Download"
                }
                val dir = root + "/mScope" + if (f.sub.isNotEmpty()) "/${f.sub}" else ""
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, f.name)
                    put(MediaStore.MediaColumns.MIME_TYPE, f.mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, dir)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val uri = contentResolver.insert(collection, values) ?: return null
                contentResolver.openOutputStream(uri)?.use { out -> f.temp.inputStream().use { it.copyTo(out) } }
                contentResolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
                return "$dir/${f.name}"
            } catch (e: Exception) {
                Log.e(TAG, "closeFile failed", e)
                return null
            } finally {
                f.temp.delete()
            }
        }

        @JavascriptInterface
        fun folderLabel(): String = "Pictures/mScope and Movies/mScope (measurements: Download/mScope)"

        @JavascriptInterface
        fun openFolder() {
            runOnUiThread {
                try {
                    startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "image/*"))
                } catch (e: Exception) {
                    Log.w(TAG, "No gallery app to open", e)
                }
            }
        }

        @JavascriptInterface
        fun log(message: String) { Log.i(TAG, message) }

        @JavascriptInterface
        fun quit(code: Int) {
            Log.i(TAG, "QUIT code=$code")
            runOnUiThread { finishAndRemoveTask() }
        }
    }
}
