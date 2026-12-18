package app.sohrabi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import app.sohrabi.core.mobile.Mobile
import org.json.JSONObject

/**
 * Device traffic: TUN -> Go tun2socks -> local SOCKS.
 * The retained TUN keeps routes installed if native startup fails (a fail-closed sink until Stop).
 * IPv6 ::/0 capture is mandatory; keep Go's blockIPv6 guard on for a literal IPv6 sink.
 *
 * Upstream engine/Aether sockets belong to our excluded UID. This is NOT perfect lockdown:
 * our own UID, split-excluded apps and proxy-only mode are outside this VPN. Android's user-set
 * always-on lockdown may also block excluded-UID upstream sockets on some devices.
 */
class SohrabiVpnService : VpnService() {
    private val main = Handler(Looper.getMainLooper())
    private var netCallback: ConnectivityManager.NetworkCallback? = null
    private var tun: ParcelFileDescriptor? = null // accessed only on CoreRuntime.io
    private var underlying: Network? = null
    private var linkSignature = ""
    @Volatile private var destroyed = false
    @Volatile private var currentArgs: StartArgs? = null
    @Volatile private var failureText: String? = null

    private val ticker = object : Runnable {
        override fun run() {
            if (destroyed) return
            CoreRuntime.io.execute {
                if (destroyed || CoreRuntime.serviceOwner !== this@SohrabiVpnService) return@execute
                val text = failureText ?: statusText()
                main.post {
                    if (!destroyed) {
                        updateNotification(text)
                        // 5 s is plenty for a notification; fewer wakeups = less battery.
                        main.postDelayed(this, 5000)
                    }
                }
            }
        }
    }

