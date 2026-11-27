package com.solution_webs.taxicuba_recargas

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/** Al encender el teléfono o actualizar la app, arranca el servicio si estaba activo. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val a = intent.action
        if (a != Intent.ACTION_BOOT_COMPLETED && a != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val prefs = context.getSharedPreferences(ServicioRecargas.PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean("on", false) != true) return
        val i = Intent(context, ServicioRecargas::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i) else context.startService(i)
    }
}
