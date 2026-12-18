package com.borodutch.raincity

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlin.math.roundToInt

data class Stop(val id: String, val code: String, val name: String, val lat: Double, val lon: Double, val kind: String, val dist: Int?, val routes: List<String>)
data class Dep(val t: Long, val live: Boolean)
data class Line(val route: String, val kind: String, val color: Int, val text: Int, val headsign: String, val deps: List<Dep>, val stop: Stop?)

/** One /api/nearby or /api/stops/{id} answer. [at] is the device clock (s) when it arrived, so `now - at` is the server clock offset. */
data class Board(val now: Long, val live: Long, val lines: List<Line>, val stops: List<Stop>, val stop: Stop?, val at: Long) {
    fun serverNow(deviceNow: Long = System.currentTimeMillis() / 1000) = deviceNow + (now - at)
}

object Api {
    fun nearby(lat: String, lon: String) = get("/api/nearby?lat=$lat&lon=$lon")
    fun stop(id: String) = get("/api/stops/${enc(id)}")
    fun search(q: String, lat: Double?, lon: Double?) =
        JSONObject(get("/api/search?q=${enc(q)}" + if (lat != null && lon != null) "&lat=$lat&lon=$lon" else "")).getJSONArray("stops").map(::stop)

    /** Every stop for the map: returns (etag, body), or null when [etag] is still current. */
    fun allStops(etag: String?): Pair<String, String>? {
        val c = open("/api/stops")
        if (etag != null) c.setRequestProperty("If-None-Match", etag)
        c.use { if (it.responseCode == 304) return null; return (it.getHeaderField("ETag") ?: "") to it.body() }
    }

    fun board(json: String, at: Long = System.currentTimeMillis() / 1000): Board {
        val o = JSONObject(json)
        return Board(o.getLong("now"), o.optLong("live"), o.getJSONArray("lines").map(::line),
            o.optJSONArray("stops")?.map(::stop) ?: emptyList(), o.optJSONObject("stop")?.let(::stop), at)
    }

    /** `[[id, name, lat, lon, kind], ...]` from /api/stops. */
    fun mapStops(json: String) = JSONObject(json).getJSONArray("stops").let { a ->
        List(a.length()) { a.getJSONArray(it).let { r -> MapStop(r.getString(0), r.getString(1), r.getDouble(2), r.getDouble(3), r.getString(4)) } }
    }

    private fun line(o: JSONObject) = Line(o.getString("route"), o.getString("kind"), color(o.optString("color"), 0xFF2B3440.toInt()),
        color(o.optString("text"), -1), o.getString("headsign"), o.getJSONArray("deps").map { Dep(it.getLong("t"), it.optBoolean("live")) },
        o.optJSONObject("stop")?.let(::stop))

    private fun stop(o: JSONObject) = Stop(o.getString("id"), o.optString("code"), o.getString("name"), o.getDouble("lat"), o.getDouble("lon"),
        o.optString("kind", "bus"), if (o.has("dist")) o.getInt("dist") else null,
        o.optJSONArray("routes")?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList())

    private fun color(s: String, fallback: Int) = runCatching { android.graphics.Color.parseColor(s) }.getOrDefault(fallback)
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    private fun open(path: String) = (URL(BuildConfig.API + path).openConnection() as HttpURLConnection).apply { connectTimeout = 8000; readTimeout = 10000 }
    private fun get(path: String) = open(path).use {
        if (it.responseCode !in 200..299) throw java.io.IOException("HTTP ${it.responseCode}")
        it.body()
    }
    private fun HttpURLConnection.body() = inputStream.bufferedReader().use { it.readText() }
    private inline fun <T> HttpURLConnection.use(f: (HttpURLConnection) -> T) = try { f(this) } finally { disconnect() }
    private fun <T> JSONArray.map(f: (JSONObject) -> T) = List(length()) { f(getJSONObject(it)) }
}

data class MapStop(val id: String, val name: String, val lat: Double, val lon: Double, val kind: String)

/** Text rules from SPEC "Line row". */
object Fmt {
    private val direction = Regex("^(North|South|East|West)bound ")
    fun place(name: String) = name.replace(direction, "")
    fun near(name: String) = place(name).replace(" @ ", " & ")
    fun dist(m: Int) = if (m < 1000) "$m m" else "%.1f km".format(m / 1000.0)
    fun badge(route: String) = when {
        route.endsWith(" Line") -> route.removeSuffix(" Line")
        route == "West Coast Express" -> "WCE"
        else -> route
    }
    fun minutes(t: Long, now: Long) = ((t - now) / 60.0).roundToInt()
}
