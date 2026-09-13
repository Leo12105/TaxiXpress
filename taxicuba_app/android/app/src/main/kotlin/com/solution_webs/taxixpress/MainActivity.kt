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
    private val oyente = object : LocationListener {
        override fun onLocationChanged(l: Location) { ultima = l }
        override fun onStatusChanged(p: String?, e: Int, x: Bundle?) {}
        override fun onProviderEnabled(p: String) {}
        override fun onProviderDisabled(p: String) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
