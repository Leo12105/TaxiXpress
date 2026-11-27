package com.solution_webs.taxixpress_chofer

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import kotlin.math.abs

/**
 * Servicio en primer plano: revisa cada 10 seg si hay viajes nuevos, lanza una
 * notificación "Viaje disponible" y muestra una burbuja flotante con el logo
 * (aunque la app esté cerrada) que al tocarla abre la aplicación.
 */
class ServicioChofer : Service() {

    companion object {
        const val CANAL_VIAJES = "taxixpress_viajes"
        const val CANAL_ACTIVO = "taxixpress_activo"
        const val CANAL_AYUDAS = "taxixpress_ayudas"
        const val ID_ACTIVO = 1001
        const val PREFS = "taxixpress"
        var activo = false

        /** Instancia viva del servicio (para ocultar el aviso desde la actividad). */
        @JvmStatic
        var instancia: ServicioChofer? = null
    }

    private val handler = Handler(Looper.getMainLooper())
    private val exec = Executors.newSingleThreadExecutor()
    private var token: String? = null
    private var base: String? = null
    private val notificados = HashSet<String>()
    private val notificadosReserva = HashSet<String>()
    private val vistosAyuda = HashSet<Long>()

    // Ubicación (para seguir reportando al backend aunque la app esté cerrada)
    @Volatile private var ultimaUbic: Location? = null
    private var fused: com.google.android.gms.location.FusedLocationProviderClient? = null
    private val oyenteUbic = object : com.google.android.gms.location.LocationCallback() {
        override fun onLocationResult(result: com.google.android.gms.location.LocationResult) {
            result.lastLocation?.let { ultimaUbic = it }
        }
    }

    // Burbuja flotante
    private var wm: WindowManager? = null
    private var burbuja: View? = null
    private var burbujaParams: WindowManager.LayoutParams? = null
    private var punto: View? = null

    // Zona para borrar (X)
    private var borrarVista: View? = null
    private var borrarModo = false
    private var xIzq = 0f
    private var xArr = 0f
    private var xDer = 0f
    private var xAba = 0f
    private val pulsaLargo = Runnable { mostrarBorrar() }

