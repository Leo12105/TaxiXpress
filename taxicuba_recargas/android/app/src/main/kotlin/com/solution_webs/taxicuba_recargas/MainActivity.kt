package com.solution_webs.taxicuba_recargas

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CANAL = "cu.taxicuba/recargas"
    private val REQ = 7200

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pedirSms()
        pedirNotif()
    }

    private fun pedirNotif() {
        if (Build.VERSION.SDK_INT >= 33) {
            if (ContextCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS")
                != PackageManager.PERMISSION_GRANTED) {
                ActivityCompat.requestPermissions(this, arrayOf("android.permission.POST_NOTIFICATIONS"), 7201)
            }
        }
    }

    private fun pedirSms() {
        val faltan = ArrayList<String>()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECEIVE_SMS)
            != PackageManager.PERMISSION_GRANTED) faltan.add(Manifest.permission.RECEIVE_SMS)
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED) faltan.add(Manifest.permission.READ_SMS)
        if (faltan.isNotEmpty()) ActivityCompat.requestPermissions(this, faltan.toTypedArray(), REQ)
    }

    private fun pedirBateria() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            if (pm.isIgnoringBatteryOptimizations(packageName)) return
            val sp = getSharedPreferences(ReceptorSms.PREFS, Context.MODE_PRIVATE)
            if (sp.getBoolean("bateria_pedida", false)) return
            sp.edit().putBoolean("bateria_pedida", true).apply()
            val i = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
            i.data = android.net.Uri.parse("package:$packageName")
            startActivity(i)
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
            .setMethodCallHandler { llamada, res ->
                val sp = getSharedPreferences(ReceptorSms.PREFS, Context.MODE_PRIVATE)
                when (llamada.method) {
                    "permiso" -> {
                        val ok = ContextCompat.checkSelfPermission(this, Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED
                        if (!ok) pedirSms()
                        res.success(ok)
                    }
                    "guardarClave" -> {
                        sp.edit().putString("key", llamada.argument<String>("clave") ?: "").apply()
                        res.success(true)
                    }
                    "activar" -> {
                        sp.edit().putBoolean("on", true).apply()
                        pedirBateria()
                        val i = Intent(this, ServicioRecargas::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                        res.success(true)
                    }
                    "desactivar" -> {
                        sp.edit().putBoolean("on", false).apply()
                        stopService(Intent(this, ServicioRecargas::class.java))
                        res.success(true)
                    }
                    "ponerUltimo" -> {
                        sp.edit().putString("ultimo", llamada.argument<String>("texto") ?: "").apply()
                        res.success(true)
                    }
                    "estado" -> res.success(mapOf(
                        "on" to sp.getBoolean("on", false),
                        "key" to (sp.getString("key", "") ?: ""),
                        "aprobadas" to sp.getInt("aprobadas", 0),
                        "rechazadas" to sp.getInt("rechazadas", 0),
                        "ultimo" to (sp.getString("ultimo", "") ?: "")
                    ))
                    else -> res.notImplemented()
                }
            }
    }
}
