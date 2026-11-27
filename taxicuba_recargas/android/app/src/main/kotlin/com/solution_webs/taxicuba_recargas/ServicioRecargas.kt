package com.solution_webs.taxicuba_recargas

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL

/**
 * Servicio en primer plano que mantiene la app "siempre activa" y muestra una
 * notificación fija. Se rearma con un watchdog si Android la mata.
 */
class ServicioRecargas : Service() {

    companion object {
        const val CANAL = "taxi_recargas_activo"
        const val ID = 9201
        const val PREFS = ReceptorSms.PREFS
        const val ACCION_WATCHDOG = "com.solution_webs.taxicuba_recargas.WATCHDOG"
        @Volatile var activo = false
    }

    private val handler = Handler(Looper.getMainLooper())
    private fun prefs() = getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    override fun onCreate() {
        super.onCreate()
        crearCanal()
        try { startForeground(ID, notif()) } catch (_: Exception) {}
        activo = true
        programarWatchdog()
        handler.postDelayed(poll, 15000)
    }

    // Consulta cada 30 s (solo si hay avisos en seguimiento) si ya se acreditaron.
    private val poll = object : Runnable {
        override fun run() {
            revisarEstados()
            revisarBandeja()
            handler.postDelayed(this, 30000)
        }
    }

    // Repasa la bandeja de SMS por si algún aviso de transferencia no se reenvió
    // (se perdió el broadcast o falló la red en ese momento). Reenvía lo que falte.
    private fun revisarBandeja() {
        if (androidx.core.content.ContextCompat.checkSelfPermission(this, android.Manifest.permission.READ_SMS)
            != android.content.pm.PackageManager.PERMISSION_GRANTED) return
        if (EnvioRecarga.clave(this).isEmpty()) return
        Thread {
            try {
                val desde = System.currentTimeMillis() - 6 * 60 * 60 * 1000L
                val cur = contentResolver.query(
                    android.provider.Telephony.Sms.Inbox.CONTENT_URI,
                    arrayOf("address", "body"),
                    "date > ?", arrayOf(desde.toString()), "date DESC"
                )
                cur?.use {
                    while (it.moveToNext()) {
                        val addr = it.getString(0) ?: ""
                        val body = it.getString(1) ?: ""
                        if (!body.contains("transferencia", ignoreCase = true)) continue
                        if (addr.isNotEmpty() && !addr.contains("PAGOxMOVIL", ignoreCase = true)) continue
                        val id = EnvioRecarga.idAviso(body)
                        if (EnvioRecarga.yaEnviado(this, id)) continue
                        val j = EnvioRecarga.enviar(this, body, addr)
                        if (j.length() > 0) EnvioRecarga.marcarEnviado(this, id)
                    }
                }
            } catch (_: Exception) {}
        }.start()
    }

    private fun revisarEstados() {
        val clave = prefs().getString("key", "") ?: ""
        if (clave.isEmpty()) return
        val p = prefs()
        val arr = try { JSONArray(p.getString("siguiendo", "[]")) } catch (_: Exception) { JSONArray() }
        if (arr.length() == 0) return
        Thread {
            try {
                val ids = (0 until arr.length()).joinToString(",") { arr.getJSONObject(it).getInt("id").toString() }
                val url = URL("https://taxixpress.solution-webs.com/api/gateway/recargas-estado?ids=$ids")
                val c = url.openConnection() as HttpURLConnection
                c.setRequestProperty("x-gw-key", clave)
                c.connectTimeout = 12000
                c.readTimeout = 12000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    c.disconnect()
                    val res = JSONArray(txt)
                    val hechos = HashMap<Int, String>()
                    val montos = HashMap<Int, Int>()
                    for (i in 0 until res.length()) {
                        val o = res.getJSONObject(i)
                        val id = o.getInt("id")
                        val est = o.optString("estado", "")
                        val monto = o.optDouble("monto", 0.0).toInt()
                        if (est == "usada" || est == "aprobada") { hechos[id] = "ok"; montos[id] = monto }
                        else if (est == "rechazada" || est == "ignorada" || est == "duplicada") { hechos[id] = "no"; montos[id] = monto }
                    }
                    if (hechos.isEmpty()) return@Thread
                    var aprobadas = p.getInt("aprobadas", 0)
                    var rechazadas = p.getInt("rechazadas", 0)
                    var ultimo = p.getString("ultimo", "") ?: ""
                    for ((id, tipo) in hechos) {
                        val m = montos[id] ?: 0
                        if (tipo == "ok") { aprobadas++; ultimo = "Acreditada: $m CUP" }
                        else { rechazadas++; ultimo = "No acreditada: $m CUP" }
                    }
                    val pendientes = JSONArray()
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        if (!hechos.containsKey(o.getInt("id"))) pendientes.put(o)
                    }
                    p.edit().putString("siguiendo", pendientes.toString())
                        .putInt("aprobadas", aprobadas).putInt("rechazadas", rechazadas)
                        .putString("ultimo", ultimo).apply()
                } else {
                    c.disconnect()
                }
            } catch (_: Exception) {}
        }.start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        programarWatchdog()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        programarWatchdog()
        super.onTaskRemoved(rootIntent)
    }

    private fun crearCanal() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(NotificationChannel(CANAL, "Recargas activas", NotificationManager.IMPORTANCE_LOW))
        }
    }

    private fun notif(): Notification {
        val i = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(this, 0, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CANAL)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("TaxiXpress Recargas activo")
            .setContentText("Esperando SMS de transferencia")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()
    }

    private fun programarWatchdog() {
        if (!prefs().getBoolean("on", false)) return
        try {
            val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val i = Intent(this, ReinicioRecargas::class.java).setAction(ACCION_WATCHDOG)
            val pi = PendingIntent.getBroadcast(this, 0, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val cuando = System.currentTimeMillis() + 15 * 60 * 1000L
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, cuando, pi)
            } else {
                am.set(AlarmManager.RTC_WAKEUP, cuando, pi)
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        activo = false
        programarWatchdog()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
