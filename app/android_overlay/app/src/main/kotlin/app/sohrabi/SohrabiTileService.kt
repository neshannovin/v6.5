package app.sohrabi

import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** One-swipe connect/disconnect; settings/native reads stay off the main thread. */
class SohrabiTileService : TileService() {
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var disposed = false

    override fun onStartListening() {
        super.onStartListening()
        refresh()
    }

    override fun onClick() {
        super.onClick()
        if (SohrabiVpnService.running) {
            SohrabiVpnService.stop(this)
            main.postDelayed({ refresh() }, 500)
            return
        }
        val ctx = applicationContext
        CoreRuntime.io.execute {
            val args = CoreRuntime.lastArgs(ctx)
            main.post {
                if (!disposed) {
                    if (args == null || (args.mode == "vpn" && VpnService.prepare(this) != null)) {
                        openApp()
                    } else {
                        try { SohrabiVpnService.start(this, args) } catch (_: IllegalStateException) { openApp() }
                    }
                    main.postDelayed({ refresh() }, 700)
                }
            }
        }
    }

    private fun openApp() {
        val intent = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) {
            val pi = PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
            startActivityAndCollapse(pi)
        } else {
            // PendingIntent overload starts at API 34; remove fallback when minSdk reaches 34.
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun refresh() {
        if (disposed) return
        val tile = qsTile ?: return
        tile.state = if (SohrabiVpnService.running) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = getString(R.string.sohrabi_app_name)
        tile.updateTile()
    }

    override fun onDestroy() {
        disposed = true
        main.removeCallbacksAndMessages(null)
        super.onDestroy()
    }
}
