package com.borodutch.raincity

import android.Manifest
import android.annotation.SuppressLint
import android.app.Application
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Looper
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.maplibre.android.camera.CameraPosition
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.Point
import java.io.File
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** ASK = never asked (first launch), ON = we can locate, DENIED = no permission, OFF = permission but location is switched off. */
enum class Loc { ASK, ON, DENIED, OFF }

fun nowS() = System.currentTimeMillis() / 1000

/** Its own id, so the same text shown again restarts the timer. */
data class ToastMessage(val text: String, val id: Long = System.nanoTime())

class AppModel(app: Application, private val handle: SavedStateHandle) : AndroidViewModel(app) {
    private val prefs = app.getSharedPreferences("raincity", 0)
    private val lm = app.getSystemService(LocationManager::class.java)

    // Navigation and input survive rotation, folding and process death.
    var stopId by saved<String?>("stop", null); private set
    var searchOpen by saved("search", false)
    /** Whether the open search pane raises the keyboard: yes from the search field, no from the map button. */
    var focusSearch = true; private set
    fun openSearch() { focusSearch = true; searchOpen = true }
    fun openMap() { focusSearch = false; searchOpen = true }
    var query by saved("query", ""); private set

    /** A short message over the app (Send feedback's clipboard fallback); the UI clears it. */
    var toast by mutableStateOf<ToastMessage?>(null)
    var loc by mutableStateOf(Loc.ASK); private set
    var here by mutableStateOf<Location?>(null); private set

    /** Last nearby answer; on launch it's the persisted one, shown dimmed until [nearbyFresh]. */
    var nearby by mutableStateOf(prefs.getString("nearby", null)?.let { runCatching { Api.board(it, prefs.getLong("nearbyAt", 0)) }.getOrNull() }); private set
    var nearbyFresh by mutableStateOf(false); private set
    var nearbyFailed by mutableStateOf(false); private set
    var stop by mutableStateOf<Board?>(null); private set
    var stopHint by mutableStateOf<Stop?>(null); private set
    var stopFailed by mutableStateOf<String?>(null); private set
    var results by mutableStateOf<List<Stop>?>(null); private set
    var refreshing by mutableStateOf(false); private set
    var stopsGeo by mutableStateOf<FeatureCollection?>(null); private set

    /** Device seconds, bumped every 10 s so countdowns recompute between fetches. */
    var tick by mutableLongStateOf(nowS())
    var camera: CameraPosition? = null
    /** The map was panned by the rider or already centred on them: stop auto-centring. */
    var mapMoved = false
    val nearbyList = LazyListState()
    val stopList = LazyListState()
    val searchList = LazyListState()

    private var fetchedAt: Location? = null
    private var nearbyStarted = 0L
    private var nearbyJob: Job? = null
    private var stopJob: Job? = null
    private var searchJob: Job? = null
    private var mapStopsJob: Job? = null

    init { stopId?.let { loadStop(it) }; if (query.isNotBlank()) search(query) }

    fun checkLocation() {
        val ctx = getApplication<Application>()
        val granted = listOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION)
            .any { ctx.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        loc = when {
            !granted -> if (prefs.getBoolean("asked", false) || prefs.getBoolean("dismissed", false)) Loc.DENIED else Loc.ASK
            !enabled() -> Loc.OFF
            else -> Loc.ON
        }
    }

