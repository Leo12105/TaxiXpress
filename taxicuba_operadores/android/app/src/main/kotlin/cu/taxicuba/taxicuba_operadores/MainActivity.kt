package cu.taxicuba.taxicuba_operadores

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var sinkProgreso: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/sistema")
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "descargarEInstalar" -> {
                        val url = llamada.argument<String>("url") ?: ""
                        if (url.isNotEmpty()) descargarEInstalar(url, res)
                        else res.error("url", "sin url", null)
                    }
                    "versionApp" -> {
                        val v = try { packageManager.getPackageInfo(packageName, 0).versionName ?: "" } catch (_: Exception) { "" }
                        res.success(v)
                    }
                    "ignorarBateria" -> {
                        try {
                            val i = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                android.net.Uri.parse("package:$packageName"))
                            startActivity(i)
                            res.success(true)
                        } catch (e: Exception) { res.error("bateria", e.message, null) }
                    }
                    else -> res.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/progreso")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink?) { sinkProgreso = sink }
                override fun onCancel(args: Any?) { sinkProgreso = null }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cu.taxicuba/servicio")
            .setMethodCallHandler { llamada, res ->
                when (llamada.method) {
                    "iniciar" -> {
                        pedirNotificaciones()
                        val i = Intent(this, ServicioOperador::class.java)
                        i.putExtra("token", llamada.argument<String>("token"))
                        i.putExtra("base", llamada.argument<String>("base"))
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                        res.success(true)
                    }
                    "detener" -> {
                        stopService(Intent(this, ServicioOperador::class.java))
                        res.success(true)
                    }
                    else -> res.notImplemented()
                }
            }
    }

    private fun pedirNotificaciones() {
        if (Build.VERSION.SDK_INT >= 33) {
            if (androidx.core.content.ContextCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS") != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                androidx.core.app.ActivityCompat.requestPermissions(this, arrayOf("android.permission.POST_NOTIFICATIONS"), 7010)
            }
        }
    }

    private fun descargarEInstalar(url: String, res: MethodChannel.Result) {
        Thread {
            try {
                val destino = java.io.File(cacheDir, "taxixpress-admin-actualizacion.apk")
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
