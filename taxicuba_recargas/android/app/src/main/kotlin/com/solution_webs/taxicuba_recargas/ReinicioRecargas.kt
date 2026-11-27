package com.solution_webs.taxicuba_recargas

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/** Watchdog: revisa cada 15 min y revive el servicio si Android lo mató. */
class ReinicioRecargas : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val prefs = context.getSharedPreferences(ServicioRecargas.PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean("on", false) != true) return
        val i = Intent(context, ServicioRecargas::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i) else context.startService(i)
    }
}
