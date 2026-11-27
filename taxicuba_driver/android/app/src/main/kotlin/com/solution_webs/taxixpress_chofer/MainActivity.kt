package com.solution_webs.taxixpress_chofer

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
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        /** true cuando la app está en primer plano (para no duplicar notificaciones). */
        @JvmStatic
        var enPrimerPlano = false
        /** Cuántas Activities de la app están en estado "started" (pantalla). */
        private var activitiesVisibles = 0
    }

    private val CANAL = "cu.taxicuba/gps"
    private val REQ = 7001
    private var pendiente: MethodChannel.Result? = null

    // Última ubicación recibida (se actualiza en vivo)
    private var ultima: Location? = null
    private var escuchando = false
    // Stream de ubicación en vivo hacia Flutter (para actualización fluida).
    private var posSink: EventChannel.EventSink? = null
    // Punto de referencia para calcular el rumbo del movimiento (filtra ruido).
    private var refRumbo: Location? = null
    private var rumboMov = -1.0
    // Fused Location (Google Play Services) → ubicación fluida como Google Maps.
    private var fused: FusedLocationProviderClient? = null

    // Procesa cada lectura (venida de Fused): filtra, calcula rumbo y emite.
    private fun procesarLectura(l: Location) {
        // Ignora lecturas muy imprecisas (GPS perdido): no las propaga.
        if (l.hasAccuracy() && l.accuracy > 40f) return
        ultima = l
        // Rumbo del movimiento entre puntos separados (>=6 m): más fiable
        // que la brújula cuando caminas/conduces.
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
        // Rumbo a enviar: el del movimiento si lo hay; si no, la brújula.
        val rumbo = if (rumboMov >= 0) rumboMov else rumboActual
        try {
            posSink?.success(mapOf(
                "lat" to l.latitude, "lng" to l.longitude,
                "heading" to rumbo,
                "acc" to (if (l.hasAccuracy()) l.accuracy.toDouble() else 999.0),
                "t" to l.time))
        } catch (_: Exception) {}
    }

    private val callbackFused = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            result.lastLocation?.let { procesarLectura(it) }
        }
    }

    // Rumbo (brújula + giroscopio) para que la flecha gire fluido.
    private var rumboActual = -1.0
    private var sensorMgr: android.hardware.SensorManager? = null
    // Emisor del rumbo en tiempo real (canal independiente del GPS).
    @Volatile private var rumboSink: EventChannel.EventSink? = null
    // Fusión de sensores: giroscopio integra el giro rápido; la brújula corrige
    // la deriva a largo plazo. Da un giro continuo como Google Maps.
    private var giroDrift = 0.0            // grados acumulados por el giroscopio
    private var ultimoTiempoGiro = 0L
    private var usandoBrújula = false
    private val giroscopio = object : android.hardware.SensorEventListener {
        override fun onSensorChanged(e: android.hardware.SensorEvent) {
            try {
                val ahora = e.timestamp
                if (ultimoTiempoGiro != 0L) {
                    val dt = (ahora - ultimoTiempoGiro) / 1_000_000_000.0 // segundos
                    // rotateRate sobre el eje Z = giro horizontal (rad/s → grados).
                    val delta = Math.toDegrees(-e.values[2].toDouble()) * dt
                    giroDrift += delta
                    if (rumboActual >= 0) rumboActual = (rumboActual + delta + 360.0) % 360.0
                }
                ultimoTiempoGiro = ahora
                rumboSink?.success(mapOf("heading" to rumboActual))
            } catch (_: Exception) {}
        }
        override fun onAccuracyChanged(s: android.hardware.Sensor?, a: Int) {}
    }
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
                // La brújula corrige la deriva del giroscopio (suavizado lento).
                rumboActual = suavizarAngulo(rumboActual, deg, 0.12)
                usandoBrújula = true
                rumboSink?.success(mapOf("heading" to rumboActual))
            } catch (_: Exception) {}
        }
        override fun onAccuracyChanged(s: android.hardware.Sensor?, a: Int) {}
    }

    private fun iniciarSensores() {
        if (sensorMgr != null) return
        try {
            val sm = getSystemService(Context.SENSOR_SERVICE) as android.hardware.SensorManager
            // Brújula / orientación (corrige la deriva del giroscopio).
            val rot = sm.getDefaultSensor(android.hardware.Sensor.TYPE_ROTATION_VECTOR)
            if (rot != null) {
                sm.registerListener(sensorOyente, rot, android.hardware.SensorManager.SENSOR_DELAY_GAME)
            }
            // Giroscopio (giro rápido e inmediato, como Google Maps).
            val giro = sm.getDefaultSensor(android.hardware.Sensor.TYPE_GYROSCOPE)
            if (giro != null) {
                sm.registerListener(giroscopio, giro, android.hardware.SensorManager.SENSOR_DELAY_GAME)
            }
            sensorMgr = sm
        } catch (_: Exception) {}
    }

    // Rumbo a usar: brújula si está disponible; si no, el del GPS.
    private fun rumboActual(): Double =
        if (rumboActual >= 0) rumboActual else (ultima?.bearing?.toDouble() ?: 0.0)

    // Detecta el foreground REAL: solo cuando no queda ninguna pantalla visible.
    private val ciclos = object : android.app.Application.ActivityLifecycleCallbacks {
        override fun onActivityStarted(a: android.app.Activity) {
            activitiesVisibles++
            android.util.Log.d("TXBURBUJA", "onActivityStarted visibles=$activitiesVisibles instancia=${ServicioChofer.instancia != null}")
            if (activitiesVisibles == 1) {
                enPrimerPlano = true
                // Limpia el "oculta" DIRECTAMENTE (aunque el servicio aún no arranque),
                // así la burbuja vuelve a salir al cerrar la app.
                getSharedPreferences(ServicioChofer.PREFS, android.content.Context.MODE_PRIVATE)
                    .edit().remove("burbuja_oculta").apply()
                ServicioChofer.instancia?.ocultarPunto()
                ServicioChofer.instancia?.reactivarBurbuja()
            }
        }
        override fun onActivityStopped(a: android.app.Activity) {
            activitiesVisibles--
            android.util.Log.d("TXBURBUJA", "onActivityStopped visibles=$activitiesVisibles instancia=${ServicioChofer.instancia != null}")
            if (activitiesVisibles <= 0) {
                activitiesVisibles = 0
                enPrimerPlano = false
                a.runOnUiThread { ServicioChofer.instancia?.appEnSegundoPlano() }
            }
        }
        override fun onActivityCreated(a: android.app.Activity, b: Bundle?) {}
        override fun onActivityResumed(a: android.app.Activity) {}
        override fun onActivityPaused(a: android.app.Activity) {}
        override fun onActivitySaveInstanceState(a: android.app.Activity, b: Bundle) {}
        override fun onActivityDestroyed(a: android.app.Activity) {}
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        application.registerActivityLifecycleCallbacks(ciclos)
    }

    override fun onResume() {
        super.onResume()
        enPrimerPlano = true
        // Inicia la brújula (para que la flecha gire al girar el teléfono).
        iniciarSensores()
        // Recupera el GPS si vino del fondo.
        iniciarEscucha()
        // Al abrir la app: limpia el "oculta" (directo) y oculta la burbuja
        // mientras la app esté en pantalla.
        getSharedPreferences(ServicioChofer.PREFS, android.content.Context.MODE_PRIVATE)
            .edit().remove("burbuja_oculta").apply()
        ServicioChofer.instancia?.ocultarPunto()
        ServicioChofer.instancia?.reactivarBurbuja()
    }

    override fun onPause() {
        super.onPause()
        // No marcamos "segundo plano" aquí: los diálogos y permisos también
        // pausan la Activity. El foreground real lo controla `ciclos`.
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ---- Ubicación ----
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

        // ---- Flujo continuo de ubicación (para la flecha fluida) ----
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/posicion")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink?) {
                    posSink = sink
                    escuchando = false
                    iniciarEscucha()
                    iniciarSensores()
                    // Manda la última conocida de una vez.
                    ultima?.let {
                        try {
                            sink?.success(mapOf(
                                "lat" to it.latitude, "lng" to it.longitude,
                                "heading" to rumboActual(),
                                "acc" to (if (it.hasAccuracy()) it.accuracy.toDouble() else 999.0),
                                "t" to it.time))
                        } catch (_: Exception) {}
                    }
                }
                override fun onCancel(args: Any?) { posSink = null }
            })

        // ---- Rumbo en tiempo real (flecha fluida al girar) ----
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/rumbo")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink?) {
                    rumboSink = sink
                    iniciarSensores()
                    if (rumboActual >= 0) {
                        try { sink?.success(mapOf("heading" to rumboActual)) } catch (_: Exception) {}
                    }
                }
                override fun onCancel(args: Any?) { rumboSink = null }
            })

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
                    "versionApp" -> {
                        val v = try { packageManager.getPackageInfo(packageName, 0).versionName ?: "" } catch (_: Exception) { "" }
                        res.success(v)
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
                    "setOnline" -> {
                        val on = llamada.argument<Boolean>("on") ?: true
                        getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE).edit()
                            .putString("online", if (on) "1" else "0").apply()
                        runOnUiThread { ServicioChofer.instancia?.refrescarNotif() }
                        res.success(true)
                    }
                    "getOnline" -> {
                        val v = getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
                            .getString("online", "1")
                        res.success(v != "0")
                    }
                    else -> res.notImplemented()
                }
            }

        // ---- Servicio de notificaciones de viajes ----
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/servicio")
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "iniciar" -> {
                        pedirNotificaciones()
                        pedirBateria()
                        pedirOverlay()
                        pedirUbicacionFondo()
                        val i = Intent(this, ServicioChofer::class.java)
                        i.putExtra("token", llamada.argument<String>("token"))
                        i.putExtra("base", llamada.argument<String>("base"))
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                        res.success(true)
                    }
                    "pedirPermisos" -> {
                        // Pide TODOS los permisos de una vez, al entrar al mapa.
                        pedirNotificaciones()
                        pedirBateria()
                        pedirOverlay()
                        pedirUbicacion()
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

    private fun pedirBateria() {        try {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            if (pm.isIgnoringBatteryOptimizations(packageName)) return
            // Solo pedirlo UNA vez (no abrir Ajustes en cada arranque).
            val sp = getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
            if (sp.getBoolean("bateria_pedida", false)) return
            sp.edit().putBoolean("bateria_pedida", true).apply()
            // Diálogo oficial del sistema (sin salir a la pantalla de Ajustes).
            val i = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
            i.data = android.net.Uri.parse("package:$packageName")
            startActivity(i)
        } catch (_: Exception) {}
    }

    private fun pedirOverlay() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        if (android.provider.Settings.canDrawOverlays(this)) return
        val sp = getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
        if (sp.getBoolean("overlay_pedido", false)) return
        sp.edit().putBoolean("overlay_pedido", true).apply()
        try {
            val i = Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                android.net.Uri.parse("package:$packageName"))
            startActivity(i)
        } catch (_: Exception) {}
    }

    private fun pedirUbicacion() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this,
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 7030)
        } else {
            // Ya hay ubicación normal: pide directamente la de fondo.
            pedirUbicacionFondo()
        }
    }

    private fun pedirUbicacionFondo() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        // Requiere que ya esté concedido el permiso de ubicación normal.
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED) return
        // Pedirlo UNA sola vez (no molestar en cada arranque).
        val sp = getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
        if (sp.getBoolean("ubicacion_fondo_pedida", false)) return
        sp.edit().putBoolean("ubicacion_fondo_pedida", true).apply()
        try {
            ActivityCompat.requestPermissions(
                this, arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), 7020)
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
        } else if (codigo == 7030) {
            // Concedida (o no) la ubicación normal: pide la de fondo.
            if (resultados.isNotEmpty() && resultados[0] == PackageManager.PERMISSION_GRANTED) {
                pedirUbicacionFondo()
            }
        }
    }

    private fun iniciarEscucha() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        try {
            if (fused == null) fused = LocationServices.getFusedLocationProviderClient(this)
            if (escuchando) return
            // Petición de alta precisión y muy frecuente (fluido como Maps).
            val req = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L)
                .setMinUpdateIntervalMillis(500L)
                .setWaitForAccurateLocation(false)
                .build()
            fused?.requestLocationUpdates(req, callbackFused, Looper.getMainLooper())
            escuchando = true
        } catch (_: Exception) {}
    }

    // Última ubicación conocida al instante (para el seguimiento continuo).
    private fun posicionRapida(res: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            res.error("permiso", "GPS denegado", null)
            return
        }
        try {
            if (fused == null) fused = LocationServices.getFusedLocationProviderClient(this)
            fused?.lastLocation?.addOnSuccessListener { l ->
                if (l != null) ultima = l
                iniciarEscucha()
                val u = ultima ?: l
                if (u != null) {
                    res.success(mapOf(
                        "lat" to u.latitude, "lng" to u.longitude,
                        "heading" to rumboActual(),
                        "edad" to (System.currentTimeMillis() - u.time)))
                } else {
                    res.error("sin_fix", "sin posición aún", null)
                }
            }?.addOnFailureListener {
                iniciarEscucha()
                val u = ultima
                if (u != null) {
                    res.success(mapOf(
                        "lat" to u.latitude, "lng" to u.longitude,
                        "heading" to rumboActual(),
                        "edad" to (System.currentTimeMillis() - u.time)))
                } else res.error("sin_fix", "sin posición aún", null)
            }
        } catch (e: Exception) {
            res.error("gps", e.message, null)
        }
    }

    private fun darPosicion(res: MethodChannel.Result) {
        try {
            if (fused == null) fused = LocationServices.getFusedLocationProviderClient(this)
            fused?.lastLocation?.addOnSuccessListener { l ->
                if (l != null) ultima = l
                val base = ultima ?: l
                if (base != null && System.currentTimeMillis() - base.time < 15000) {
                    res.success(mapOf("lat" to base.latitude, "lng" to base.longitude, "heading" to rumboActual()))
                } else {
                    // Escucha en vivo y espera una lectura nueva.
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
                                res.success(mapOf("lat" to u.latitude, "lng" to u.longitude, "heading" to rumboActual()))
                            } else if (System.currentTimeMillis() - inicio > 10000) {
                                respondido = true
                                if (u != null) res.success(mapOf("lat" to u.latitude, "lng" to u.longitude, "heading" to rumboActual()))
                                else res.error("timeout", "Sin señal GPS.", null)
                            } else {
                                h.postDelayed(this, 400)
                            }
                        }
                    }
                    h.postDelayed(revisar, 400)
                }
            }?.addOnFailureListener { e ->
                res.error("gps", e.message, null)
            }
        } catch (e: Exception) {
            res.error("gps", e.message, null)
        }
    }
}
