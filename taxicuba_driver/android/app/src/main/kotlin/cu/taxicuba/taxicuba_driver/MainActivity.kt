package cu.taxicuba.taxicuba_driver

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        /** true cuando la app está en primer plano (para no duplicar notificaciones). */
        @JvmStatic
        var enPrimerPlano = false
    }

    private val CANAL = "cu.taxicuba/gps"
    private val REQ = 7001
    private var pendiente: MethodChannel.Result? = null
    private var sinkProgreso: EventChannel.EventSink? = null

    // Última ubicación recibida del GPS (se actualiza en vivo)
    private var ultima: Location? = null
    private var escuchando = false
    private val oyente = object : LocationListener {
        override fun onLocationChanged(l: Location) { ultima = l }
        override fun onStatusChanged(p: String?, e: Int, x: Bundle?) {}
        override fun onProviderEnabled(p: String) {}
        override fun onProviderDisabled(p: String) {}
    }

    override fun onResume() {
        super.onResume()
        enPrimerPlano = true
        // Al abrir la app, quita el aviso rojo y vuelve a mostrar la burbuja.
        ServicioChofer.instancia?.ocultarPunto()
        ServicioChofer.instancia?.reactivarBurbuja()
    }

    override fun onPause() {
        super.onPause()
        enPrimerPlano = false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ---- Ubicación ----
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
            .setMethodCallHandler { llamada, res ->
                if (llamada.method == "posicion") {
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
                        pendiente = res
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), REQ)
                    } else {
                        darPosicion(res)
                    }
                } else res.notImplemented()
            }

        // ---- Marcador telefónico ----
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/telefono")
            .setMethodCallHandler { llamada, res ->
                if (llamada.method == "llamar") {
                    val numero = llamada.argument<String>("numero") ?: ""
                    if (numero.isNotEmpty()) {
                        try {
                            val intent = Intent(Intent.ACTION_DIAL, android.net.Uri.parse("tel:" + numero.replace(" ", "")))
                            startActivity(intent)
                            res.success(true)
                        } catch (e: Exception) {
                            res.error("tel", e.message, null)
                        }
                    } else res.error("tel", "sin numero", null)
                } else res.notImplemented()
            }

        // ---- Abrir enlaces / actualizar app ----
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/sistema")
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "abrirUrl" -> {
                        val url = llamada.argument<String>("url") ?: ""
                        if (url.isNotEmpty()) {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)))
                                res.success(true)
                            } catch (e: Exception) { res.error("url", e.message, null) }
                        } else res.error("url", "sin url", null)
                    }
                    "descargarEInstalar" -> {
                        val url = llamada.argument<String>("url") ?: ""
                        if (url.isNotEmpty()) descargarEInstalar(url, res)
                        else res.error("url", "sin url", null)
                    }
                    "setAvisosAyuda" -> {
                        val on = llamada.argument<Boolean>("on") ?: true
                        getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE).edit()
                            .putString("ayuda_avisos", if (on) "1" else "0").apply()
                        res.success(true)
                    }
                    "getAvisosAyuda" -> {
                        val v = getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
                            .getString("ayuda_avisos", "1")
                        res.success(v != "0")
                    }
                    else -> res.notImplemented()
                }
            }

        // ---- Progreso de descarga de actualización ----
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/progreso")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink?) { sinkProgreso = sink }
                override fun onCancel(args: Any?) { sinkProgreso = null }
            })

        // ---- Servicio de notificaciones de viajes ----
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/servicio")
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "iniciar" -> {
                        pedirNotificaciones()
                        pedirBateria()
                        pedirOverlay()
                        val i = Intent(this, ServicioChofer::class.java)
                        i.putExtra("token", llamada.argument<String>("token"))
                        i.putExtra("base", llamada.argument<String>("base"))
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                        res.success(true)
                    }
                    "detener" -> {
                        getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
                            .edit().remove("token").remove("base").remove("estado_chofer").apply()
                        stopService(Intent(this, ServicioChofer::class.java))
                        res.success(true)
                    }
                    else -> res.notImplemented()
                }
            }
    }

    private fun pedirOverlay() {
        try {
            if (Build.VERSION.SDK_INT >= 23 &&
                !android.provider.Settings.canDrawOverlays(this)) {
                val i = Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    android.net.Uri.parse("package:$packageName"))
                startActivity(i)
            }
        } catch (_: Exception) {}
    }

    private fun pedirBateria() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                val i = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                i.data = android.net.Uri.parse("package:$packageName")
                startActivity(i)
            }
        } catch (_: Exception) {}
    }

    private fun pedirNotificaciones() {
        if (Build.VERSION.SDK_INT >= 33) {
            if (ContextCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                ActivityCompat.requestPermissions(this, arrayOf("android.permission.POST_NOTIFICATIONS"), 7010)
            }
        }
    }

    override fun onRequestPermissionsResult(codigo: Int, permisos: Array<out String>, resultados: IntArray) {
        super.onRequestPermissionsResult(codigo, permisos, resultados)
        if (codigo == REQ) {
            val r = pendiente ?: return
            pendiente = null
            if (resultados.isNotEmpty() && resultados[0] == PackageManager.PERMISSION_GRANTED) darPosicion(r)
            else r.error("permiso", "GPS denegado", null)
        }
    }

    private fun iniciarEscucha() {
        if (escuchando) return
        try {
            val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
            try { lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 2000L, 0f, oyente, Looper.getMainLooper()) } catch (_: Exception) {}
            try { lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 2000L, 0f, oyente, Looper.getMainLooper()) } catch (_: Exception) {}
            escuchando = true
        } catch (_: Exception) {}
    }

    private fun darPosicion(res: MethodChannel.Result) {
        try {
            val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
            // Toma la más reciente conocida como respaldo.
            for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
                try {
                    val l = lm.getLastKnownLocation(p)
                    if (l != null && (ultima == null || l.time > ultima!!.time)) ultima = l
                } catch (_: Exception) {}
            }
            val base = ultima
            // Si ya tenemos una posición fresca (<15s), la devolvemos.
            if (base != null && System.currentTimeMillis() - base.time < 15000) {
                res.success(mapOf("lat" to base.latitude, "lng" to base.longitude))
                return
            }
            // Si no, escuchamos en vivo y esperamos una lectura nueva.
            iniciarEscucha()
            val inicio = System.currentTimeMillis()
            var respondido = false
            val h = android.os.Handler(Looper.getMainLooper())
            val revisar = object : Runnable {
                override fun run() {
                    if (respondido) return
                    val u = ultima
                    if (u != null && u.time > inicio - 3000) {
                        respondido = true
                        res.success(mapOf("lat" to u.latitude, "lng" to u.longitude))
                    } else if (System.currentTimeMillis() - inicio > 10000) {
                        respondido = true
                        if (u != null) res.success(mapOf("lat" to u.latitude, "lng" to u.longitude))
                        else res.error("timeout", "Sin señal GPS.", null)
                    } else {
                        h.postDelayed(this, 400)
                    }
                }
            }
            h.postDelayed(revisar, 400)
        } catch (e: Exception) {
            res.error("gps", e.message, null)
        }
    }

    private fun descargarEInstalar(url: String, res: MethodChannel.Result) {
        Thread {
            try {
                val destino = java.io.File(cacheDir, "taxixpress-actualizacion.apk")
                if (destino.exists()) destino.delete()
                val conexion = java.net.URL(url).openConnection() as java.net.HttpURLConnection
                conexion.connectTimeout = 15000
                conexion.readTimeout = 60000
                conexion.instanceFollowRedirects = true
                conexion.connect()
                if (conexion.responseCode !in 200..299) throw Exception("HTTP ${conexion.responseCode}")
                val total = conexion.contentLengthLong
                var leidos = 0L
                var ultimo = -1
                conexion.inputStream.use { entrada ->
                    java.io.FileOutputStream(destino).use { salida ->
                        val buffer = ByteArray(64 * 1024)
                        var n: Int
                        while (entrada.read(buffer).also { n = it } > 0) {
                            salida.write(buffer, 0, n)
                            leidos += n
                            if (total > 0) {
                                val pct = ((leidos * 100) / total).toInt().coerceIn(0, 100)
                                if (pct != ultimo) {
                                    ultimo = pct
                                    runOnUiThread { try { sinkProgreso?.success(pct) } catch (_: Exception) {} }
                                }
                            }
                        }
                    }
                }
                runOnUiThread {
                    try { instalarApk(destino); res.success(true) }
                    catch (e: Exception) { res.error("instalar", e.message, null) }
                }
            } catch (e: Exception) {
                runOnUiThread { res.error("descarga", e.message, null) }
            }
        }.start()
    }

    private fun instalarApk(archivo: java.io.File) {
        val uri = androidx.core.content.FileProvider.getUriForFile(
            this, "$packageName.fileprovider", archivo)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
