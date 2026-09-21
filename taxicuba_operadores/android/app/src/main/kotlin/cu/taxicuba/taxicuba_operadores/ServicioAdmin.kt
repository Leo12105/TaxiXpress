package cu.taxicuba.taxicuba_operadores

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
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Servicio en primer plano: revisa cada 15 seg si hay recargas de saldo
 * pendientes y avisa con una notificación aunque la app esté cerrada.
 */
class ServicioAdmin : Service() {

    companion object {
        const val CANAL_NUEVAS = "txx_admin_nuevas"
        const val CANAL_ACTIVO = "txx_admin_activo"
        const val ID_ACTIVO = 2001
        var activo = false
    }

    private val handler = Handler(Looper.getMainLooper())
    private val exec = Executors.newSingleThreadExecutor()
    private val execAct = Executors.newSingleThreadExecutor()
    private var clave: String? = null
    private var base: String? = null
    private var ultimaRevAct = 0L
    private val vistos = HashSet<String>()
    private var primera = true
    private val vistosChoferes = HashSet<String>()
    private var primeraChofer = true
    private val vistosEmerg = HashSet<String>()
    private var primeraEmerg = true

    override fun onCreate() {
        super.onCreate()
        crearCanales()
        startForeground(ID_ACTIVO, notifActivo())
        activo = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.getStringExtra("clave")?.let { clave = it }
        intent?.getStringExtra("base")?.let { base = it }
        handler.removeCallbacksAndMessages(null)
        handler.postDelayed(poll, 6000)
        return START_STICKY
    }

    private val poll = object : Runnable {
        override fun run() {
            revisar()
            revisarChoferes()
            revisarEmergencias()
            // Actualización en segundo plano (cada 10 min)
            val ahora = System.currentTimeMillis()
            val b = base
            if (b != null && ahora - ultimaRevAct > 10 * 60 * 1000) {
                ultimaRevAct = ahora
                execAct.execute { Actualizador.revisar(this@ServicioAdmin, b, "admin") }
            }
            handler.postDelayed(this, 15000)
        }
    }

    private fun revisar() {
        val k = clave ?: return
        val b = base ?: return
        exec.execute {
            try {
                val c = URL("$b/admin/recargas-pend").openConnection() as HttpURLConnection
                c.setRequestProperty("x-admin", k)
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val o = JSONObject(txt)
                    val n = o.optInt("count", 0)
                    if (primera) {
                        primera = false
                        val u0 = o.optJSONObject("ultima")
                        if (u0 != null) vistos.add(u0.optInt("id", 0).toString())
                    } else if (n > 0) {
                        val u = o.optJSONObject("ultima")
                        val id = u?.optInt("id", 0) ?: 0
                        if (vistos.add(id.toString())) {
                            val monto = u?.optDouble("monto", 0.0) ?: 0.0
                            val nombre = u?.optString("driverNombre", "") ?: ""
                            notificar(id, "💰 Nueva recarga de saldo",
                                "$nombre · ${"%.0f".format(monto)} CUP")
                        }
                    }
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    // Avisa cuando un chofer nuevo envía su solicitud de registro.
    private fun revisarChoferes() {
        val k = clave ?: return
        val b = base ?: return
        exec.execute {
            try {
                val c = URL("$b/admin/choferes-pend").openConnection() as HttpURLConnection
                c.setRequestProperty("x-admin", k)
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val o = JSONObject(txt)
                    val n = o.optInt("count", 0)
                    if (primeraChofer) {
                        primeraChofer = false
                        val u0 = o.optJSONObject("ultimo")
                        if (u0 != null) vistosChoferes.add(u0.optString("id", ""))
                    } else if (n > 0) {
                        val u = o.optJSONObject("ultimo")
                        val id = u?.optString("id", "") ?: ""
                        if (id.isNotEmpty() && vistosChoferes.add(id)) {
                            val nombre = u?.optString("nombre", "") ?: ""
                            val cat = u?.optString("categoria", "") ?: ""
                            val tel = u?.optString("telefono", "") ?: ""
                            notificarChofer(id, "🧑‍✈️ Nuevo chofer por aprobar",
                                "$nombre · $cat · $tel")
                        }
                    }
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    // Avisa cuando un chofer activa una EMERGENCIA (SOS).
    private fun revisarEmergencias() {
        val k = clave ?: return
        val b = base ?: return
        exec.execute {
            try {
                val c = URL("$b/admin/ayuda-pend").openConnection() as HttpURLConnection
                c.setRequestProperty("x-admin", k)
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val o = JSONObject(txt)
                    val n = o.optInt("count", 0)
                    if (primeraEmerg) {
                        primeraEmerg = false
                        val u0 = o.optJSONObject("ultima")
                        if (u0 != null) vistosEmerg.add(u0.optInt("id", 0).toString())
                    } else if (n > 0) {
                        val u = o.optJSONObject("ultima")
                        val id = u?.optInt("id", 0) ?: 0
                        if (vistosEmerg.add(id.toString())) {
                            val nombre = u?.optString("nombre", "") ?: ""
                            val tel = u?.optString("telefono", "") ?: ""
                            notificar(id, "🚨 EMERGENCIA de un chofer", "$nombre · $tel")
                        }
                    }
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
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setContentIntent(pi)
            .build()
        nm.notify(id + 3000, n)
    }

    private fun notificarChofer(claveId: String, titulo: String, texto: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val id = Math.abs(claveId.hashCode())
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
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setContentIntent(pi)
            .build()
        nm.notify(id + 4000, n)
    }

    private fun crearCanales() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nuevas = NotificationChannel(CANAL_NUEVAS, "Recargas y choferes",
                NotificationManager.IMPORTANCE_HIGH)
            nuevas.enableVibration(true)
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
            .setContentTitle("TaxiXpress Admin activo")
            .setContentText("Vigilando recargas y choferes nuevos")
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
