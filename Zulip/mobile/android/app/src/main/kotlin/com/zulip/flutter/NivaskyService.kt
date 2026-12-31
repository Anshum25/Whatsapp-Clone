package com.zulip.flutter

import android.app.*
import android.content.*
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.util.Base64
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

// No API key is persisted by this service or passed to a WebView or Intent.
internal class NvSession(val account: Int, root: String, email: String, apiKey: String) {
    private val endpoint = URL(root.trimEnd('/') + "/api/v1/nivasky/calls")
    private val auth = "Basic " + Base64.encodeToString((email + ":" + apiKey).toByteArray(), Base64.NO_WRAP)
    private val device = UUID.randomUUID().toString()
    init {
        require(endpoint.protocol == "https")
    }
    fun post(body: JSONObject): JSONObject {
        val conn = endpoint.openConnection() as HttpURLConnection
        try {
            conn.instanceFollowRedirects = false
            conn.requestMethod = "POST"
            conn.connectTimeout = 4500
            conn.readTimeout = 6500
            conn.doOutput = true
            conn.setRequestProperty("Authorization", auth)
            conn.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
            conn.setRequestProperty("User-Agent","NIVASKY-Android/278")
            val data = "payload=" + URLEncoder.encode(body.put("device",device).toString(),"UTF-8")
            conn.outputStream.use { it.write(data.toByteArray()) }
            val code = conn.responseCode
            if (code == 401 || code == 403) throw SecurityException("Sign in again")
            val result = if (code == 200) conn.inputStream else conn.errorStream
            return JSONObject(result.bufferedReader().use { it.readText() })
        } finally { conn.disconnect() }
    }
}

class NivaskyService : Service() {
    companion object {
        @Volatile internal var session: NvSession? = null
        @Volatile internal var ringing: String? = null
        @Volatile internal var answering: String? = null
        @Volatile internal var running = false
        @Volatile internal var visible = false
        const val CALL = 8052
        private const val STATUS = 8051
        private const val FLAGS = android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        fun dismiss(context: Context) {
            ringing = null
            context.getSystemService(android.app.NotificationManager::class.java).cancel(CALL)
        }
        internal fun logout(context: Context) {
            session = null
            dismiss(context)
            context.stopService(Intent(context, NivaskyService::class.java))
        }
    }
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val manager by lazy { getSystemService(android.app.NotificationManager::class.java) }
    private var last: NvSession? = null
    private var cursor = -1L
    private var failed = false
    private fun home() = android.app.PendingIntent.getActivity(this, 2,
        Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), FLAGS)

    private fun status(text: String): android.app.Notification {
        val stop = android.app.PendingIntent.getService(this, 3,
            Intent(this, NivaskyService::class.java).setAction("stop"), FLAGS)
        return android.app.Notification.Builder(this, "nv-connected")
            .setContentTitle("NIVASKY").setContentText(text)
            .setOngoing(true).setOnlyAlertOnce(true).setContentIntent(home())
            .setSmallIcon(R.drawable.zulip_notification)
            .addAction(android.app.Notification.Action.Builder(null,"Stop",stop).build()).build()
    }

    override fun onCreate() {
        super.onCreate()
        manager.createNotificationChannel(android.app.NotificationChannel("nv-connected", "Background connection", android.app.NotificationManager.IMPORTANCE_LOW))
        manager.createNotificationChannel(android.app.NotificationChannel("nv-chat", "New messages", android.app.NotificationManager.IMPORTANCE_HIGH))
        val calls = android.app.NotificationChannel("nv-ring", "Incoming calls", android.app.NotificationManager.IMPORTANCE_HIGH)
        calls.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
            AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build())
        calls.enableVibration(true)
        manager.createNotificationChannel(calls)
        startForeground(STATUS, status("Listening for messages and calls"))
        running = true
        worker.scheduleWithFixedDelay({ sync() }, 0, 2500, TimeUnit.MILLISECONDS)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            "stop" -> {
                getSharedPreferences("nv", MODE_PRIVATE).edit().putBoolean("listen",false).apply()
                stopSelf()
            }
            "decline" -> {
                val id = intent.getStringExtra("id")
                if (id != null && ringing == id) {
                    dismiss(this)
                    val client = session
                    worker.execute { runCatching { client?.post(JSONObject().put("op","decline").put("id",id)) } }
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun sync() {
        val client = session ?: return
        if (last !== client) {
            cursor = -1
            last = client
            dismiss(this)
        }
        try {
            val response = client.post(JSONObject().put("op","sync").put("after",cursor))
            if (client !== session || !running) return
            check(response.optString("result") == "success")
            if (failed) manager.notify(STATUS, status("Listening for messages and calls"))
            failed = false
            val incoming = response.optJSONObject("incoming")
            if (incoming == null) {
                answering = null
                if (ringing != null) dismiss(this)
            } else if (ringing != incoming.getString("id") && answering != incoming.getString("id")) ring(incoming)
            cursor = response.getLong("cursor")
            val alerts = response.getJSONArray("alerts")
            if (!visible && alerts.length() > 0) {
                val item = alerts.getJSONObject(alerts.length()-1)
                val n = android.app.Notification.Builder(this, "nv-chat")
                    .setSmallIcon(R.drawable.zulip_notification).setContentTitle(item.getString("name"))
                    .setContentText(if (alerts.length()==1) "New message" else "New messages")
                    .setVisibility(android.app.Notification.VISIBILITY_PRIVATE).setCategory(android.app.Notification.CATEGORY_MESSAGE)
                    .setAutoCancel(true).setContentIntent(home()).build()
                manager.notify("nv-unread", 8053, n)
            }
        } catch (_: SecurityException) {
            if (session === client) stopSelf()
        } catch (_: Exception) {
            if (!failed && running) runCatching { manager.notify(STATUS, status("Reconnecting to your server…")) }
            failed = true
        }
    }

    private fun ring(info: JSONObject) {
        val id = info.getString("id")
        val answer = android.app.PendingIntent.getActivity(this, id.hashCode(),
            Intent(this, NvCallActivity::class.java).putExtra("call",info.put("op","answer").toString()), FLAGS)
        val decline = android.app.PendingIntent.getService(this, id.hashCode(),
            Intent(this,NivaskyService::class.java).setAction("decline").putExtra("id",id), FLAGS)
        val name = info.getString("name")
        val kind = if (info.getBoolean("video")) "video" else "voice"
        val n = android.app.Notification.Builder(this,"nv-ring")
            .setSmallIcon(R.drawable.zulip_notification).setContentTitle(name)
            .setContentText("Incoming $kind call " + info.optString("title"))
            .setCategory(android.app.Notification.CATEGORY_CALL).setOngoing(true)
            .setTimeoutAfter(info.getLong("remaining") * 1000L)
            .setVisibility(android.app.Notification.VISIBILITY_PRIVATE)
        if (Build.VERSION.SDK_INT >= 31) {
            val person = android.app.Person.Builder().setName(name).setImportant(true).build()
            n.setStyle(android.app.Notification.CallStyle.forIncomingCall(person,decline,answer)
                .setIsVideo(info.getBoolean("video")))
        } else {
            n.addAction(android.app.Notification.Action.Builder(null,"Decline",decline).build())
                .addAction(android.app.Notification.Action.Builder(null,"Answer",answer).build())
        }
        val notif = n.build()
        notif.flags = notif.flags or android.app.Notification.FLAG_INSISTENT
        manager.notify(CALL,notif)
        ringing = id
    }

    override fun onDestroy() {
        running = false
        worker.shutdownNow()
        dismiss(this)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