    private val networkRefresh = Runnable {
        CoreRuntime.io.execute {
            if (!destroyed && running && CoreRuntime.serviceOwner === this) refreshUnderlying()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Android requires this before any potentially blocking native/disk work.
        startForegroundCompat(buildNotification(getString(R.string.sohrabi_connecting_text)))
        if (intent?.action == ACTION_STOP) {
            CoreRuntime.wantConnected = false
            CoreRuntime.generation++
            running = false
            stopSelf()
            return START_NOT_STICKY
        }
        // A null intent means the system recreated us after a process kill. The
        // tunnel must NEVER come back on its own: only an explicit user start
        // (button, tile or notification) may connect.
        if (intent == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        val gen = intent.getIntExtra(EXTRA_GEN, -1)
        if (!CoreRuntime.wantConnected || gen != CoreRuntime.generation) {
            running = false
            stopSelf(startId)
            return START_NOT_STICKY
        }
        // Also let the QS tile stop a launch that is still waiting for its native listener.
        running = true
        val rawArgs = intent?.getStringExtra(EXTRA_ARGS)
        CoreRuntime.io.execute {
            if (destroyed || !CoreRuntime.wantConnected || gen != CoreRuntime.generation) return@execute
            val args = StartArgs.fromJson(rawArgs)
            if (args == null) {
                main.post { stopSelf(startId) }
            } else {
                launch(args, gen)
            }
        }
        return START_NOT_STICKY
    }

    private fun launch(args: StartArgs, gen: Int) {
        fun stale() = destroyed || !CoreRuntime.wantConnected || CoreRuntime.generation != gen
        CoreRuntime.serviceOwner = this
        failureText = null
        lastFailure = null
        currentArgs = args
        try {
            CoreRuntime.ensureInit(applicationContext)
            Mobile.logPlatform(
                "INFO",
                "Android service launch; sdk=${Build.VERSION.SDK_INT}; abi=${Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"}; mode=${args.mode}; split=${args.splitMode}",
            )
            require(args.mode == "vpn" || args.mode == "proxy") { "Invalid mode" }
            Mobile.stop()
            if (stale()) { running = false; return }
            CoreRuntime.saveArgs(applicationContext, args)
            if (args.mode == "vpn") {
                check(prepare(this) == null) { "VPN permission was revoked" }
                val builder = Builder()
                    .setSession(getString(R.string.sohrabi_app_name))
                    .setMtu(MTU)
                    .addAddress("172.19.0.1", 30)
                    .addRoute("0.0.0.0", 0)
                    // A virtual DNS address, reached only through the TUN/Go DNS handler.
                    .addDnsServer("172.19.0.2")
                    .addAddress("fdfe:dcba:9876::1", 126)
                    .addRoute("::", 0)
                // No allowBypass, no allowFamily(AF_INET6), no swallowed IPv6 setup exception.
                applySplit(builder, args)
                if (Build.VERSION.SDK_INT >= 29) builder.setMetered(false)
                val previousTun = tun
                tun = builder.establish() ?: error("VPN permission was revoked")
                Mobile.logPlatform("INFO", "Android TUN interface established; IPv4 and IPv6 default routes installed")
                // Android replaces the old interface atomically. Do not remove routes first.
                try { previousTun?.close() } catch (_: java.io.IOException) { }
                // Keep one Java-owned descriptor as a sink. Go owns the duplicate on ALL paths,
                // including parse/start failures; Stop closes only Go's copy.
                val nativeFd = ParcelFileDescriptor.dup(tun!!.fileDescriptor).detachFd()
                Mobile.startVPN(args.profile, nativeFd.toLong(), MTU.toLong())
                Mobile.logPlatform("INFO", "Android tun2socks bridge attached to the local SOCKS listener")
            } else {
                closeTun()
                Mobile.startProxy(args.profile)
                Mobile.logPlatform("INFO", "Android local proxy mode started")
            }
            if (stale()) {
                // The user pressed Disconnect while we were still starting.
                Mobile.stop()
                closeTun()
                running = false
                return
            }
            running = true
            main.post {
                if (!destroyed) {
                    registerNetworkWatch()
                    main.removeCallbacks(ticker)
                    main.post(ticker)
                }
            }
        } catch (error: Exception) {
            // Remove the full profile before recording the exception. The support
            // bundle also redacts URLs, IPs, UUIDs and known credentials.
            val safeError = safeNativeError(error, args)
            Log.e(TAG, safeError)
            try { Mobile.logPlatform("ERROR", safeError) } catch (_: Exception) { }
            try { Mobile.stop() } catch (_: Exception) { }
            failureText = safeError
            lastFailure = safeError
            // Fail-closed (keep the TUN as a sink) ONLY when the profile asks for a
            // kill switch. Otherwise a failed start must release everything, so the
            // phone is never left offline by a tunnel that never came up.
            val keepSink = try { JSONObject(args.profile).optBoolean("killSwitch", false) } catch (_: Exception) { false }
            if (!keepSink) closeTun()
            running = tun != null
            main.post {
                if (!destroyed) {
                    updateNotification(safeError)
                    if (tun == null) stopSelf()
                }
            }
        }
    }

    private fun safeNativeError(error: Exception, args: StartArgs): String {
        var detail = error.message.orEmpty()
        if (args.profile.isNotEmpty()) detail = detail.replace(args.profile, "[profile redacted]")
        detail = detail.replace(
            Regex("""(?i)\b(?:https?|vmess|vless|trojan|ss|socks5?|hy2|wireguard|aether)://[^\s"<>]+"""),
            "[link redacted]",
        )
        detail = detail.replace(
            Regex("""(?i)(password|passwd|token|secret|uuid|privatekey|key)\s*[:=]\s*[^,\s]+"""),
            "\$1=[redacted]",
        )
        detail = detail.take(220)
        return "Android startup failed (${error.javaClass.simpleName})" +
            if (detail.isBlank()) ": no additional detail" else ": $detail"
    }

    private fun applySplit(builder: Builder, args: StartArgs) {
        require(args.splitMode in listOf("off", "include", "exclude")) { "Invalid split mode" }
        if (args.splitMode == "include") {
            val packages = args.apps.distinct().filter { it != packageName }
            require(packages.isNotEmpty()) { "Select at least one other application" }
            // Fail instead of silently routing a different set when a package was uninstalled.
            for (pkg in packages) builder.addAllowedApplication(pkg)
        } else {
            // Needed until every Go/Rust/child-process upstream socket supports VpnService.protect.
            builder.addDisallowedApplication(packageName)
            if (args.splitMode == "exclude") {
                for (pkg in args.apps.distinct().filter { it != packageName }) {
                    builder.addDisallowedApplication(pkg)
                }
            }
        }
    }

    private fun registerNetworkWatch() {
        if (netCallback != null || destroyed) return
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = scheduleNetworkRefresh()
            override fun onLost(network: Network) = scheduleNetworkRefresh()
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = scheduleNetworkRefresh()
            override fun onLinkPropertiesChanged(network: Network, props: LinkProperties) = scheduleNetworkRefresh()
        }
        // Watching the VPN as the default network causes recursive reconnects. Watch only underlay.
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN).build()
        try {
            cm.registerNetworkCallback(request, cb)
            netCallback = cb
            scheduleNetworkRefresh()
        } catch (_: Exception) {
            Log.w(TAG, "Physical network callback unavailable")
        }
    }

    private fun scheduleNetworkRefresh() {
        main.post {
            if (!destroyed) {
                main.removeCallbacks(networkRefresh)
                main.postDelayed(networkRefresh, 400)
            }
        }
    }

    private fun refreshUnderlying() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val candidates = cm.allNetworks.mapNotNull { network ->
            val caps = cm.getNetworkCapabilities(network) ?: return@mapNotNull null
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return@mapNotNull null
            val score = (if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) 4 else 0) +
                (if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)) 2 else 0)
            Pair(network, score)
        }
        val next = candidates.maxByOrNull { it.second }?.first
        val props = next?.let { cm.getLinkProperties(it) }
        val signature = "${props?.interfaceName}|${props?.linkAddresses}|${props?.dnsServers}"
        if (next == underlying && signature == linkSignature) return
        underlying = next
        linkSignature = signature
        if (currentArgs?.mode == "vpn") {
            try { setUnderlyingNetworks(next?.let { arrayOf(it) }) } catch (_: Exception) { }
        }
        val networkLabel = when {
            next == null -> "none"
            cm.getNetworkCapabilities(next)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true -> "wifi"
            cm.getNetworkCapabilities(next)?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true -> "cellular"
            cm.getNetworkCapabilities(next)?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true -> "ethernet"
            else -> "other"
        }
        val validated = next?.let { cm.getNetworkCapabilities(it)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) } == true
        try { Mobile.logPlatform(if (next == null) "WARN" else "INFO", "Android underlay changed: $networkLabel; validated=$validated") } catch (_: Exception) { }
        try { Mobile.networkChanged() } catch (_: Exception) {
            Log.w(TAG, "Native network-change notification failed")
        }
    }

    private fun unregisterNetworkWatch() {
        val cb = netCallback ?: return
        netCallback = null
        try {
            (getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).unregisterNetworkCallback(cb)
        } catch (_: Exception) { }
    }

    private fun closeTun() {
        try { tun?.close() } catch (_: java.io.IOException) { }
        tun = null
    }

    override fun onRevoke() {
        // Android revokes routing independently; no native work on the binder/main thread.
        stopSelf()
        super.onRevoke()
    }

    override fun onDestroy() {
        destroyed = true
        main.removeCallbacksAndMessages(null)
        unregisterNetworkWatch()
        CoreRuntime.io.execute {
            if (CoreRuntime.serviceOwner === this) {
                try { Mobile.stop() } catch (_: Exception) { }
                closeTun()
                CoreRuntime.serviceOwner = null
                running = false
                lastFailure = null
            } else {
                closeTun()
            }
        }
        // minSdk >= 29: the non-deprecated removal form is always available.
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun ensureChannel() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL) == null) {
            val ch = NotificationChannel(CHANNEL, getString(R.string.sohrabi_app_name),
                NotificationManager.IMPORTANCE_LOW)
            ch.setShowBadge(false)
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(text: String): Notification {
        ensureChannel()
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), flags)
        val stop = PendingIntent.getService(this, 1,
            Intent(this, SohrabiVpnService::class.java).setAction(ACTION_STOP), flags)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_sohrabi_tile)
            .setContentTitle(getString(R.string.sohrabi_app_name))
            .setContentText(text).setOngoing(true).setContentIntent(open)
            .addAction(Notification.Action.Builder(null, getString(R.string.sohrabi_stop), stop).build())
            .build()
    }

    /** Called only on the native queue, not by the main-thread notification ticker. */
    private fun statusText(): String = try {
        val st = JSONObject(Mobile.status())
        when (st.optString("state")) {
            "connected" -> "↓ ${rate(st.optDouble("downRate", 0.0))}  ↑ ${rate(st.optDouble("upRate", 0.0))}"
            "reconnecting" -> getString(R.string.sohrabi_reconnecting_text)
            "error" -> getString(R.string.sohrabi_error_text)
            else -> getString(R.string.sohrabi_connecting_text)
        }
    } catch (_: Exception) { getString(R.string.sohrabi_connecting_text) }

    private fun updateNotification(text: String) {
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, buildNotification(text))
        } catch (_: SecurityException) { }
    }

    private fun rate(bps: Double): String = when {
        bps >= 1024 * 1024 -> String.format("%.1f MB/s", bps / (1024 * 1024))
        bps >= 1024 -> String.format("%.0f KB/s", bps / 1024)
        else -> String.format("%.0f B/s", bps)
    }

    private fun startForegroundCompat(n: Notification) {
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else startForeground(NOTIFICATION_ID, n)
    }

    companion object {
        private const val TAG = "SohrabiVpn"
        private const val CHANNEL = "sohrabi_tunnel"
        private const val NOTIFICATION_ID = 7
        private const val MTU = 1500
        const val ACTION_START = "app.sohrabi.START"
        const val ACTION_STOP = "app.sohrabi.STOP"
        const val EXTRA_ARGS = "args"
        const val EXTRA_GEN = "gen"
        @Volatile var running = false
            private set
        @Volatile private var lastFailure: String? = null

        /** Called on CoreRuntime.io. Surface platform failures even if Go returned to idle. */
        fun statusJSON(): String {
            val status = JSONObject(Mobile.status())
            lastFailure?.let {
                status.put("state", "error")
                status.put("error", it)
            }
            return status.toString()
        }

        fun start(ctx: Context, args: StartArgs) {
            CoreRuntime.wantConnected = true
            val gen = ++CoreRuntime.generation
            val intent = Intent(ctx, SohrabiVpnService::class.java).setAction(ACTION_START)
                .putExtra(EXTRA_ARGS, args.toJson()).putExtra(EXTRA_GEN, gen)
            ctx.startForegroundService(intent)
        }

        fun stop(ctx: Context) {
            // Intent first: from this line on nothing may (re)connect.
            CoreRuntime.wantConnected = false
            CoreRuntime.generation++
            running = false
            // stopService also stops a start-in-flight; never invoke Go synchronously here.
            ctx.stopService(Intent(ctx, SohrabiVpnService::class.java))
        }
    }
}