    private fun enabled() = if (android.os.Build.VERSION.SDK_INT >= 28) lm.isLocationEnabled
        else lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) || lm.isProviderEnabled(LocationManager.GPS_PROVIDER)

    val systemAsked get() = prefs.getBoolean("asked", false)
    fun markAsked() = prefs.edit().putBoolean("asked", true).apply()
    fun dismissLocation() { prefs.edit().putBoolean("dismissed", true).apply(); checkLocation() }

    // An object, not a lambda: before API 30 the other three callbacks are abstract and a lambda crashes on them.
    private val listener = object : LocationListener {
        override fun onLocationChanged(l: Location) = onFix(l)
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
        @Deprecated("API < 29") override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) {}
    }

    @SuppressLint("MissingPermission")
    fun startLocation() {
        checkLocation()
        if (loc != Loc.ON) return
        // Coarse/last-known first, then refine.
        lm.getProviders(true).mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }?.let(::onFix)
        for (p in listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER))
            runCatching { if (lm.isProviderEnabled(p)) lm.requestLocationUpdates(p, 5_000L, 10f, listener, Looper.getMainLooper()) }
    }

    fun stopLocation() = lm.removeUpdates(listener)

    private fun onFix(l: Location) {
        here = l
        if (fetchedAt.let { it == null || it.distanceTo(l) > 75 }) loadNearby(l)
    }

    /** Refreshes only what is on screen: one request. */
    fun refresh(user: Boolean = false) {
        val id = stopId
        if (id != null) return loadStop(id, user)
        val l = here ?: return
        if (user || System.currentTimeMillis() - nearbyStarted > 5_000) loadNearby(l, user)
    }

    private fun loadNearby(l: Location, user: Boolean = false) {
        fetchedAt = l
        nearbyStarted = System.currentTimeMillis()
        nearbyJob?.cancel()
        nearbyJob = viewModelScope.launch {
            if (user) refreshing = true
            try {
                val json = withContext(Dispatchers.IO) { Api.nearby("%.5f".format(java.util.Locale.US, l.latitude), "%.5f".format(java.util.Locale.US, l.longitude)) }
                val b = Api.board(json)
                nearby = b; nearbyFresh = true; nearbyFailed = false
                prefs.edit().putString("nearby", json).putLong("nearbyAt", b.at).apply()
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                android.util.Log.w("Raincity", "nearby", e)
                nearbyFailed = true
            } finally { if (user) refreshing = false }
        }
    }

    fun openStop(id: String, hint: Stop? = null) {
        if (stopId != id) {
            stop = null
            stopHint = hint ?: nearby?.lines?.firstOrNull { it.stop?.id == id }?.stop ?: results?.firstOrNull { it.id == id }
        }
        stopId = id
        loadStop(id)
    }

    fun closeStop() { stopId = null; stopJob?.cancel(); stopFailed = null; refresh() }

    private fun loadStop(id: String, user: Boolean = false) {
        stopJob?.cancel()
        stopJob = viewModelScope.launch {
            if (user) refreshing = true
            try {
                val b = Api.board(withContext(Dispatchers.IO) { Api.stop(id) })
                if (stopId == id) { stop = b; stopFailed = null }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                if (stopId == id) stopFailed = if (e.message == "HTTP 404") "unknown" else "offline"
            } finally { if (user) refreshing = false }
        }
    }

    /** Lines to show for the open stop: the real answer, else this stop's lines from nearby as a preview. */
    val stopLines get() = stop?.lines ?: nearby?.lines?.filter { it.stop?.id == stopId }.orEmpty()

    fun search(q: String) {
        query = q
        searchJob?.cancel()
        if (q.isBlank()) { results = null; return }
        searchJob = viewModelScope.launch {
            delay(150)
            runCatching { withContext(Dispatchers.IO) { Api.search(q.trim(), here?.latitude, here?.longitude) } }.onSuccess { results = it }
        }
    }

    fun closeSearch() { searchOpen = false; search("") }

    /** Every stop for the map, from the disk cache first, then revalidated with the ETag. */
    fun loadMapStops() {
        if (mapStopsJob != null) return
        mapStopsJob = viewModelScope.launch(Dispatchers.IO) {
            val file = File(getApplication<Application>().filesDir, "stops.json")
            if (file.exists()) runCatching { stopsGeo = geo(file.readText()) }
            runCatching {
                Api.allStops(prefs.getString("stopsEtag", null).takeIf { file.exists() })?.let { (etag, body) ->
                    stopsGeo = geo(body)
                    file.writeText(body)
                    prefs.edit().putString("stopsEtag", etag).apply()
                }
            }
            if (stopsGeo == null) mapStopsJob = null // retry next time the map shows
        }
    }

    private fun geo(json: String) = FeatureCollection.fromFeatures(Api.mapStops(json).map { s ->
        Feature.fromGeometry(Point.fromLngLat(s.lon, s.lat)).apply {
            addStringProperty("id", s.id); addStringProperty("name", s.name); addStringProperty("kind", s.kind)
        }
    })

    override fun onCleared() = stopLocation()

    private fun <T> saved(key: String, def: T) = object : ReadWriteProperty<Any?, T> {
        val state = mutableStateOf(handle.get<T>(key) ?: def)
        override fun getValue(thisRef: Any?, property: KProperty<*>) = state.value
        override fun setValue(thisRef: Any?, property: KProperty<*>, value: T) { state.value = value; handle[key] = value }
    }
}
