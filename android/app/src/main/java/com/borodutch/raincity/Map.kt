package com.borodutch.raincity

import android.graphics.RectF
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression.*
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.PropertyFactory.*
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Point

private val DOWNTOWN = LatLng(49.2827, -123.1207)

/** Stops map: every stop as an accent ring on a surface fill at every zoom (rail stations bigger), the rider in blue,
 * and the open stop as a filled accent dot. Tap a dot to open it. */
@Composable
fun StopMap(vm: AppModel, modifier: Modifier) {
    val ctx = LocalContext.current
    val t = T
    val owner = LocalLifecycleOwner.current
    val view = remember { MapLibre.getInstance(ctx); MapView(ctx).apply { onCreate(null) } }
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    var style by remember { mutableStateOf<Style?>(null) }

    DisposableEffect(owner) {
        val o = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_START -> view.onStart()
                Lifecycle.Event.ON_RESUME -> view.onResume()
                Lifecycle.Event.ON_PAUSE -> view.onPause()
                Lifecycle.Event.ON_STOP -> view.onStop()
                else -> Unit
            }
        }
        owner.lifecycle.addObserver(o)
        onDispose {
            owner.lifecycle.removeObserver(o)
            if (owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) view.onPause()
            if (owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) view.onStop()
            view.onDestroy()
        }
    }

    LaunchedEffect(Unit) {
        vm.loadMapStops()
        view.getMapAsync { m ->
            m.uiSettings.apply {
                isLogoEnabled = false; isAttributionEnabled = false; isCompassEnabled = false
                isRotateGesturesEnabled = false; isTiltGesturesEnabled = false
            }
            m.cameraPosition = vm.camera ?: CameraPosition.Builder()
                .target(vm.here?.let { LatLng(it.latitude, it.longitude) } ?: DOWNTOWN).zoom(if (vm.here != null) 15.0 else 13.0).build()
            m.addOnCameraIdleListener { vm.camera = m.cameraPosition }
            m.addOnCameraMoveStartedListener { if (it == MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) vm.mapMoved = true }
            m.addOnMapClickListener { p ->
                val pt = m.projection.toScreenLocation(p)
                val r = 22 * ctx.resources.displayMetrics.density // 44 dp target, as on iOS and the web on touch screens
                // Nearest dot to the finger; a station wins over a platform or bus stop drawn on top of it.
                val f = m.queryRenderedFeatures(RectF(pt.x - r, pt.y - r, pt.x + r, pt.y + r), "rail", "bus").minByOrNull { f ->
                    val q = (f.geometry() as? Point)?.let { m.projection.toScreenLocation(LatLng(it.latitude(), it.longitude())) }
                    (if (f.getStringProperty("kind") == "rail") 0f else r * r) + (q?.let { (it.x - pt.x) * (it.x - pt.x) + (it.y - pt.y) * (it.y - pt.y) } ?: 0f)
                } ?: return@addOnMapClickListener false
                val g = f.geometry() as? Point
                vm.openStop(f.getStringProperty("id"), Stop(f.getStringProperty("id"), "", f.getStringProperty("name"), g?.latitude() ?: 0.0,
                    g?.longitude() ?: 0.0, f.getStringProperty("kind"), null, emptyList()))
                true
            }
            map = m
        }
    }

    // Style per theme; sources and layers are re-added on every style load.
    LaunchedEffect(map, t.dark) {
        val m = map ?: return@LaunchedEffect
        style = null
        m.setStyle(Style.Builder().fromUri(if (t.dark) "https://tiles.openfreemap.org/styles/dark" else "https://tiles.openfreemap.org/styles/positron")) { s ->
            s.addSource(GeoJsonSource("stops"))
            s.addSource(GeoJsonSource("me"))
            s.addSource(GeoJsonSource("sel"))
            val ink = t.ink.toArgb(); val surface = t.surface.toArgb(); val accent = t.accent.toArgb()
            s.addLayer(CircleLayer("bus", "stops").withFilter(eq(get("kind"), literal("bus"))).withProperties(
                circleRadius(interpolate(linear(), zoom(), stop(10, 1.5f), stop(13, 2.5f), stop(17, 5.5f))),
                circleColor(surface), circleStrokeColor(accent), circleStrokeWidth(interpolate(linear(), zoom(), stop(10, 1f), stop(14, 2f)))))
            s.addLayer(CircleLayer("rail", "stops").withFilter(neq(get("kind"), literal("bus"))).withProperties(
                circleRadius(interpolate(linear(), zoom(), stop(11, 3.5f), stop(16, 7f))),
                circleColor(surface), circleStrokeColor(accent), circleStrokeWidth(2.5f)))
            s.addLayer(SymbolLayer("rail-name", "stops").withFilter(eq(get("kind"), literal("rail"))).withProperties(
                textField(get("name")), textFont(arrayOf("Noto Sans Regular")), textSize(11.5f), textColor(ink), textHaloColor(surface), textHaloWidth(1.5f),
                textAnchor("top"), textOffset(arrayOf(0f, 0.9f)), textOptional(true)).apply { minZoom = 13f })
            // The rider is blue, as on iOS and the web: an accent dot now means the selected stop.
            val me = android.graphics.Color.parseColor("#2F7DF6")
            s.addLayer(CircleLayer("me-halo", "me").withProperties(circleRadius(16f), circleColor(me), circleOpacity(0.16f)))
            s.addLayer(CircleLayer("me", "me").withProperties(circleRadius(6.5f), circleColor(me), circleStrokeColor(surface), circleStrokeWidth(2.5f)))
            s.addLayer(CircleLayer("sel-halo", "sel").withProperties(circleRadius(18f), circleColor(accent), circleOpacity(0.16f)))
            s.addLayer(CircleLayer("sel", "sel").withProperties(circleRadius(8f), circleColor(accent), circleStrokeColor(surface), circleStrokeWidth(3f)))
            s.addLayer(SymbolLayer("sel-name", "sel").withProperties(textField(get("name")), textFont(arrayOf("Noto Sans Bold")), textSize(13f),
                textColor(ink), textHaloColor(surface), textHaloWidth(2f), textAnchor("top"), textOffset(arrayOf(0f, 1.3f)), textMaxWidth(12f)))
            style = s
        }
    }

    val geo = vm.stopsGeo
    LaunchedEffect(style, geo) { if (geo != null) style?.getSourceAs<GeoJsonSource>("stops")?.setGeoJson(geo) }

    val here = vm.here
    LaunchedEffect(style, here) {
        val s = style ?: return@LaunchedEffect
        here?.let { s.getSourceAs<GeoJsonSource>("me")?.setGeoJson(Point.fromLngLat(it.longitude, it.latitude)) }
    }
    // First fix, unless the rider already panned: go to the rider.
    LaunchedEffect(map, here != null) {
        val m = map ?: return@LaunchedEffect
        if (here != null && !vm.mapMoved && vm.stopId == null) {
            vm.mapMoved = true
            m.cameraPosition = CameraPosition.Builder().target(LatLng(here.latitude, here.longitude)).zoom(15.0).build()
        }
    }

    val sel = vm.stop?.stop ?: vm.stopHint?.takeIf { it.id == vm.stopId && it.lat != 0.0 }
    LaunchedEffect(style, sel?.id, vm.stopId) {
        val s = style ?: return@LaunchedEffect
        val src = s.getSourceAs<GeoJsonSource>("sel") ?: return@LaunchedEffect
        if (sel == null || vm.stopId == null) { src.setGeoJson(org.maplibre.geojson.FeatureCollection.fromFeatures(emptyList())); return@LaunchedEffect }
        src.setGeoJson(org.maplibre.geojson.Feature.fromGeometry(Point.fromLngLat(sel.lon, sel.lat)).apply { addStringProperty("name", Fmt.place(sel.name)) })
        map?.animateCamera(CameraUpdateFactory.newLatLngZoom(LatLng(sel.lat, sel.lon), maxOf(map!!.cameraPosition.zoom, 15.0)), 200)
    }

    Box(modifier) {
        AndroidView({ view }, Modifier.matchParentSize())
        val uri = LocalUriHandler.current
        Text("© OpenFreeMap © OpenMapTiles © OpenStreetMap", Modifier.align(Alignment.BottomEnd).windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom)).padding(6.dp)
            .clip(RoundedCornerShape(6.dp)).background(t.surface.copy(alpha = 0.85f)).clickable { uri.openUri("https://www.openstreetmap.org/copyright") }
            .padding(horizontal = 6.dp, vertical = 3.dp), color = t.muted, fontSize = 10.sp)
    }
}
