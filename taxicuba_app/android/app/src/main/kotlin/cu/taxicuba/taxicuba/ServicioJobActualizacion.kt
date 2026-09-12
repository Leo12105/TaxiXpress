package cu.taxicuba.taxicuba

import android.app.job.JobParameters
import android.app.job.JobService

/**
 * Trabajo programado por el sistema (JobScheduler): revisa y descarga la
 * actualización en segundo plano, aunque la app esté cerrada.
 */
class ServicioJobActualizacion : JobService() {
    override fun onStartJob(params: JobParameters?): Boolean {
        Thread {
            try {
                Actualizador.revisar(applicationContext,
                    "https://taxixpress.solution-webs.com/api", "cliente")
            } catch (_: Throwable) {
            }
            jobFinished(params, false)
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters?): Boolean = false
}
