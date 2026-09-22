package cu.taxicuba.taxicuba_operadores

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Servicio en primer plano: cada 10 seg revisa si hay mensajes de soporte
 * nuevos (choferes) y avisa con una notificacion + pitido aunque la app
 * este cerrada o minimizada.
 */
class ServicioOperador : Service() {

    companion object {
        const val CANAL_NUEVAS = "txx_op_nuevas"
        const val CANAL_ACTIVO = "txx_op_activo"
        const val ID_ACTIVO = 2010
        var activo = false
    }

    private val handler = Handler(Looper.getMainLooper())
    private val exec = Executors.newSingleThreadExecutor()
    private var token: String? = null
    private var base: String? = null
    private val vistos = HashSet<String>()
    private var primera = true

    override fun onCreate() {
        super.onCreate()
        crearCanales()
        startForeground(ID_ACTIVO, notifActivo())
        activo = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.getStringExtra("token")?.let { token = it }
        intent?.getStringExtra("base")?.let { base = it }
        handler.removeCallbacksAndMessages(null)
        handler.postDelayed(poll, 5000)
        return START_STICKY
    }

    private val poll = object : Runnable {
        override fun run() {
            revisar()
            handler.postDelayed(this, 10000)
        }
    }

    private fun revisar() {
        val t = token ?: return
        val b = base ?: return
        exec.execute {
            try {
                val c = URL("$b/operadores/chats").openConnection() as HttpURLConnection
                c.setRequestProperty("Authorization", "Bearer $t")
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val arr = JSONArray(txt)
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        val n = o.optInt("no_leidos", 0)
                        if (n <= 0) continue
                        val id = o.optString("driverId", "")
                        val fecha = o.optLong("fecha", 0)
                        val key = "$id:$fecha"
                        if (primera) {
                            vistos.add(key)
                        } else if (vistos.add(key)) {
                            val nombre = o.optString("nombre", "Chofer").ifEmpty { "Chofer" }
                            val texto = o.optString("ultimo", "").ifEmpty { "Te escribio un mensaje" }
                            notificar(key.hashCode(), "Mensaje de $nombre", texto)
                        }
                    }
                    primera = false
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun notificar(id: Int, titulo: String, texto: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(this, id, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, CANAL_NUEVAS)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setStyle(NotificationCompat.BigTextStyle().bigText(texto))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION))
            .setContentIntent(pi)
            .build()
        nm.notify(id + 5000, n)
    }

    private fun crearCanales() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nuevas = NotificationChannel(CANAL_NUEVAS, "Mensajes de soporte",
                NotificationManager.IMPORTANCE_HIGH)
            nuevas.enableVibration(true)
            val sonido = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val attrs = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .build()
            nuevas.setSound(sonido, attrs)
            nm.createNotificationChannel(nuevas)
            val activo = NotificationChannel(CANAL_ACTIVO, "Servicio activo",
                NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(activo)
        }
    }

    private fun notifActivo(): Notification {
        val intent = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CANAL_ACTIVO)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("TaxiXpress Operadores activo")
            .setContentText("Vigilando mensajes de soporte")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()
    }

    override fun onDestroy() {
        activo = false
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