    private fun prefs() = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    override fun onCreate() {
        super.onCreate()
        // IMPORTANTE: llamar a startForeground() lo ANTES posible.
        // Android mata el proceso con ForegroundServiceDidNotStartInTimeException
        // si tarda más de 5 segundos desde startForegroundService().
        crearCanales()
        var arrancado = false
        // 1) Intento con ubicación + specialUse.
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID_ACTIVO, notifActivo(),
                    android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                        or android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ID_ACTIVO, notifActivo())
            }
            arrancado = true
        } catch (_: Exception) {}
        // 2) Si falló (p. ej. sin permiso de ubicación todavía), arranca igual como
        //    'specialUse' para que la burbuja y los avisos de viaje funcionen.
        if (!arrancado) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(ID_ACTIVO, notifActivo(),
                        android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                } else {
                    startForeground(ID_ACTIVO, notifActivo())
                }
                arrancado = true
            } catch (_: Exception) {}
        }
        if (!arrancado) { stopSelf(); return }
        // Recupera la sesión guardada: así el servicio sigue funcionando
        // aunque Android reinicie el proceso con la app cerrada.
        token = prefs().getString("token", null)
        base = prefs().getString("base", null)
        activo = true
        instancia = this
        // Si la app está en pantalla cuando arranca el servicio, limpia el
        // "oculta": la burbuja debe volver a mostrarse al cerrar la app.
        if (MainActivity.enPrimerPlano) prefs().edit().remove("burbuja_oculta").apply()
        // El resto (GPS y burbuja) va diferido para no retrasar startForeground.
        handler.postDelayed({
            iniciarUbicacion()
            if (!MainActivity.enPrimerPlano &&
                prefs().getString("burbuja_oculta", "0") != "1") crearBurbuja()
        }, 300)
    }

    // Empieza a escuchar el GPS para reenviarlo al backend en segundo plano.
    private fun iniciarUbicacion() {
        try {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
            if (fused == null) fused = com.google.android.gms.location.LocationServices.getFusedLocationProviderClient(this)
            val req = com.google.android.gms.location.LocationRequest
                .Builder(com.google.android.gms.location.Priority.PRIORITY_HIGH_ACCURACY, 5000L)
                .setMinUpdateIntervalMillis(3000L)
                .build()
            fused?.requestLocationUpdates(req, oyenteUbic, Looper.getMainLooper())
            // Última conocida de inmediato.
            fused?.lastLocation?.addOnSuccessListener { if (it != null) ultimaUbic = it }
        } catch (_: Exception) {}
    }

    // Envía la última ubicación al backend (/driver/pos) para que el cliente la vea al día.
    private fun reportarUbicacion() {
        val t = token ?: return
        val b = base ?: return
        if (prefs().getString("online", "1") == "0") return
        val l = ultimaUbic ?: return
        exec.execute {
            try {
                val c = URL("$b/driver/pos").openConnection() as HttpURLConnection
                c.requestMethod = "POST"
                c.setRequestProperty("Authorization", "Bearer $t")
                c.setRequestProperty("Content-Type", "application/json")
                c.doOutput = true
                c.connectTimeout = 8000
                c.readTimeout = 8000
                val body = JSONObject().apply {
                    put("lat", l.latitude)
                    put("lng", l.longitude)
                    if (l.hasBearing()) put("heading", l.bearing.toDouble())
                }.toString()
                c.outputStream.use { it.write(body.toByteArray()) }
                c.responseCode
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.getStringExtra("token")?.let {
            if (it.isNotEmpty()) {
                token = it
                prefs().edit().putString("token", it).apply()
            }
        }
        intent?.getStringExtra("base")?.let {
            if (it.isNotEmpty()) {
                base = it
                prefs().edit().putString("base", it).apply()
            }
        }
        // Reprograma SOLO el poll (no borrar toda la cola del handler,
        // que incluiría la burbuja y otras tareas pendientes).
        handler.removeCallbacks(poll)
        handler.postDelayed(poll, 3000)
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Al cerrar la app desde "recientes", mantén viva la revisión de
        // viajes y muestra la burbuja.
        handler.removeCallbacks(poll)
        handler.postDelayed(poll, 2000)
        if (burbuja == null && prefs().getString("burbuja_oculta", "0") != "1") crearBurbuja()
        super.onTaskRemoved(rootIntent)
    }

    private val poll = object : Runnable {
        override fun run() {
            revisarEstado()
            revisar()
            revisarReservas()
            revisarAyudas()
            reportarUbicacion()
            handler.postDelayed(this, 10000)
        }
    }

    // Avisa de reservas nuevas de la categoría del chofer.
    private fun revisarReservas() {
        val t = token ?: return
        val b = base ?: return
        exec.execute {
            try {
                val url = URL("$b/reservas/disponibles")
                val c = url.openConnection() as HttpURLConnection
                c.setRequestProperty("Authorization", "Bearer $t")
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val arr = JSONArray(txt)
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        val id = o.getInt("id").toString()
                        if (MainActivity.enPrimerPlano) continue
                        if (notificadosReserva.add(id)) {
                            val fecha = o.optString("fecha", "")
                            val hora = o.optString("hora", "")
                            notificarReserva(id, "📅 Reserva disponible",
                                "$fecha $hora · ${o.optString("oDireccion", "origen")} → ${o.optString("dDireccion", "destino")}")
                            mostrarPunto(true)
                        }
                    }
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun notificarReserva(id: String, titulo: String, texto: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(this, ("r" + id).hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, CANAL_VIAJES)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setStyle(NotificationCompat.BigTextStyle().bigText(texto))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setContentIntent(pi)
            .build()
        nm.notify(("r" + id).hashCode(), n)
    }

    // Avisa al chofer cuando el admin lo aprueba o lo rechaza.
    private fun revisarEstado() {
        val t = token ?: return
        val b = base ?: return
        exec.execute {
            try {
                val url = URL("$b/driver/estado")
                val c = url.openConnection() as HttpURLConnection
                c.setRequestProperty("Authorization", "Bearer $t")
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val o = JSONObject(c.inputStream.bufferedReader().use { it.readText() })
                    val aprobado = o.optBoolean("aprobado", false)
                    val rechazado = o.optBoolean("rechazado", false)
                    val motivo = o.optString("motivo", "")
                    val estado = when {
                        aprobado -> "aprobado"
                        rechazado -> "rechazado"
                        else -> "pendiente"
                    }
                    val previo = prefs().getString("estado_chofer", "")
                    if (previo != estado) {
                        prefs().edit().putString("estado_chofer", estado).apply()
                        if (estado == "aprobado")
                            notificarFijo("✅ ¡Fuiste aprobado!",
                                "Ya puedes recibir viajes en TaxiXpress. Entra a la app y empieza a trabajar.")
                        if (estado == "rechazado")
                            notificarFijo("❌ Solicitud rechazada",
                                motivo.ifEmpty { "Revisa tu solicitud dentro de la app." })
                    }
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    // Avisa de otros choferes que piden ayuda en la vía.
    private fun revisarAyudas() {
        val t = token ?: return
        val b = base ?: return
        // El chofer puede desactivar estos avisos.
        if (prefs().getString("ayuda_avisos", "1") == "0") return
        exec.execute {
            try {
                val url = URL("$b/driver/ayuda/activas")
                val c = url.openConnection() as HttpURLConnection
                c.setRequestProperty("Authorization", "Bearer $t")
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val arr = JSONArray(txt)
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        val id = o.optLong("id", 0)
                        if (id > 0 && vistosAyuda.add(id)) {
                            val nombre = o.optString("nombre", "Un chofer")
                            val tel = o.optString("telefono", "")
                            val esEmerg = o.optString("tipo", "ayuda") == "emergencia"
                            notificarAyuda(id, tel,
                                if (esEmerg) "🚨 EMERGENCIA: $nombre" else "🆘 $nombre pide ayuda",
                                if (esEmerg) "Un chofer está en peligro. Toca para ver su ubicación en el mapa."
                                else if (tel.isEmpty()) "Un chofer necesita ayuda en la vía."
                                else "Teléfono: $tel · Toca para ver su ubicación en el mapa")
                        }
                    }
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun notificarAyuda(id: Long, telefono: String, titulo: String, texto: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // Al tocar, abre la app para ver la ubicación del chofer en el mapa (no llama).
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(this, (id + 5000).toInt(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, CANAL_AYUDAS)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setStyle(NotificationCompat.BigTextStyle().bigText(texto))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 700, 250, 700))
            .setContentIntent(pi)
            .build()
        nm.notify((id + 5000).toInt(), n)
    }

    private fun revisar() {
        val t = token ?: return
        val b = base ?: return
        exec.execute {
            try {
                val url = URL("$b/trips/buscando")
                val c = url.openConnection() as HttpURLConnection
                c.setRequestProperty("Authorization", "Bearer $t")
                c.connectTimeout = 8000
                c.readTimeout = 8000
                if (c.responseCode == 200) {
                    val txt = c.inputStream.bufferedReader().use { it.readText() }
                    val arr = JSONArray(txt)
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        val id = o.getInt("id").toString()
                        // Si la app está en primer plano, el usuario ya lo ve en la lista.
                        if (MainActivity.enPrimerPlano) continue
                        if (notificados.add(id)) {
                            val precio = o.optDouble("precio", 0.0).toInt()
                            val km = o.optDouble("km", 0.0)
                            notificar(id, "🚕 Viaje disponible",
                                "${"%.1f".format(km)} km • $precio CUP")
                            mostrarPunto(true)
                        }
                    }
                }
                c.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    // ---------------- Burbuja flotante ----------------

    private fun puedeFlotar(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)

    private fun crearBurbuja() {
        android.util.Log.d("TXBURBUJA", "crearBurbuja: burbuja=$burbuja puedeFlotar=${puedeFlotar()} oculta=${prefs().getString("burbuja_oculta", "0")}")
        if (burbuja != null || !puedeFlotar()) return
        // Si el chofer la quitó (arrastró a la X), no la volvemos a poner
        // hasta que vuelva a abrir la app.
        if (prefs().getString("burbuja_oculta", "0") == "1") return
        try {
            wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val size = dp(58)

            val marco = FrameLayout(this)
            val icono = ImageView(this)
            icono.setImageResource(R.drawable.logo_burbuja)
            icono.scaleType = ImageView.ScaleType.FIT_CENTER
            marco.addView(icono, FrameLayout.LayoutParams(size, size, Gravity.CENTER))

            // Fondo circular transparente: da contorno para la sombra.
            val fondo = GradientDrawable()
            fondo.shape = GradientDrawable.OVAL
            fondo.setColor(Color.TRANSPARENT)
            marco.background = fondo
            marco.elevation = dp(10).toFloat()

            // Punto rojo de aviso (viaje nuevo)
            val p = View(this)
            val pd = GradientDrawable()
            pd.shape = GradientDrawable.OVAL
            pd.setColor(Color.parseColor("#E53935"))
            p.background = pd
            p.visibility = View.GONE
            val bs = dp(16)
            marco.addView(p, FrameLayout.LayoutParams(bs, bs, Gravity.TOP or Gravity.END))
            punto = p

            val tipo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else
                @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE

            val lp = WindowManager.LayoutParams(
                size, size, tipo,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT)
            lp.gravity = Gravity.TOP or Gravity.START
            lp.x = dp(6)
            lp.y = dp(220)

            var iniX = 0
            var iniY = 0
            var toqueX = 0f
            var toqueY = 0f
            var movido = false

            marco.setOnTouchListener { _, e ->
                when (e.action) {
                    MotionEvent.ACTION_DOWN -> {
                        iniX = lp.x
                        iniY = lp.y
                        toqueX = e.rawX
                        toqueY = e.rawY
                        movido = false
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = e.rawX - toqueX
                        val dy = e.rawY - toqueY
                        // Solo es "arrastre" si supera un umbral; si no, es un toque.
                        if (!movido && (abs(dx) > dp(12) || abs(dy) > dp(12))) {
                            movido = true
                            mostrarBorrar()
                        }
                        if (movido) {
                            // Movimiento LIBRE por toda la pantalla (X e Y).
                            val m = resources.displayMetrics
                            lp.x = (e.rawX - size / 2f).toInt().coerceIn(0, m.widthPixels - size)
                            lp.y = (e.rawY - size / 2f).toInt().coerceIn(dp(40), m.heightPixels - size)
                            try { wm?.updateViewLayout(marco, lp) } catch (_: Exception) {}
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        handler.removeCallbacks(pulsaLargo)
                        if (movido) {
                            if (borrarModo && sobreLaX(lp)) {
                                quitarYDesactivar()
                            } else {
                                ocultarX()
                                // Al soltar, se acomoda sola en el borde
                                // izquierdo o derecho, a la altura actual.
                                val m = resources.displayMetrics
                                val centro = lp.x + size / 2f
                                lp.x = if (centro < m.widthPixels / 2f) 0 else m.widthPixels - size
                                lp.y = lp.y.coerceIn(dp(40), m.heightPixels - size)
                                try { wm?.updateViewLayout(marco, lp) } catch (_: Exception) {}
                            }
                        } else {
                            // Fue un toque: abre la app.
                            abrirApp()
                        }
                        true
                    }
                    else -> false
                }
            }

            wm?.addView(marco, lp)
            burbuja = marco
            burbujaParams = lp
            android.util.Log.d("TXBURBUJA", "burbuja AGREGADA ok")
        } catch (e: Exception) {
            android.util.Log.e("TXBURBUJA", "FALLO addView: ${e.message}", e)
        }
    }

    private fun abrirApp() {
        mostrarPunto(false)
        ocultarX()
        try {
            val i = Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                        Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
            }
            startActivity(i)
        } catch (_: Exception) {
        }
    }

    private fun mostrarPunto(mostrar: Boolean) {
        handler.post { punto?.visibility = if (mostrar) View.VISIBLE else View.GONE }
    }

    /** Oculta el aviso rojo (lo llama la app al abrirse). */
    fun ocultarPunto() = mostrarPunto(false)

    private fun quitarBurbuja() {
        ocultarX()
        try { burbuja?.let { wm?.removeView(it) } } catch (_: Exception) {}
        burbuja = null
        burbujaParams = null
        punto = null
    }

    // Muestra la "X" roja abajo para arrastrar la burbuja y quitarla.
    private fun mostrarBorrar() {
        if (borrarVista != null) return
        borrarModo = true
        try {
            val m = resources.displayMetrics
            val tam = dp(60)
            val tv = TextView(this)
            tv.text = "✕"
            tv.textSize = 26f
            tv.setTextColor(Color.WHITE)
            tv.gravity = Gravity.CENTER
            tv.typeface = android.graphics.Typeface.DEFAULT_BOLD
            val bg = GradientDrawable()
            bg.shape = GradientDrawable.OVAL
            bg.setColor(Color.parseColor("#E53935"))
            bg.setStroke(dp(3), Color.WHITE)
            tv.background = bg

            val tipo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else
                @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
            val lp = WindowManager.LayoutParams(
                tam, tam, tipo,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                        WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                PixelFormat.TRANSLUCENT)
            lp.gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            lp.y = dp(90)

            wm?.addView(tv, lp)
            borrarVista = tv
            xIzq = (m.widthPixels / 2f) - (tam / 2f)
            xDer = xIzq + tam
            xAba = (m.heightPixels - dp(90)).toFloat()
            xArr = xAba - tam
        } catch (_: Exception) {
        }
    }

    private fun sobreLaX(lp: WindowManager.LayoutParams): Boolean {
        val cx = lp.x + lp.width / 2f
        val cy = lp.y + lp.height / 2f
        return cx >= xIzq - dp(24) && cx <= xDer + dp(24) &&
                cy >= xArr - dp(24) && cy <= xAba + dp(24)
    }

    private fun ocultarX() {
        borrarModo = false
        try { borrarVista?.let { wm?.removeView(it) } } catch (_: Exception) {}
        borrarVista = null
    }

    private fun quitarYDesactivar() {
        ocultarX()
        prefs().edit().putString("burbuja_oculta", "1").apply()
        quitarBurbuja()
    }

    /** Vuelve a mostrar la burbuja (lo llama la app al abrirse). */
    fun reactivarBurbuja() {
        prefs().edit().remove("burbuja_oculta").apply()
        // Si la app está en pantalla, la burbuja se oculta hasta salir.
        if (MainActivity.enPrimerPlano) quitarBurbuja() else handler.post { crearBurbuja() }
    }

    /** La app entró a pantalla: oculta la burbuja (se ve solo al salir). */
    fun appEnPrimerPlano() {
        quitarBurbuja()
    }

    /** La app salió a segundo plano: muestra la burbuja. */
    fun appEnSegundoPlano() {
        android.util.Log.d("TXBURBUJA", "appEnSegundoPlano recibido")
        if (prefs().getString("burbuja_oculta", "0") != "1") crearBurbuja()
    }

    // ---------------- Notificaciones ----------------

    private fun notificar(id: String, titulo: String, texto: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(this, id.hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, CANAL_VIAJES)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setContentIntent(pi)
            .build()
        nm.notify(id.hashCode(), n)
    }

    // Notificación fija (aprobado / rechazado)
    private fun notificarFijo(titulo: String, texto: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(this, 2002, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, CANAL_VIAJES)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setStyle(NotificationCompat.BigTextStyle().bigText(texto))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 600, 300, 600))
            .setContentIntent(pi)
            .build()
        nm.notify(2002, n)
    }

    private fun crearCanales() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val viajes = NotificationChannel(CANAL_VIAJES, "Viajes disponibles",
                NotificationManager.IMPORTANCE_HIGH)
            viajes.enableVibration(true)
            nm.createNotificationChannel(viajes)
            val activo = NotificationChannel(CANAL_ACTIVO, "Servicio activo",
                NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(activo)
            val ayudas = NotificationChannel(CANAL_AYUDAS, "Ayuda en la vía",
                NotificationManager.IMPORTANCE_HIGH)
            ayudas.enableVibration(true)
            nm.createNotificationChannel(ayudas)
        }
    }

    private fun esOnline(): Boolean = prefs().getString("online", "1") != "0"

    private fun notifActivo(): Notification {
        val intent = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val on = esOnline()
        return NotificationCompat.Builder(this, CANAL_ACTIVO)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(if (on) "TaxiXpress Conductores activo" else "TaxiXpress Conductores")
            .setContentText(if (on) "Esperando solicitudes de viaje" else "Desconectado · no estás recibiendo viajes")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .build()
    }

    /** Actualiza la notificación fija al cambiar conectado/desconectado. */
    fun refrescarNotif() {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(ID_ACTIVO, notifActivo())
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        activo = false
        instancia = null
        quitarBurbuja()
        try { fused?.removeLocationUpdates(oyenteUbic) } catch (_: Exception) {}
        fused = null
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
