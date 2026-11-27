package com.solution_webs.taxicuba_smsgw

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.telephony.SmsManager
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL

/**
 * Servicio en primer plano que NUNCA se cierra y es el ÚNICO que envía SMS.
 * Verifica el resultado REAL de cada envío (PendingIntent) en vez de asumirlo,
 * y se rearma con un "watchdog" para sobrevivir si Android lo mata.
 */
class ServicioGw : Service() {

    companion object {
        const val CANAL = "taxixpress_smsgw"
        const val ID = 9101
        const val PREFS = "smsgw"
        const val ACCION_WATCHDOG = "com.solution_webs.taxicuba_smsgw.WATCHDOG"
        const val ACCION_ENVIADO = "com.solution_webs.taxicuba_smsgw.SMS_SENT"
        const val ACCION_ENTREGADO = "com.solution_webs.taxicuba_smsgw.SMS_DELIVERED"
        @Volatile var activo = false
    }

    private val handler = Handler(Looper.getMainLooper())
    private val base = "https://taxixpress.solution-webs.com/api"
    // Anti-duplicado: ids que se están enviando ahora y los ya enviados con éxito.
    private val enVuelo = HashSet<Int>()
    private val enviadosOk = HashSet<Int>()
    // Anti-duplicado por contenido: "tel|texto" -> hora del último envío.
    private val recientes = HashMap<String, Long>()
    // Evita que dos revisiones se solapen.
    @Volatile private var revisando = false
    // Cortafuegos: no más de N SMS por minuto (evita cualquier fuga).
    private val marcas = ArrayDeque<Long>()
    private var wakeLock: android.os.PowerManager.WakeLock? = null

    private fun puedoEnviar(): Boolean {
        val ahora = System.currentTimeMillis()
        synchronized(marcas) {
            while (marcas.isNotEmpty() && ahora - marcas.first() > 60_000) marcas.removeFirst()
            if (marcas.size >= 8) return false
            marcas.addLast(ahora)
            return true
        }
    }

    private fun prefs() = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun estado(s: String) { prefs().edit().putString("estado", s).apply() }

