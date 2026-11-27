package com.solution_webs.taxicuba_recargas

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Envío de avisos de transferencia al backend y control de los ya enviados.
 * Lo usan el receptor de SMS (en vivo) y el servicio (repaso de la bandeja),
 * para que NUNCA se pierda un aviso (aunque falle la red o no llegue el broadcast).
 */
object EnvioRecarga {
    const val PREFS = ReceptorSms.PREFS
    private const val MAX = 300

    fun clave(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("key", "") ?: ""

    /** Nro. de transacción del texto (o null). */
    fun txid(texto: String): String? {
        val m = Regex("transacci[oó]n\\s+([A-Za-z0-9]+)", RegexOption.IGNORE_CASE).find(texto)
        return m?.groupValues?.get(1)?.uppercase()
    }

    /** Identificador único del aviso: el txid, o un hash del texto si no hay. */
    fun idAviso(texto: String): String = txid(texto) ?: ("h" + texto.hashCode().toString(16))

    fun yaEnviado(context: Context, id: String): Boolean {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = try { JSONArray(p.getString("enviados", "[]")) } catch (_: Exception) { JSONArray() }
        for (i in 0 until arr.length()) if (arr.optString(i) == id) return true
        return false
    }

    fun marcarEnviado(context: Context, id: String) {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = try { JSONArray(p.getString("enviados", "[]")) } catch (_: Exception) { JSONArray() }
        arr.put(id)
        val rec = JSONArray()
        val desde = maxOf(0, arr.length() - MAX)
        for (i in desde until arr.length()) rec.put(arr.getString(i))
        p.edit().putString("enviados", rec.toString()).apply()
    }

    /** Manda el texto al backend. Devuelve la respuesta JSON (o {} si falló). */
    fun enviar(context: Context, texto: String, remitente: String): JSONObject {
        val key = clave(context)
        if (key.isEmpty()) return JSONObject()
        return try {
            val url = URL("https://taxixpress.solution-webs.com/api/recarga-sms")
            val c = url.openConnection() as HttpURLConnection
            c.requestMethod = "POST"
            c.doOutput = true
            c.setRequestProperty("x-gw-key", key)
            c.setRequestProperty("Content-Type", "application/json")
            c.connectTimeout = 12000
            c.readTimeout = 12000
            c.outputStream.use {
                it.write(JSONObject().put("texto", texto).put("remitente", remitente).toString().toByteArray())
            }
            val resp = try { c.inputStream.bufferedReader().use { it.readText() } } catch (_: Exception) { "" }
            c.disconnect()
            try { JSONObject(resp) } catch (_: Exception) { JSONObject() }
        } catch (_: Exception) { JSONObject() }
    }
}
