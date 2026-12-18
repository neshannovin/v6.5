package app.sohrabi

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import app.sohrabi.core.mobile.Mobile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/** One process-wide queue owns native lifecycle; bounded isolated probes never block Stop. */
object CoreRuntime {
    val io = Executors.newSingleThreadExecutor()
    // Every probe is a whole proxy instance in RAM: two at a time is plenty on a phone.
    val probes = Executors.newFixedThreadPool(2)
    // Accessed only on io. An old service must never stop its replacement.
    var serviceOwner: Any? = null
    // The tunnel may only run while the USER wants it. Stop clears this before
    // anything else; a stale/queued/system-recreated start can never reconnect.
    // Lives in memory on purpose: a killed process always comes back disconnected.
    @Volatile var wantConnected = false
    @Volatile var generation = 0
    private var initialised = false
    private const val PREFS = "sohrabi_native"

    /** Must be called on io, never on the Android main thread. */
    fun ensureInit(ctx: Context) {
        if (initialised) return
        val dataDir = ctx.filesDir
        copyRoutingAssets(ctx)
        // Optional signed list, verified by CI; absence is normal for offline builds.
        for (name in listOf("psiphon_servers.dat", "psiphon_servers.stamp")) {
            try {
                val target = File(dataDir, name)
                if (!target.exists()) {
                    ctx.assets.open("sohrabi/$name").use { input ->
                        val temporary = File(dataDir, "$name.tmp")
                        temporary.outputStream().use { output -> input.copyTo(output) }
                        if (!temporary.renameTo(target)) temporary.delete()
                    }
                }
            } catch (_: java.io.IOException) {
                // Optional asset is not shipped when its fetch step was unavailable.
            }
        }
        Mobile.configureNativeDir(ctx.applicationInfo.nativeLibraryDir)
        Mobile.init(dataDir.absolutePath)
        val internetGranted = ctx.checkSelfPermission(Manifest.permission.INTERNET) == PackageManager.PERMISSION_GRANTED
        val nativeDirReady = File(ctx.applicationInfo.nativeLibraryDir).isDirectory
        try {
            Mobile.logPlatform(
                "INFO",
                "Android core initialized; sdk=${Build.VERSION.SDK_INT}; abi=${Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"}; internetPermission=$internetGranted; nativeLibraryDirReady=$nativeDirReady",
            )
        } catch (_: Exception) { }
        initialised = true
    }

    private fun copyRoutingAssets(ctx: Context) {
        val names = listOf("geoip.dat", "geosite.dat", "rules-metadata.json")
        val backups = mutableMapOf<File, File>()
        val installed = mutableListOf<File>()
        try {
            // Stage both before touching a preceding install; this is pre-Mobile.init.
            for (name in names) {
                ctx.assets.open("xray/$name").use { input ->
                    File(ctx.filesDir, "$name.bundle-tmp").outputStream().use { output ->
                        input.copyTo(output)
                    }
                }
            }
            for (name in names) {
                val target = File(ctx.filesDir, name)
                if (target.exists()) {
                    val backup = File(ctx.filesDir, "$name.bundle-old")
                    check(!backup.exists() || backup.delete()) { "Cannot replace routing backup" }
                    check(target.renameTo(backup)) { "Cannot back up routing database" }
                    backups[target] = backup
                }
            }
            for (name in names) {
                val target = File(ctx.filesDir, name)
                check(File(ctx.filesDir, "$name.bundle-tmp").renameTo(target)) {
                    "Cannot install routing database"
                }
                installed.add(target)
            }
            backups.values.forEach { it.delete() }
        } catch (_: Exception) {
            installed.forEach { it.delete() }
            for ((target, backup) in backups) {
                if (!backup.renameTo(target)) {
                    // A partial pair must not look usable to Go; retain its .ir-only fallback.
                    File(ctx.filesDir, "geoip.dat").delete()
                    File(ctx.filesDir, "geosite.dat").delete()
                }
            }
            // Optional offline install: Go enables full geo rules only when BOTH files exist.
        } finally {
            names.forEach { File(ctx.filesDir, "$it.bundle-tmp").delete() }
        }
    }

    fun saveArgs(ctx: Context, args: StartArgs) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("last", args.toJson()).apply()
    }

    fun lastArgs(ctx: Context): StartArgs? =
        StartArgs.fromJson(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("last", null))
}

data class StartArgs(
    val profile: String,
    val mode: String,
    val splitMode: String,
    val apps: ArrayList<String>,
) {
    fun toJson(): String = JSONObject()
        .put("profile", profile).put("mode", mode).put("splitMode", splitMode)
        .put("apps", JSONArray(apps)).toString()

    companion object {
        fun fromJson(raw: String?): StartArgs? {
            if (raw.isNullOrEmpty()) return null
            return try {
                val o = JSONObject(raw)
                val arr = o.optJSONArray("apps") ?: JSONArray()
                val apps = ArrayList<String>()
                for (i in 0 until arr.length()) apps.add(arr.getString(i))
                StartArgs(o.getString("profile"), o.optString("mode", "vpn"),
                    o.optString("splitMode", "off"), apps)
            } catch (_: Exception) {
                null
            }
        }
    }
}
