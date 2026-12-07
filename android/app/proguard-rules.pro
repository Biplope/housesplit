# The web page calls AndroidBridge.postMessage(...) by name, so keep it.
-keepclassmembers class app.housesplit.MainActivity$Bridge {
    @android.webkit.JavascriptInterface <methods>;
}
