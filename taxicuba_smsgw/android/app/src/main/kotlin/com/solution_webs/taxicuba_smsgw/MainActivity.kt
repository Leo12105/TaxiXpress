package com.solution_webs.taxicuba_smsgw

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.telephony.SmsManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val CANAL = "cu.taxicuba/sms"
    private val REQ_SMS = 7100

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pedirPermisoSms()
        pedirPermisoNotif()
        pedirBateria()
    }

    // Permiso de notificaciones (para que salga la notificación del servicio).
    private fun pedirPermisoNotif() {
        if (Build.VERSION.SDK_INT >= 33) {
            if (ContextCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS")
                != PackageManager.PERMISSION_GRANTED) {
                ActivityCompat.requestPermissions(this, arrayOf("android.permission.POST_NOTIFICATIONS"), 7101)
            }
        }
    }

    // Pide el permiso de enviar SMS (necesario para la pasarela).
    private fun pedirPermisoSms() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS)
            != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.SEND_SMS), REQ_SMS)
        }
    }

    // Pide no optimizar la batería (para que Android no mate la pasarela).
    private fun pedirBateria() {
        try {
            val sp = getSharedPreferences(ServicioGw.PREFS, MODE_PRIVATE)
            if (sp.getBoolean("bateria_pedida", false)) return
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            if (pm.isIgnoringBatteryOptimizations(packageName)) return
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
                when (llamada.method) {
                    "permiso" -> {
                        val ok = ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED
                        if (!ok) pedirPermisoSms()
                        res.success(ok)
                    }
                    "iniciar" -> {
                        val clave = llamada.argument<String>("clave") ?: ""
                        getSharedPreferences(ServicioGw.PREFS, MODE_PRIVATE).edit()
                            .putString("key", clave).putBoolean("on", true).apply()
                        val i = Intent(this, ServicioGw::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                        res.success(true)
                    }
                    "detener" -> {
                        getSharedPreferences(ServicioGw.PREFS, MODE_PRIVATE).edit()
                            .putBoolean("on", false).apply()
                        stopService(Intent(this, ServicioGw::class.java))
                        res.success(true)
                    }
                    "estado" -> {
                        val sp = getSharedPreferences(ServicioGw.PREFS, MODE_PRIVATE)
                        res.success(mapOf(
                            "on" to sp.getBoolean("on", false),
                            "key" to (sp.getString("key", "") ?: ""),
                            "enviados" to sp.getInt("enviados", 0),
                            "fallidos" to sp.getInt("fallidos", 0),
                            "estado" to (sp.getString("estado", "") ?: "")
                        ))
                    }
                    "enviar" -> {
                        val telefono = llamada.argument<String>("telefono") ?: ""
                        val texto = llamada.argument<String>("texto") ?: ""
                        try {
                            val sms = SmsManager.getDefault()
                            val partes = sms.divideMessage(texto)
                            if (partes.size > 1) {
                                sms.sendMultipartTextMessage(telefono, null, partes, null, null)
                            } else {
                                sms.sendTextMessage(telefono, null, texto, null, null)
                            }
                            res.success(true)
                        } catch (e: Exception) {
                            res.error("sms", e.message, null)
                        }
                    }
                    else -> res.notImplemented()
                }
            }
    }
}
