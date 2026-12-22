package com.example.esp32_audio_app

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.KeyEvent
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream

class MainActivity : AudioServiceActivity() {
    private val logTag = "HydrosEJS"
    private val channelName = "esp32_audio_app/js_engine"
    private val wifiChannelName = "esp32_audio_app/wifi"
    private val volumeChannelName = "esp32_audio_app/volume_keys"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val bridgeChunkChars = 131072
    private var boundWifiCallback: ConnectivityManager.NetworkCallback? = null
    private var volumeChannel: MethodChannel? = null
    private var interceptVolumeKeys: Boolean = false

    private var webView: WebView? = null
    private var poTokenWebView: WebView? = null
    private var pageReady = false
    private var pendingInitJsAfterLoad: Boolean = false
    private var pendingResult: MethodChannel.Result? = null

    private var libJsData: String = ""
    private var coreJsData: String = ""
    private var playerUrlData: String = ""
    private var playerJsChunks: List<String> = emptyList()
    private var requestsJsonData: String = "[]"
    private var previewPlayer: MediaPlayer? = null

    private fun stopPreviewPlayer() {
        try {
            previewPlayer?.stop()
        } catch (_: Exception) {
        }
        try {
            previewPlayer?.release()
        } catch (_: Exception) {
        }
        previewPlayer = null
    }

    private inner class EjsBridge {
        @JavascriptInterface
        fun getLibJs(): String = libJsData

        @JavascriptInterface
        fun getCoreJs(): String = coreJsData

        @JavascriptInterface
        fun getPlayerUrl(): String = playerUrlData

        @JavascriptInterface
        fun getPlayerJsChunkCount(): Int = playerJsChunks.size

        @JavascriptInterface
        fun getPlayerJsChunk(index: Int): String = playerJsChunks.getOrElse(index) { "" }

        @JavascriptInterface
        fun getRequestsJson(): String = requestsJsonData

        @JavascriptInterface
        fun onInitDone() {
            mainHandler.post {
                Log.d(logTag, "initEjs completed")
                val res = pendingResult
                pendingResult = null
                res?.success(true)
            }
        }

        @JavascriptInterface
        fun onSolveResult(json: String) {
            mainHandler.post {
                Log.d(logTag, "solveEjs completed (${json.length} chars)")
                val res = pendingResult
                pendingResult = null
                res?.success(json)
            }
        }

        @JavascriptInterface
        fun onError(msg: String) {
            mainHandler.post {
                Log.e(logTag, "JS error: $msg")
                val res = pendingResult
                pendingResult = null
                res?.error("EJS_ERROR", msg, null)
            }
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun ensureWebView(): WebView {
        webView?.let { return it }
        val wv = WebView(applicationContext)
        wv.settings.javaScriptEnabled = true
        wv.settings.domStorageEnabled = false
        wv.addJavascriptInterface(EjsBridge(), "EjsBridge")
        wv.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean = true

            @Deprecated("Deprecated in Java")
            override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean = true

            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest?,
            ): WebResourceResponse {
                return WebResourceResponse(
                    "text/plain",
                    "utf-8",
                    ByteArrayInputStream(ByteArray(0)),
                )
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                pageReady = true
                if (pendingInitJsAfterLoad) {
                    pendingInitJsAfterLoad = false
                    runInitScript(wv)
                }
            }
        }
        webView = wv
        wv.loadDataWithBaseURL(
            "https://www.youtube.com/watch?v=yt-dlp-wins",
            "<!doctype html><html><head></head><body></body></html>",
            "text/html",
            "utf-8",
            null,
        )
        return wv
    }

