package com.zulip.flutter

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioManager
import android.os.Bundle
import android.view.WindowManager
import android.webkit.*
import android.widget.Toast
import org.json.JSONObject
import java.util.concurrent.Executors

class NvCallActivity : Activity() {
    private var web: WebView? = null
    private lateinit var client: NvSession
    private lateinit var initial: JSONObject
    private val worker = Executors.newSingleThreadExecutor()
    private var requested = false
    private val audio by lazy { getSystemService(AudioManager::class.java) }
    private var previousMode = AudioManager.MODE_NORMAL
    private var previousSpeaker = false
    private var audioSet = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        client = NivaskyService.session ?: return finish()
        initial = JSONObject(intent.getStringExtra("call") ?: return finish())
        if (initial.optString("op") == "answer") {
            if (initial.optString("id") != NivaskyService.ringing) return finish()
            NivaskyService.answering = initial.optString("id")
            NivaskyService.dismiss(this)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val permissions = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (initial.getBoolean("video")) permissions.add(Manifest.permission.CAMERA)
        if (permissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) showCall()
        else requestPermissions(permissions.toTypedArray(), 80)
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code,names,results)
        if (code != 80) return
        if (results.isNotEmpty() && results.all { it == PackageManager.PERMISSION_GRANTED }) showCall()
        else {
            Toast.makeText(this,"Allow microphone and camera access in Settings to call.", Toast.LENGTH_LONG).show()
            if (initial.has("id")) worker.execute { runCatching { client.post(initial.put("op","decline")) } }
            finish()
        }
    }

    @Suppress("DEPRECATION", "SetJavaScriptEnabled")
    private fun showCall() {
        if (requested) return
        requested = true
        previousMode = audio.mode
        previousSpeaker = audio.isSpeakerphoneOn
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        audio.isSpeakerphoneOn = initial.getBoolean("video")
        audioSet = true
        val view = WebView(this)
        web = view
        setContentView(view)
        view.settings.apply {
            javaScriptEnabled = true
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
            blockNetworkLoads = true
        }
        view.webViewClient = object: WebViewClient() {
            override fun shouldOverrideUrlLoading(view:WebView, request:WebResourceRequest) = true
        }
        view.webChromeClient = object: WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) {
                if (request.origin.host == "appassets.androidplatform.net" &&
                    request.resources.all { it == PermissionRequest.RESOURCE_AUDIO_CAPTURE ||
                    (initial.getBoolean("video") && it == PermissionRequest.RESOURCE_VIDEO_CAPTURE) }) {
                    request.grant(request.resources)
                } else request.deny()
            }
        }
        view.addJavascriptInterface(object {
            @JavascriptInterface fun initial(): String = this@NvCallActivity.initial.toString()
            @JavascriptInterface fun close() { runOnUiThread { finish() } }
            @JavascriptInterface fun request(i:Int, raw:String) {
                if (worker.isShutdown) return
                worker.execute {
                    val reply = try {
                        check(NivaskyService.session === client)
                        val body = JSONObject(raw)
                        check(body.getString("op") in setOf("start","answer","decline","signal","poll","leave"))
                        client.post(body)
                    } catch (_: Exception) {
                        JSONObject().put("result","error").put("msg","Could not reach NIVASKY")
                    }
                    runOnUiThread { web?.evaluateJavascript("window.nvReply($i,$reply)",null) }
                }
            }
        }, "NivaskyHost")
        val source = assets.open("nivasky_rtc.js").bufferedReader().use { it.readText() }
        val html = """<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
            <body style="margin:0;background:#0b272b"><script>$source</script></body>"""
        view.loadDataWithBaseURL("https://appassets.androidplatform.net/",html,"text/html","UTF-8",null)
    }

    @Deprecated("Legacy Android back handler")
    override fun onBackPressed() {
        web?.evaluateJavascript("window.nvHangup?.()",null)
        window.decorView.postDelayed({ finish() }, 400)
    }

    @Suppress("DEPRECATION")
    override fun onDestroy() {
        web?.destroy()
        web = null
        worker.shutdown()
        if (audioSet) {
            audio.isSpeakerphoneOn = previousSpeaker
            audio.mode = previousMode
        }
        super.onDestroy()
    }
}