    // ---- Resultado REAL del envío (sistema operativo) ----
    private val receptorEnviado = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getIntExtra("id", -1)
            android.util.Log.d("TXSMS", "SMS_SENT id=$id rc=$resultCode")
            if (id < 0) return
            val ok = resultCode == android.app.Activity.RESULT_OK
            synchronized(enVuelo) {
                enVuelo.remove(id)
                if (ok) enviadosOk.add(id)
            }
            if (ok) {
                prefs().edit().putInt("enviados", prefs().getInt("enviados", 0) + 1).apply()
                estado("SMS enviado (al centro de mensajes)")
            } else {
                prefs().edit().putInt("fallidos", prefs().getInt("fallidos", 0) + 1).apply()
                estado("NO enviado: " + codigoError(resultCode))
            }
            reportar(id, ok)
        }
    }

    private val receptorEntregado = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            android.util.Log.d("TXSMS", "SMS_DELIVERED id=${intent.getIntExtra("id", -1)} rc=$resultCode")
            val ok = resultCode == android.app.Activity.RESULT_OK
            estado(if (ok) "Entregado ✔" else "No entregado al destinatario")
        }
    }

    private fun codigoError(rc: Int): String = when (rc) {
        SmsManager.RESULT_ERROR_GENERIC_FAILURE -> "fallo genérico (saldo/red)"
        SmsManager.RESULT_ERROR_RADIO_OFF -> "radio apagada (modo avión)"
        SmsManager.RESULT_ERROR_NULL_PDU -> "PDU nulo"
        SmsManager.RESULT_ERROR_NO_SERVICE -> "sin servicio"
        else -> "error código $rc"
    }

    override fun onCreate() {
        super.onCreate()
        crearCanal()
        try { startForeground(ID, notif()) } catch (_: Exception) {}
        activo = true
        prefs().edit().putBoolean("on", true).apply()
        // Mantén la CPU despierta para responder rápido (el teléfono es la pasarela).
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            wakeLock = pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "smsgw:pasarela")
            wakeLock?.acquire()
        } catch (_: Exception) {}
        registrarReceptores()
        handler.postDelayed(poll, 2500)
        programarWatchdog()
    }

    private fun registrarReceptores() {
        val fEnviado = IntentFilter(ACCION_ENVIADO)
        val fEntregado = IntentFilter(ACCION_ENTREGADO)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receptorEnviado, fEnviado, Context.RECEIVER_EXPORTED)
            registerReceiver(receptorEntregado, fEntregado, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receptorEnviado, fEnviado)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receptorEntregado, fEntregado)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        handler.removeCallbacks(poll)
        handler.postDelayed(poll, 1500)
        programarWatchdog()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        handler.removeCallbacks(poll)
        handler.postDelayed(poll, 1500)
        programarWatchdog()
        super.onTaskRemoved(rootIntent)
    }

    private val poll = object : Runnable {
        override fun run() { revisar() }
    }

    private fun smsManager(): SmsManager =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) getSystemService(SmsManager::class.java)
        else SmsManager.getDefault()

    private fun revisar() {
        val clave = prefs().getString("key", "") ?: ""
        if (clave.isEmpty()) { estado("Falta la clave"); handler.postDelayed(poll, 15000); return }
        // Descartamos sondeos solapados (evita enviar dos veces por concurrencia).
        if (revisando) return
        revisando = true
        Thread {
            // Long-poll: la petición queda abierta hasta 50 s y el servidor
            // responde al instante cuando hay un SMS. Backoff si falla.
            var siguiente = 500L
            try {
                val url = URL("$base/gateway/sms/pendientes?wait=50")
                val c = url.openConnection() as HttpURLConnection
                c.setRequestProperty("x-gw-key", clave)
                c.connectTimeout = 15000
                c.readTimeout = 65000
                val code = c.responseCode
                if (code == 403) { estado("Clave incorrecta"); c.disconnect(); siguiente = 30000 }
                else if (code != 200) { estado("Sin conexión"); c.disconnect(); siguiente = 15000 }
                else {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    c.disconnect()
                    val arr = JSONArray(txt)
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        enviarSms(o.getInt("id"), o.getString("telefono"), o.getString("texto"))
                    }
                    if (arr.length() == 0) {
                        val actual = prefs().getString("estado", "")
                        if (actual.isNullOrEmpty()) estado("Activo · esperando SMS")
                    }
                    siguiente = 400
                }
            } catch (_: Exception) {
                estado("Sin conexión"); siguiente = 15000
            } finally {
                revisando = false
                handler.postDelayed(poll, siguiente)
            }
        }.start()
    }

    private fun enviarSms(id: Int, tel: String, texto: String) {
        // 1) Nunca envía el mismo id dos veces (guarda atómica).
        val repetido = synchronized(enVuelo) {
            if (id in enviadosOk || id in enVuelo) true else { enVuelo.add(id); false }
        }
        if (repetido) { android.util.Log.d("TXSMS", "id=$id ya enviado/en curso"); return }
        // 2) Nunca reenvía el MISMO mensaje (tel+texto) en menos de 90 s.
        val claveMsg = "$tel|$texto"
        synchronized(recientes) {
            val t = recientes[claveMsg]
            if (t != null && System.currentTimeMillis() - t < 90_000) {
                android.util.Log.d("TXSMS", "duplicado reciente, no envío id=$id")
                synchronized(enVuelo) { enVuelo.remove(id) }
                reportar(id, true) // se marca como atendido para que no se reintente
                return
            }
        }
        // Cortafuegos por minuto.
        if (!puedoEnviar()) {
            android.util.Log.d("TXSMS", "límite por minuto alcanzado, espero")
            synchronized(enVuelo) { enVuelo.remove(id) }
            return
        }
        synchronized(recientes) {
            recientes[claveMsg] = System.currentTimeMillis()
            // Limpia entradas viejas (>10 min).
            val ahora = System.currentTimeMillis()
            recientes.entries.removeAll { ahora - it.value > 600_000 }
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val piEnviado = PendingIntent.getBroadcast(this, id,
            Intent(ACCION_ENVIADO).putExtra("id", id).setPackage(packageName), flags)
        val piEntregado = PendingIntent.getBroadcast(this, 100000 + id,
            Intent(ACCION_ENTREGADO).putExtra("id", id).setPackage(packageName), flags)
        try {
            val sm = smsManager()
            val partes = sm.divideMessage(texto)
            if (partes.size > 1) {
                val lista = ArrayList<PendingIntent>()
                for (j in partes.indices) lista.add(piEnviado)
                sm.sendMultipartTextMessage(tel, null, partes, lista, null)
            } else {
                sm.sendTextMessage(tel, null, texto, piEnviado, piEntregado)
            }
            estado("Enviando a $tel...")
        } catch (e: Exception) {
            synchronized(enVuelo) { enVuelo.remove(id) }
            prefs().edit().putInt("fallidos", prefs().getInt("fallidos", 0) + 1).apply()
            estado("Error al enviar: ${e.message}")
            reportar(id, false)
        }
    }

    private fun reportar(id: Int, ok: Boolean) {
        val clave = prefs().getString("key", "") ?: ""
        // IMPORTANTE: en un hilo aparte. El receptor corre en el hilo principal y
        // una llamada de red ahí lanza NetworkOnMainThreadException (se perdía).
        Thread {
            try {
                val url = URL("$base/gateway/sms/resultado")
                val c = url.openConnection() as HttpURLConnection
                c.requestMethod = "POST"
                c.setRequestProperty("x-gw-key", clave)
                c.setRequestProperty("Content-Type", "application/json")
                c.doOutput = true
                c.connectTimeout = 12000
                c.readTimeout = 12000
                val body = "{\"id\":$id,\"ok\":$ok}"
                c.outputStream.use { it.write(body.toByteArray()) }
                val code = c.responseCode
                android.util.Log.d("TXSMS", "reportar id=$id ok=$ok -> $code")
                c.disconnect()
            } catch (e: Exception) {
                android.util.Log.d("TXSMS", "reportar id=$id fallo: ${e.message}")
            }
        }.start()
    }

    private fun crearCanal() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(CANAL, "Pasarela SMS activa", NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(ch)
        }
    }

    private fun notif(): Notification {
        val intent = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CANAL)
            .setSmallIcon(android.R.drawable.ic_dialog_email)
            .setContentTitle("TaxiXpress SMS activo")
            .setContentText("Enviando códigos por tu línea")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()
    }

    private fun programarWatchdog() {
        if (!prefs().getBoolean("on", false)) return
        try {
            val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val i = Intent(this, ReinicioGw::class.java).setAction(ACCION_WATCHDOG)
            val pi = PendingIntent.getBroadcast(this, 0, i,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val cuando = System.currentTimeMillis() + 5 * 60 * 1000L
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, cuando, pi)
            } else {
                am.set(AlarmManager.RTC_WAKEUP, cuando, pi)
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        activo = false
        try { unregisterReceiver(receptorEnviado) } catch (_: Exception) {}
        try { unregisterReceiver(receptorEntregado) } catch (_: Exception) {}
        try { wakeLock?.release() } catch (_: Exception) {}
        wakeLock = null
        programarWatchdog()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