    private fun runInitScript(wv: WebView) {
        val script = """
            (function() {
              try {
                window._runSandboxed = function(code, resultObj) {
                  var g = {
                    URL: URL,
                    URLSearchParams: URLSearchParams,
                    TextEncoder: TextEncoder,
                    TextDecoder: TextDecoder,
                    structuredClone: typeof structuredClone === 'function' ? structuredClone : undefined,
                    console: console,
                    atob: atob.bind(window),
                    btoa: btoa.bind(window),
                    Uint8Array: Uint8Array,
                    Int32Array: Int32Array,
                    ArrayBuffer: ArrayBuffer,
                    DataView: DataView,
                    Math: Math,
                    Date: Date,
                    JSON: JSON,
                    Object: Object,
                    Array: Array,
                    String: String,
                    Number: Number,
                    Boolean: Boolean,
                    RegExp: RegExp,
                    Error: Error,
                    TypeError: TypeError,
                    RangeError: RangeError,
                    Map: Map,
                    Set: Set,
                    WeakMap: WeakMap,
                    Promise: Promise,
                    Symbol: Symbol,
                    Proxy: Proxy,
                    Reflect: Reflect,
                    parseInt: parseInt,
                    parseFloat: parseFloat,
                    isNaN: isNaN,
                    isFinite: isFinite,
                    encodeURIComponent: encodeURIComponent,
                    decodeURIComponent: decodeURIComponent,
                    encodeURI: encodeURI,
                    decodeURI: decodeURI
                  };
                  g.globalThis = g;
                  g.window = g;
                  g.self = g;
                  Function(
                    '_result', 'globalThis', 'window', 'self', 'location', 'document', 'navigator', 'XMLHttpRequest',
                    'with (globalThis) {\n' + code + '\n}'
                  ).call(g, resultObj, g, g, g, undefined, undefined, undefined, undefined);
                  return resultObj;
                };
                (0, eval)(EjsBridge.getLibJs());
                var _mods = (typeof lib !== 'undefined' && lib.lib)
                  ? lib.lib
                  : (typeof lib !== 'undefined' ? lib : {});
                window.require = function(name) {
                  if (_mods[name]) return _mods[name];
                  throw new Error('missing ' + name);
                };
                Object.assign(globalThis, _mods);
                var coreCode = EjsBridge.getCoreJs();
                var patchedCore = coreCode.replace(
                  'return Function("_result",e)(r),r',
                  'return window._runSandboxed(e, r)'
                );
                if (patchedCore === coreCode) {
                  throw new Error('core patch target not found');
                }
                (0, eval)(patchedCore);
                window._ejsFn = (typeof jsc === 'function') ? jsc : jsc.default;
                if (typeof window._ejsFn !== 'function') {
                  throw new Error('jsc entry point not found');
                }
                window._ejsPlayerCache = {};
                EjsBridge.onInitDone();
              } catch (e) {
                EjsBridge.onError(String(e && e.stack ? e.stack : e));
              }
            })();
        """.trimIndent()
        wv.evaluateJavascript(script, null)
    }

