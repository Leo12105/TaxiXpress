package cu.taxicuba.taxicuba_operadores

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * Al reiniciar el telefono, vuelve a levantar el servicio de notificaciones
 * si habia una sesion guardada (para seguir avisando como WhatsApp).
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val sp = context.getSharedPreferences(ServicioOperador.PREFS, Context.MODE_PRIVATE)
        val token = sp.getString("token", null)
        if (token.isNullOrEmpty()) return
        val i = Intent(context, ServicioOperador::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(i)
        } else {
            context.startService(i)
        }
    }
}
