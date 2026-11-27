package com.solution_webs.taxicuba_smsgw

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * "Watchdog": cada 5 minutos comprueba que la pasarela siga viva y, si no,
 * la vuelve a arrancar. Así nunca se queda apagada aunque Android la mate.
 */
class ReinicioGw : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val prefs = context.getSharedPreferences(ServicioGw.PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean("on", false) != true) return
        val i = Intent(context, ServicioGw::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i)
        else context.startService(i)
    }
}
