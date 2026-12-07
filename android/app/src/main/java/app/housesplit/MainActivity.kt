package app.housesplit

import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Bundle
import android.util.Base64
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.webkit.WebViewAssetLoader
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.max
import kotlin.math.min

// HouseSplit for Android runs the same screens as the website and the iPhone app (../index.html,
// copied into the app when it is built), shown full-screen in a web view. Native code only adds
// what a web view lacks: the share sheet, saving a backup, the back button, and reading receipts
// from a photo with Google's on-device text recognition (ML Kit, works offline).
class MainActivity : ComponentActivity() {

    private lateinit var web: WebView
    private var photoUri: Uri? = null

    private val takePhoto = registerForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        val uri = photoUri
        if (ok && uri != null) readReceipt(uri) else sendScan(JSONObject().put("error", "cancelled"))
    }
    private val pickPhoto = registerForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) readReceipt(uri) else sendScan(JSONObject().put("error", "cancelled"))
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)

        // Serve the bundled page from a private https address so storage and network calls behave like the website.
        val assets = WebViewAssetLoader.Builder()
            .addPathHandler("/assets/", WebViewAssetLoader.AssetsPathHandler(this))
            .build()

        web = WebView(this).apply {
            setBackgroundColor(0xFF1E1F22.toInt())
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true // keeps you logged in
            settings.allowFileAccess = false
            webChromeClient = WebChromeClient() // shows the page's alert() and confirm() pop-ups
            webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                    assets.shouldInterceptRequest(request.url)
            }
            addJavascriptInterface(Bridge(), "AndroidBridge")
        }
        // The page sits inside a dark container that is padded clear of the status bar, notch / camera cut-out,
        // navigation bar and keyboard (a WebView ignores padding on itself, so the container takes it).
        val root = FrameLayout(this).apply { setBackgroundColor(0xFF1E1F22.toInt()); addView(web) }
        setContentView(root)
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, insets ->
            val safe = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            v.setPadding(safe.left, safe.top, safe.right, safe.bottom)
            WindowInsetsCompat.CONSUMED
        }

        // Back button: close the photo viewer or go back a screen inside the app; leave the app only from a main tab.
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                web.evaluateJavascript(
                    "(function(){var v=document.querySelector('.viewer');if(v){v.remove();return true}" +
                        "if(typeof S!=='undefined'&&S.stack.length){back();return true}return false})()"
                ) { handled -> if (handled != "true") finish() }
            }
        })

        if (savedInstanceState == null) web.loadUrl("https://appassets.androidplatform.net/assets/index.html")
        else web.restoreState(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        web.saveState(outState)
    }

    // window.AndroidBridge.postMessage(JSON) — same messages the iPhone app gets: {share}, {filename, content}, {scan}
    inner class Bridge {
        @JavascriptInterface
        fun postMessage(json: String) {
            val msg = runCatching { JSONObject(json) }.getOrNull() ?: return
            runOnUiThread {
                when {
                    msg.has("share") -> share(msg.getString("share"))
                    msg.has("filename") -> saveBackup(msg.getString("filename"), msg.optString("content"))
                    msg.has("scan") -> if (msg.optString("scan") == "library") openLibrary() else openCamera()
                }
            }
        }
    }

    private fun share(text: String) {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        startActivity(Intent.createChooser(send, "Share"))
    }

    private fun saveBackup(name: String, content: String) {
        val file = File(cacheDir, name.replace(Regex("[^A-Za-z0-9._-]"), "_"))
        file.writeText(content)
        val uri = FileProvider.getUriForFile(this, "app.housesplit.files", file)
        val send = Intent(Intent.ACTION_SEND).setType("application/json")
            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(Intent.createChooser(send, "Save backup"))
    }

    // ---- Receipt scanning ----
    private fun openCamera() {
        val file = File(cacheDir, "receipt.jpg")
        val uri = FileProvider.getUriForFile(this, "app.housesplit.files", file)
        photoUri = uri
        try {
            takePhoto.launch(uri)
        } catch (e: Exception) {
            sendScan(JSONObject().put("error", "No camera app found. Tap Upload to choose a photo instead."))
        }
    }

    private fun openLibrary() {
        pickPhoto.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    }

    private fun readReceipt(uri: Uri) {
        web.evaluateJavascript("window.receiptScanning && receiptScanning()", null)
        val bitmap = try {
            // ImageDecoder turns the photo upright; keep it a sensible size for reading.
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
                val longest = max(info.size.width, info.size.height)
                if (longest > 3000) { val s = 3000.0 / longest; decoder.setTargetSize((info.size.width * s).toInt(), (info.size.height * s).toInt()) }
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } catch (e: Exception) {
            return sendScan(JSONObject().put("error", "Could not open that photo."))
        }
        val preview = previewDataUrl(bitmap)
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            .process(InputImage.fromBitmap(bitmap, 0))
            .addOnSuccessListener { text ->
                // Every line of text and where it sits on the photo (0–1, top-left origin); the page groups them into receipt lines.
                val words = JSONArray()
                val w = bitmap.width.toDouble(); val h = bitmap.height.toDouble()
                for (block in text.textBlocks) for (line in block.lines) {
                    val box = line.boundingBox ?: continue
                    words.put(JSONObject().put("t", line.text).put("x", box.left / w).put("y", box.top / h)
                        .put("w", box.width() / w).put("h", box.height() / h))
                }
                sendScan(JSONObject().put("words", words).put("image", preview))
            }
            .addOnFailureListener {
                sendScan(JSONObject().put("error", "Could not read that photo.").put("image", preview))
            }
    }

    private fun previewDataUrl(bitmap: Bitmap): String {
        val scale = min(1.0, 1400.0 / max(bitmap.width, bitmap.height))
        val small = if (scale < 1) Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt(), (bitmap.height * scale).toInt(), true) else bitmap
        val out = ByteArrayOutputStream()
        small.compress(Bitmap.CompressFormat.JPEG, 70, out)
        return "data:image/jpeg;base64," + Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

    private fun sendScan(result: JSONObject) {
        web.evaluateJavascript("window.receiptScanned && receiptScanned($result)", null)
    }
}
