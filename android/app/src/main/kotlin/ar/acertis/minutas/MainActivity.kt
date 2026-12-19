package ar.acertis.minutas

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "minutas/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "snapshot" -> {
                    val path = call.argument<String>("path") ?: filesDir.absolutePath
                    val out = HashMap<String, Any?>()
                    try {
                        out["freeBytes"] = StatFs(path).availableBytes
                    } catch (e: Exception) {
                        out["freeBytes"] = null
                    }
                    val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val mi = ActivityManager.MemoryInfo()
                    am.getMemoryInfo(mi)
                    out["totalRamMb"] = (mi.totalMem / (1024 * 1024)).toInt()
                    out["availRamMb"] = (mi.availMem / (1024 * 1024)).toInt()
                    out["lowRam"] = mi.lowMemory
                    val bi = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                    if (bi != null) {
                        val level = bi.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                        val scale = bi.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
                        out["battery"] = if (level >= 0 && scale > 0) level * 100 / scale else null
                        val status = bi.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                        out["charging"] = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        out["thermal"] = pm.currentThermalStatus
                    }
                    result.success(out)
                }
                else -> result.notImplemented()
            }
        }
    }
}
