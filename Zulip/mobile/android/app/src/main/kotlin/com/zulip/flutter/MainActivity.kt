package com.zulip.flutter

import android.content.Intent
import android.app.NotificationManager
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import com.zulip.flutter.notifications.NotificationTapEventListener
import com.zulip.flutter.notifications.NotificationTapEventsStreamHandler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
  private var androidIntentEventListener: AndroidIntentEventListener? = null
  private var notificationTapEventListener: NotificationTapEventListener? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)

    androidIntentEventListener = AndroidIntentEventListener()
    AndroidIntentEventsStreamHandler.register(
      flutterEngine.dartExecutor.binaryMessenger, androidIntentEventListener!!
    )
    notificationTapEventListener = NotificationTapEventListener()
    NotificationTapEventsStreamHandler.register(
      flutterEngine.dartExecutor.binaryMessenger, notificationTapEventListener!!
    )

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nivasky/lan").setMethodCallHandler { call, result ->
      val prefs = getSharedPreferences("nv", MODE_PRIVATE)
      val id = call.argument<Int>("account")
      try {
        when (call.method) {
          "logout" -> {
            if (NivaskyService.session?.account == id) NivaskyService.logout(this)
            result.success(null)
          }
          "enable", "resume", "call" -> {
            val enabled = call.argument<Boolean>("enable")
            if (enabled != null) prefs.edit().putBoolean("listen",enabled).apply()
            val listening = prefs.getBoolean("listen",false)
            if (NivaskyService.session?.account != id && (listening || call.method == "call")) {
              NivaskyService.session = NvSession(id!!, call.argument<String>("root")!!,
                call.argument<String>("email")!!, call.argument<String>("key")!!)
            }
            if (listening) {
              val manager = getSystemService(NotificationManager::class.java)
              if (!manager.areNotificationsEnabled()) {
                startActivity(Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                  .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,packageName))
                result.error("permission","Allow NIVASKY notifications, then tap the bell again.",null)
                return@setMethodCallHandler
              }
              startForegroundService(Intent(this,NivaskyService::class.java))
            } else if (enabled == false) NivaskyService.logout(this)
            if (call.method == "call") {
              val payload = JSONObject(call.argument<String>("call")!!)
              startActivity(Intent(this,NvCallActivity::class.java).putExtra("call",payload.toString()))
            }
            result.success(if (prefs.contains("listen")) listening else null)
          }
          else -> result.notImplemented()
        }
      } catch (_: Exception) {
        result.error("unavailable","Could not start LAN calls. Check permissions and the server address.",null)
      }
    }
    maybeHandleIntent(intent)
  }

  override fun onStart() {
    super.onStart()
    NivaskyService.visible = true
    getSystemService(NotificationManager::class.java).cancel("nv-unread",8053)
  }

  override fun onStop() {
    NivaskyService.visible = false
    super.onStop()
  }

  override fun onNewIntent(intent: Intent) {
    if (maybeHandleIntent(intent)) {
      return
    }
    super.onNewIntent(intent)
  }

  /** Returns true just if we did handle the intent. */
  private fun maybeHandleIntent(intent: Intent?): Boolean {
    intent ?: return false
    when (intent.action) {
      // Share-to-Zulip
      Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
        androidIntentEventListener!!.handleSend(this, intent)
        return true
      }

      Intent.ACTION_VIEW -> {
        if (notificationTapEventListener!!.maybeHandleViewIntent(intent)) {
          // Notification tapped
          return true
        }

        // Let Flutter handle other intents, in particular the web-auth intents
        // have ACTION_VIEW, scheme "zulip", and authority "login".
        return false
      }

      // For other intents, let Flutter handle it.
      else -> return false
    }
  }
}
