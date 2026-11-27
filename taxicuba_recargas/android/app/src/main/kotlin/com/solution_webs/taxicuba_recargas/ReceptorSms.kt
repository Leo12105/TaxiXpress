package com.solution_webs.taxicuba_recargas

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Lee los SMS entrantes (avisos de Transfermóvil) y los manda al backend,
 * que aprueba o rechaza la recarga automáticamente. Funciona aunque la app
 * esté cerrada (receptor declarado en el manifiesto).
 */
class ReceptorSms : BroadcastReceiver() {
    companion object {
        const val PREFS = "recargas"
        const val CANAL = "taxi_recargas"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean("on", false) != true) return
        val key = prefs.getString("key", "") ?: ""
        if (key.isEmpty()) return

        val msgs = try {
            android.provider.Telephony.Sms.Intents.getMessagesFromIntent(intent)
        } catch (_: Exception) { null }
        val texto = msgs?.joinToString("") { it.displayMessageBody ?: "" } ?: ""
        if (texto.isEmpty()) return
        val remitente = msgs?.firstOrNull()?.originatingAddress ?: ""

        // Solo avisos de transferencia que vengan del remitente de pagos (PAGOxMOVIL).
        if (!texto.contains("transferencia", ignoreCase = true)) return
        if (remitente.isNotEmpty() && !remitente.contains("PAGOxMOVIL", ignoreCase = true)) return

        val pr = goAsync()
        Thread {
            var ok = false; var dup = false; var recibido = false; var motivo = ""; var tipo = ""; var monto = 0; var idSms = 0
            try {
                val url = URL("https://taxixpress.solution-webs.com/api/recarga-sms")
                val c = url.openConnection() as HttpURLConnection
                c.requestMethod = "POST"
                c.doOutput = true
                c.setRequestProperty("x-gw-key", key)
                c.setRequestProperty("Content-Type", "application/json")
                c.connectTimeout = 12000
                c.readTimeout = 12000
                c.outputStream.use { it.write(JSONObject().put("texto", texto).put("remitente", remitente).toString().toByteArray()) }
                val resp = try { c.inputStream.bufferedReader().use { it.readText() } } catch (_: Exception) { "" }
                c.disconnect()
                val j = try { JSONObject(resp) } catch (_: Exception) { JSONObject() }
                // Si el backend respondió, el aviso quedó registrado: lo marco
                // para que el repaso de la bandeja no lo reenvíe.
                if (j.length() > 0) {
                    try { EnvioRecarga.marcarEnviado(context, EnvioRecarga.idAviso(texto)) } catch (_: Exception) {}
                }
                ok = j.optBoolean("ok", false)
                dup = j.optBoolean("duplicado", false)
                recibido = j.optBoolean("recibido", false)
                motivo = j.optString("motivo", "")
                tipo = j.optString("tipo", "")
                monto = j.optDouble("monto", 0.0).toInt()
                idSms = j.optInt("id", 0)
            } catch (_: Exception) {
                motivo = "sin conexión"
            }
            when {
                recibido -> {
                    if (idSms > 0) agregarSeguimiento(context, idSms, monto)
                    prefs.edit().putInt("recibidas", prefs.getInt("recibidas", 0) + 1)
                        .putString("ultimo", "Aviso recibido: $monto CUP").apply()
                }
                dup -> prefs.edit().putInt("duplicadas", prefs.getInt("duplicadas", 0) + 1)
                    .putString("ultimo", "Duplicada (ya registrada)").apply()
                ok -> prefs.edit().putInt("aprobadas", prefs.getInt("aprobadas", 0) + 1)
                    .putString("ultimo", "Aprobada: $monto CUP ($tipo)").apply()
                else -> prefs.edit().putInt("rechazadas", prefs.getInt("rechazadas", 0) + 1)
                    .putString("ultimo", "No procesada: $motivo").apply()
            }
            try { notificar(context, ok, dup, recibido, tipo, monto, motivo) } catch (_: Exception) {}
            pr.finish()
        }.start()
    }

    // Guarda el aviso para consultar luego si se acreditó.
    private fun agregarSeguimiento(context: Context, id: Int, monto: Int) {
        try {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val arr = try { JSONArray(prefs.getString("siguiendo", "[]")) } catch (_: Exception) { JSONArray() }
            arr.put(JSONObject().put("id", id).put("monto", monto))
            prefs.edit().putString("siguiendo", arr.toString()).apply()
        } catch (_: Exception) {}
    }

    private fun notificar(context: Context, ok: Boolean, dup: Boolean, recibido: Boolean, tipo: String, monto: Int, motivo: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(NotificationChannel(CANAL, "Recargas", NotificationManager.IMPORTANCE_DEFAULT))
        }
        val titulo = when {
            recibido -> "Aviso recibido: $monto CUP"
            dup -> "Recarga duplicada (no se acreditó)"
            ok -> "Recarga aprobada: $monto CUP ($tipo)"
            else -> "Mensaje no procesado"
        }
        val cuerpo = when {
            recibido -> "Se acredita automáticamente cuando llega la solicitud."
            dup -> "Ese Nro. de transacción ya se había registrado."
            ok -> "Se acreditó el saldo automáticamente."
            else -> motivo
        }
        val n = NotificationCompat.Builder(context, CANAL)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(titulo)
            .setContentText(cuerpo)
            .setAutoCancel(true)
            .build()
        nm.notify((System.currentTimeMillis() % 100000).toInt(), n)
    }
}
