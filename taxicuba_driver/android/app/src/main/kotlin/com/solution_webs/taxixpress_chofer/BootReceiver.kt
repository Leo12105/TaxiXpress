package com.solution_webs.taxixpress_chofer

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * Reinicia el servicio de avisos al encender el teléfono, para que el chofer
 * siga recibiendo notificaciones de viajes aunque tenga la app cerrada.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val prefs = context.getSharedPreferences(ServicioChofer.PREFS, Context.MODE_PRIVATE)
        val token = prefs.getString("token", null)
        if (token.isNullOrEmpty()) return
        val i = Intent(context, ServicioChofer::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(i)
        } else {
            context.startService(i)
        }
    }
}
