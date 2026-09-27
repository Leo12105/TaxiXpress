package com.solution_webs.taxixpress

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CANAL = "cu.taxicuba/gps"
    private val REQ = 7001
    private var pendiente: MethodChannel.Result? = null

    // Última ubicación recibida del GPS (se actualiza en vivo)
    private var ultima: Location? = null
    private var escuchando = false
    // Punto de referencia para calcular el rumbo del movimiento (filtra el ruido).
    private var refRumbo: Location? = null
    private var rumboMov = -1.0
    // Stream de ubicación en vivo (empuja cada lectura a Flutter).
    private var posSink: io.flutter.plugin.common.EventChannel.EventSink? = null
    private val oyente = object : LocationListener {
        override fun onLocationChanged(l: Location) {
            // Ignora lecturas muy imprecisas (GPS perdido): no las propaga.
            if (l.hasAccuracy() && l.accuracy > 40f) return
            ultima = l
            // Calcula el rumbo del movimiento entre puntos separados (>=6 m),
            // así no "camina para otro lado" por el ruido del GPS.
            try {
                val ref = refRumbo
                if (ref == null) {
                    refRumbo = Location(l)
                } else {
                    val d = ref.distanceTo(l)
                    if (d >= 6f) {
                        val nuevo = (ref.bearingTo(l).toDouble() + 360.0) % 360.0
                        rumboMov = suavizarAngulo(rumboMov, nuevo, 0.4)
                        refRumbo = Location(l)
                    }
                }
            } catch (_: Exception) {}
            // Rumbo a reportar: el del movimiento si lo hay; si no, la brújula.
            val rumbo = if (rumboMov >= 0) rumboMov else rumboActual
            try {
                posSink?.success(mapOf(
                    "lat" to l.latitude, "lng" to l.longitude,
                    "heading" to rumbo,
                    "acc" to l.accuracy.toDouble(), "t" to l.time))
            } catch (_: Exception) {}
        }
        override fun onStatusChanged(p: String?, e: Int, x: Bundle?) {}
        override fun onProviderEnabled(p: String) {}
        override fun onProviderDisabled(p: String) {}
    }

    // Rumbo (brújula) para la flecha azul de "mi ubicación"
    private var rumboActual = -1.0
    private var sensorMgr: android.hardware.SensorManager? = null
    // Filtro de rumbo: suaviza el giro para que la flecha no brinque.
    private fun suavizarAngulo(viejo: Double, nuevo: Double, factor: Double): Double {
        if (viejo < 0) return nuevo
        var diff = ((nuevo - viejo + 540.0) % 360.0) - 180.0
        var r = viejo + diff * factor
        if (r < 0) r += 360.0
        if (r >= 360) r -= 360.0
        return r
    }
    private val sensorOyente = object : android.hardware.SensorEventListener {
        override fun onSensorChanged(e: android.hardware.SensorEvent) {
            try {
                val r = FloatArray(9)
                android.hardware.SensorManager.getRotationMatrixFromVector(r, e.values)
                val o = FloatArray(3)
                android.hardware.SensorManager.getOrientation(r, o)
                var deg = Math.toDegrees(o[0].toDouble())
                if (deg < 0) deg += 360.0
                // Suaviza el giro (15% hacia el nuevo valor en cada lectura).
                rumboActual = suavizarAngulo(rumboActual, deg, 0.15)
            } catch (_: Exception) {}
        }
        override fun onAccuracyChanged(s: android.hardware.Sensor?, a: Int) {}
    }

    private fun iniciarSensores() {
        if (sensorMgr != null) return
        try {
            val sm = getSystemService(Context.SENSOR_SERVICE) as android.hardware.SensorManager
            val s = sm.getDefaultSensor(android.hardware.Sensor.TYPE_ROTATION_VECTOR)
            if (s != null) {
                sm.registerListener(sensorOyente, s, android.hardware.SensorManager.SENSOR_DELAY_UI)
                sensorMgr = sm
            }
        } catch (_: Exception) {}
    }

    override fun onResume() {
        super.onResume()
        // Al volver al frente, Android pudo haber degradado o quitado el permiso
        // de ubicación estando en segundo plano: re-registramos para recuperar GPS.
        escuchando = false
        iniciarEscucha()
        iniciarSensores()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Canal de ubicación en vivo (stream)
        io.flutter.plugin.common.EventChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/posicion")
            .setStreamHandler(object : io.flutter.plugin.common.EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: io.flutter.plugin.common.EventChannel.EventSink?) {
                    posSink = sink
                    escuchando = false
                    iniciarEscucha()
                    // Manda la última conocida de una vez (para no esperar).
                    ultima?.let {
                        try { sink?.success(mapOf("lat" to it.latitude, "lng" to it.longitude,
                            "heading" to (if (it.hasBearing()) it.bearing.toDouble() else rumboActual),
                            "acc" to it.accuracy.toDouble(), "t" to it.time)) } catch (_: Exception) {}
                    }
                }
                override fun onCancel(args: Any?) { posSink = null }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "posicion" -> {
                        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
                            pendiente = res
                            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), REQ)
                        } else {
                            darPosicion(res)
                        }
                    }
                    "posicionRapida" -> posicionRapida(res)
                    else -> res.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/telefono")
            .setMethodCallHandler { llamada, res ->
                if (llamada.method == "llamar") {
                    val numero = llamada.argument<String>("numero") ?: ""
                    if (numero.isNotEmpty()) {
                        try {
                            val intent = android.content.Intent(
                                android.content.Intent.ACTION_DIAL,
                                android.net.Uri.parse("tel:" + numero.replace(" ", ""))
                            )
                            startActivity(intent)
                            res.success(true)
                        } catch (e: Exception) {
                            res.error("tel", e.message, null)
                        }
                    } else res.error("tel", "sin numero", null)
                } else res.notImplemented()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/sistema")
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "abrirUrl" -> {
                        val url = llamada.argument<String>("url") ?: ""
                        if (url.isNotEmpty()) {
                            try {
                                startActivity(android.content.Intent(
                                    android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)))
                                res.success(true)
                            } catch (e: Exception) { res.error("url", e.message, null) }
                        } else res.error("url", "sin url", null)
                    }
                    "versionApp" -> {
                        val v = try { packageManager.getPackageInfo(packageName, 0).versionName ?: "" } catch (_: Exception) { "" }
                        res.success(v)
                    }
                    else -> res.notImplemented()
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
            // Lecturas frecuentes (600 ms) y 0 m de distancia → lo más suave posible.
            try { lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 600L, 0f, oyente, Looper.getMainLooper()) } catch (_: Exception) {}
            try { lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 600L, 0f, oyente, Looper.getMainLooper()) } catch (_: Exception) {}
            escuchando = true
        } catch (_: Exception) {}
    }

    private fun enviarPos(res: MethodChannel.Result, u: Location?) {
        if (u != null) {
            // Rumbo de la brújula si está disponible; si no, el del GPS.
            val rumbo = if (rumboActual >= 0) rumboActual else u.bearing.toDouble()
            res.success(mapOf(
                "lat" to u.latitude, "lng" to u.longitude,
                "heading" to rumbo,
                "edad" to (System.currentTimeMillis() - u.time)))
        } else {
            res.error("sin_fix", "sin posición aún", null)
        }
    }

    // Devuelve una posición lo más fresca posible (para seguimiento continuo).
    private fun posicionRapida(res: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            res.error("permiso", "GPS denegado", null)
            return
        }
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            try {
                val l = lm.getLastKnownLocation(p)
                if (l != null && (ultima == null || l.time > ultima!!.time)) ultima = l
            } catch (_: Exception) {}
        }
        iniciarEscucha()
        // Android 11+: pide una lectura NUEVA al GPS (evita quedarse con la cache).
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            val ya = java.util.concurrent.atomic.AtomicBoolean(false)
            val ct = android.os.CancellationSignal()
            try {
                lm.getCurrentLocation(LocationManager.GPS_PROVIDER, ct, mainExecutor) { loc ->
                    if (loc != null) ultima = loc
                    if (ya.compareAndSet(false, true)) enviarPos(res, ultima)
                }
                android.os.Handler(Looper.getMainLooper()).postDelayed({
                    if (ya.compareAndSet(false, true)) {
                        try { ct.cancel() } catch (_: Exception) {}
                        enviarPos(res, ultima)
                    }
                }, 4000)
            } catch (_: Exception) {
                if (ya.compareAndSet(false, true)) enviarPos(res, ultima)
            }
        } else {
            enviarPos(res, ultima)
        }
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
            // Si hay una posición fresca (<15s), la devolvemos.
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
                        else res.error("timeout", "Sin señal GPS. Marca manual en el mapa.", null)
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
}