    private fun runSolveScript(wv: WebView) {
        val script = """
            (function() {
              try {
                if (typeof window._ejsFn !== 'function') {
                  EjsBridge.onError('NOT_INITIALIZED');
                  return;
                }
                var u = EjsBridge.getPlayerUrl();
                var reqs = JSON.parse(EjsBridge.getRequestsJson());
                var cnt = EjsBridge.getPlayerJsChunkCount();
                if (cnt > 0) {
                  var parts = [];
                  for (var i = 0; i < cnt; i++) {
                    parts.push(EjsBridge.getPlayerJsChunk(i));
                  }
                  window._ejsPlayerCache[u] = parts.join('');
                }
                var pjs = window._ejsPlayerCache && window._ejsPlayerCache[u];
                if (!pjs) {
                  EjsBridge.onError('NEED_PLAYER_JS');
                  return;
                }
                var res = window._ejsFn({
                  type: 'player',
                  player: pjs,
                  requests: reqs,
                  output_preprocessed: false
                });
                EjsBridge.onSolveResult(JSON.stringify(res));
              } catch (e) {
                EjsBridge.onError(String(e && e.stack ? e.stack : e));
              }
            })();
        """.trimIndent()
        wv.evaluateJavascript(script, null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        volumeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, volumeChannelName).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setIntercept" -> {
                        interceptVolumeKeys = call.argument<Boolean>("enabled") ?: false
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, wifiChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connectToAp" -> {
                        val ssid = call.argument<String>("ssid")?.trim().orEmpty()
                        val password = call.argument<String>("password").orEmpty()
                        if (ssid.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        connectToSpeakerAp(ssid, password, result)
                    }

                    "disconnectFromAp" -> {
                        disconnectFromSpeakerAp()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initEjs" -> {
                        if (pendingResult != null) {
                            result.error("BUSY", "JS engine is busy", null)
                            return@setMethodCallHandler
                        }
                        libJsData = call.argument<String>("libJs") ?: ""
                        coreJsData = call.argument<String>("coreJs") ?: ""
                        Log.d(logTag, "initEjs called (lib=${libJsData.length}, core=${coreJsData.length})")
                        pendingResult = result
                        val wv = ensureWebView()
                        if (pageReady) {
                            runInitScript(wv)
                        } else {
                            pendingInitJsAfterLoad = true
                        }
                    }

                    "solveEjs" -> {
                        if (pendingResult != null) {
                            result.error("BUSY", "JS engine is busy", null)
                            return@setMethodCallHandler
                        }
                        val wv = webView
                        if (wv == null || !pageReady) {
                            result.error("NOT_READY", "EJS WebView not initialized", null)
                            return@setMethodCallHandler
                        }
                        playerUrlData = call.argument<String>("playerUrl") ?: ""
                        val fullPlayerJs = call.argument<String>("playerJs") ?: ""
                        playerJsChunks = if (fullPlayerJs.isEmpty()) {
                            emptyList()
                        } else {
                            fullPlayerJs.chunked(bridgeChunkChars)
                        }
                        requestsJsonData = call.argument<String>("requestsJson") ?: "[]"
                        Log.d(logTag, "solveEjs called (chunks=${playerJsChunks.size}, url=$playerUrlData)")
                        pendingResult = result
                        runSolveScript(wv)
                    }

                    "getPoToken" -> {
                        val videoId = call.argument<String>("videoId") ?: ""
                        if (videoId.isEmpty()) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        extractPoTokenFromWebView(videoId, result)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "esp32_audio_app/radio_preview")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) {
                            result.error("BAD_URL", "URL trống", null)
                            return@setMethodCallHandler
                        }
                        stopPreviewPlayer()
                        var replied = false
                        try {
                            val mp = MediaPlayer().apply {
                                setAudioAttributes(
                                    AudioAttributes.Builder()
                                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                                        .setUsage(AudioAttributes.USAGE_MEDIA)
                                        .build()
                                )
                                setDataSource(url)
                                setOnPreparedListener { player ->
                                    player.start()
                                    if (!replied) {
                                        replied = true
                                        result.success(true)
                                    }
                                }
                                setOnErrorListener { _, what, extra ->
                                    stopPreviewPlayer()
                                    if (!replied) {
                                        replied = true
                                        result.error("PLAY_ERR", "Không phát được kênh ($what/$extra)", null)
                                    }
                                    true
                                }
                                prepareAsync()
                            }
                            previewPlayer = mp
                        } catch (e: Exception) {
                            stopPreviewPlayer()
                            if (!replied) {
                                replied = true
                                result.error("PLAY_ERR", e.message ?: "Lỗi phát thử", null)
                            }
                        }
                    }

                    "stop" -> {
                        stopPreviewPlayer()
                        result.success(true)
                    }

                    "getPoToken" -> {
                        val videoId = call.argument<String>("videoId") ?: ""
                        if (videoId.isEmpty()) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        extractPoTokenFromWebView(videoId, result)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun extractPoTokenFromWebView(videoId: String, result: MethodChannel.Result) {
        poTokenWebView?.destroy()
        poTokenWebView = null

        var done = false
        lateinit var wv: WebView
        var webUa = ""

        fun finishWith(pot: String?) {
            if (done) return
            done = true
            mainHandler.post {
                wv.stopLoading()
                wv.destroy()
                if (poTokenWebView === wv) poTokenWebView = null
                if (!pot.isNullOrEmpty()) {
                    Log.d(logTag, "Captured PO Token (len=${pot.length})")
                    result.success(mapOf("pot" to pot, "ua" to webUa))
                } else {
                    result.success(null)
                }
            }
        }

        val timeoutRunnable = Runnable {
            Log.d(logTag, "PO Token WebView timed out")
            finishWith(null)
        }

        val hookJs = """
            (function() {
              try {
                if (!window.__potHooked) {
                  window.__potHooked = true;
                  var checkBody = function(b) {
                    if (typeof b === 'string' && b.indexOf('poToken') >= 0) {
                      var m = b.match(/"poToken"\s*:\s*"([^"]+)"/);
                      if (m && m[1]) PoTokenBridge.onPoToken(m[1]);
                    }
                  };
                  var origFetch = window.fetch;
                  if (origFetch) {
                    window.fetch = function(input, init) {
                      try { checkBody(init && init.body); } catch (e) {}
                      return origFetch.apply(this, arguments);
                    };
                  }
                  var origSend = XMLHttpRequest.prototype.send;
                  XMLHttpRequest.prototype.send = function(body) {
                    try { checkBody(body); } catch (e) {}
                    return origSend.apply(this, arguments);
                  };
                }
                var v = document.querySelector('video');
                if (v) { v.muted = true; v.play().catch(function(){}); }
              } catch (e) {}
            })();
        """.trimIndent()

        val bridge = object {
            @JavascriptInterface
            fun onPoToken(pot: String?) {
                if (!pot.isNullOrEmpty()) {
                    mainHandler.removeCallbacks(timeoutRunnable)
                    finishWith(pot)
                }
            }
        }

        wv = WebView(applicationContext).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            webUa = settings.userAgentString ?: ""
            addJavascriptInterface(bridge, "PoTokenBridge")
            webViewClient = object : WebViewClient() {
                override fun onPageStarted(view: WebView?, url: String?, favicon: android.graphics.Bitmap?) {
                    super.onPageStarted(view, url, favicon)
                    view?.evaluateJavascript(hookJs, null)
                }

                override fun shouldInterceptRequest(
                    view: WebView?,
                    request: WebResourceRequest?
                ): WebResourceResponse? {
                    val url = request?.url ?: return null
                    val host = url.host ?: ""
                    if (!done && host.contains("googlevideo.com") && url.path == "/videoplayback") {
                        val pot = url.getQueryParameter("pot")
                        if (!pot.isNullOrEmpty()) {
                            mainHandler.removeCallbacks(timeoutRunnable)
                            finishWith(pot)
                        }
                    }
                    return null
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    super.onPageFinished(view, url)
                    if (!done) view?.evaluateJavascript(hookJs, null)
                }
            }
        }
        poTokenWebView = wv
        mainHandler.postDelayed(timeoutRunnable, 12000)
        wv.loadUrl("https://m.youtube.com/watch?v=$videoId")
    }

    private fun disconnectFromSpeakerAp() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        try {
            cm.bindProcessToNetwork(null)
        } catch (_: Exception) {
        }
        val cb = boundWifiCallback
        boundWifiCallback = null
        if (cb != null) {
            try {
                cm.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
    }

    private fun connectToSpeakerAp(
        ssid: String,
        password: String,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(false)
            return
        }
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        if (cm == null) {
            result.success(false)
            return
        }
        disconnectFromSpeakerAp()
        val specBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
        if (password.isNotEmpty()) {
            specBuilder.setWpa2Passphrase(password)
        }
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specBuilder.build())
            .build()

        var done = false
        val timeoutRunnable = Runnable {
            if (!done) {
                done = true
                disconnectFromSpeakerAp()
                result.success(false)
            }
        }

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                mainHandler.post {
                    mainHandler.removeCallbacks(timeoutRunnable)
                    try {
                        cm.bindProcessToNetwork(network)
                    } catch (_: Exception) {
                    }
                    if (!done) {
                        done = true
                        result.success(true)
                    }
                }
            }

            override fun onUnavailable() {
                mainHandler.post {
                    mainHandler.removeCallbacks(timeoutRunnable)
                    disconnectFromSpeakerAp()
                    if (!done) {
                        done = true
                        result.success(false)
                    }
                }
            }

            override fun onLost(network: Network) {
                mainHandler.post {
                    try {
                        cm.bindProcessToNetwork(null)
                    } catch (_: Exception) {
                    }
                }
            }
        }

        boundWifiCallback = callback
        try {
            cm.requestNetwork(request, callback)
            mainHandler.postDelayed(timeoutRunnable, 30000)
        } catch (e: Exception) {
            Log.w(logTag, "connectToSpeakerAp failed: ${e.message}")
            mainHandler.removeCallbacks(timeoutRunnable)
            disconnectFromSpeakerAp()
            if (!done) {
                done = true
                result.success(false)
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (interceptVolumeKeys) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_VOLUME_UP -> {
                    if (event.action == KeyEvent.ACTION_DOWN) {
                        volumeChannel?.invokeMethod("volumeKey", 5)
                    }
                    return true
                }

                KeyEvent.KEYCODE_VOLUME_DOWN -> {
                    if (event.action == KeyEvent.ACTION_DOWN) {
                        volumeChannel?.invokeMethod("volumeKey", -5)
                    }
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        disconnectFromSpeakerAp()
        stopPreviewPlayer()
        pendingResult = null
        poTokenWebView?.destroy()
        poTokenWebView = null
        webView?.destroy()
        webView = null
        super.onDestroy()
    }
}
