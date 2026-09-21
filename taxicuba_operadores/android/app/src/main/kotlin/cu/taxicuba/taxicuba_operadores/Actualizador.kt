package cu.taxicuba.taxicuba_operadores

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL

/**
 * Actualización en segundo plano: revisa si hay versión nueva, descarga el APK
 * por detrás y lanza una notificación "Actualización lista". Al tocarla se abre
 * el instalador de Android.
 */
object Actualizador {
    const val CANAL = "txx_admin_actualizacion"
    const val ID_NOTIF = 9201

    private fun esMayor(nueva: String, actual: String): Boolean {
        val a = Regex("\\d+").findAll(nueva).map { it.value.toIntOrNull() ?: 0 }.toList()
        val b = Regex("\\d+").findAll(actual).map { it.value.toIntOrNull() ?: 0 }.toList()
        for (i in 0 until maxOf(a.size, b.size)) {
            val x = a.getOrElse(i) { 0 }
            val y = b.getOrElse(i) { 0 }
            if (x != y) return x > y
        }
        return false
    }

    private fun versionInstalada(ctx: Context): String = try {
        ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName ?: "0"
    } catch (_: Exception) {
        "0"
    }

    private fun sha256(b: ByteArray): String =
        java.security.MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

    private fun firmaDe(ctx: Context, archivo: File): String? = try {
        val flags = android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES
        val info = ctx.packageManager.getPackageArchiveInfo(archivo.absolutePath, flags)
        info?.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()?.let { sha256(it) }
    } catch (_: Exception) { null }

    private fun firmaInstalada(ctx: Context): String? = try {
        val flags = android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES
        val info = ctx.packageManager.getPackageInfo(ctx.packageName, flags)
        info?.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()?.let { sha256(it) }
    } catch (_: Exception) { null }

    /** Revisa, descarga y notifica. Devuelve true si bajó una versión nueva. */
    fun revisar(ctx: Context, base: String, app: String): Boolean {
        return try {
            val c = URL("$base/version/$app").openConnection() as HttpURLConnection
            c.connectTimeout = 8000
            c.readTimeout = 8000
            if (c.responseCode != 200) { c.disconnect(); return false }
            val o = JSONObject(c.inputStream.bufferedReader().use { it.readText() })
            c.disconnect()
            val nueva = o.optString("version", "")
            val url = o.optString("url", "")
            val actual = versionInstalada(ctx)
            if (nueva.isEmpty() || url.isEmpty() || !esMayor(nueva, actual)) return false

            val destino = File(ctx.cacheDir, "actualizacion-$nueva.apk")
            if (!destino.exists() || destino.length() == 0L) {
                val d = URL(url).openConnection() as HttpURLConnection
                d.connectTimeout = 15000
                d.readTimeout = 60000
                d.instanceFollowRedirects = true
                d.connect()
                if (d.responseCode !in 200..299) { d.disconnect(); return false }
                d.inputStream.use { entrada ->
                    FileOutputStream(destino).use { salida -> entrada.copyTo(salida) }
                }
                d.disconnect()
            }
            // El APK debe estar firmado con la misma clave que la app instalada.
            val fDesc = firmaDe(ctx, destino)
            val fInst = firmaInstalada(ctx)
            if (fDesc == null || fInst == null || fDesc != fInst) {
                destino.delete()
                return false
            }
            // Avisa una sola vez por versión (no repetir la notificación).
            val prefs = ctx.getSharedPreferences("taxixpress_actualizacion", Context.MODE_PRIVATE)
            if (prefs.getString("avisada", "") != nueva) {
                notificar(ctx, destino, nueva)
                prefs.edit().putString("avisada", nueva).apply()
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun notificar(ctx: Context, apk: File, version: String) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(CANAL, "Actualizaciones", NotificationManager.IMPORTANCE_HIGH)
            ch.enableVibration(true)
            nm.createNotificationChannel(ch)
        }
        val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".fileprovider", apk)
        val instalar = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val pi = PendingIntent.getActivity(ctx, ID_NOTIF, instalar,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(ctx, CANAL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Actualización lista")
            .setContentText("Toca para instalar la versión $version")
            .setStyle(NotificationCompat.BigTextStyle()
                .bigText("Ya se descargó la versión $version. Toca para instalarla."))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setContentIntent(pi)
            .build()
        nm.notify(ID_NOTIF, n)
    }
}
