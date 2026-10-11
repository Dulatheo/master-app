package kz.masterapp.android

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.MyLocation
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.*
import kz.masterapp.core.wireJson
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.math.*

/** Names are ordered ru, kk, en. Profiles store the Russian name. */
data class Place(val names: List<String>, val lat: Double, val lon: Double, val region: List<String>?) {
    val key: String get() = (region?.first() ?: "") + "/" + names[0]
}
data class Region(val names: List<String>, val places: List<Place>)
class Locations(val cities: List<Place>, val regions: List<Region>) {
    val all: List<Place> = (cities + regions.flatMap { it.places }).distinctBy { it.key }

    fun region(stored: String): Region? = normalize(stored).takeIf { it.isNotEmpty() }?.let { key -> regions.firstOrNull { r -> r.names.any { normalize(it) == key } } }

    fun display(city: String, region: String, language: String): String {
        val home = region(region)
        val place = home?.places?.firstOrNull { city in it.names } ?: cities.firstOrNull { city in it.names }
        val cityName = place?.let { name(it.names, language) } ?: city
        val regionName = home?.let { name(it.names, language) } ?: region
        return if (cityName.isBlank() || regionName.isBlank()) cityName.ifBlank { regionName } else "$cityName, $regionName"
    }

    fun search(query: String, places: List<Place> = all): List<Place> {
        val key = normalize(query)
        if (key.isEmpty()) return places
        return places.filter { p -> p.names.any { normalize(it).contains(key) } }
            .sortedWith(compareBy<Place> { p -> p.names.none { normalize(it).startsWith(key) } }.thenBy { it.names[0] })
    }

    sealed interface Detected
    data class FoundPlace(val place: Place) : Detected
    data class FoundRegion(val region: Region) : Detected

    /** Prefers the geocoder's locality, then the closest settlement, then the closest settlement's region. */
    fun detect(localities: List<String>, lat: Double, lon: Double): Detected? {
        val byDistance = all.map { it to distanceKm(it.lat, it.lon, lat, lon) }.sortedBy { it.second }
        for (locality in localities.map(::normalize).filter { it.isNotEmpty() }) {
            byDistance.firstOrNull { (p, _) -> p.names.any { normalize(it) == locality } }?.takeIf { it.second < 60 }?.let { return FoundPlace(it.first) }
        }
        val (closest, km) = byDistance.firstOrNull() ?: return null
        if (km < 15) return FoundPlace(closest)
        if (km < 150) closest.region?.let { region(it[0]) }?.let { return FoundRegion(it) }
        return null
    }

    companion object {
        @Volatile private var loaded: Locations? = null
        fun get(context: Context): Locations = loaded ?: synchronized(this) {
            loaded ?: parse(context.assets.open("locations.json").bufferedReader().use { it.readText() }).also { loaded = it }
        }
        fun parse(json: String): Locations {
            val root = wireJson.parseToJsonElement(json).jsonObject
            fun place(row: JsonElement, region: List<String>?): Place {
                val values = row.jsonArray.map { it.jsonPrimitive }
                return Place(values.filter { it.isString }.map { it.content }, values[3].double, values[4].double, region)
            }
            val regions = root.getValue("regions").jsonArray.map { item ->
                val names = item.jsonObject.getValue("name").jsonArray.map { it.jsonPrimitive.content }
                Region(names, item.jsonObject.getValue("places").jsonArray.map { place(it, names) })
            }
            val cities = root.getValue("cities").jsonArray.map { row ->
                val city = place(row, null)
                city.copy(region = regions.firstOrNull { r -> r.places.any { it.names[0] == city.names[0] } }?.names)
            }
            return Locations(cities, regions)
        }
        fun name(names: List<String>, language: String): String = names.getOrNull(when (language) { "ru" -> 0; "kk" -> 1; else -> 2 }) ?: names[0]
        fun normalize(value: String): String = value.lowercase(Locale.ROOT).replace('ё', 'е').trim()
        private fun distanceKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
            val dLat = Math.toRadians(lat2 - lat1); val dLon = Math.toRadians(lon2 - lon1)
            val a = sin(dLat / 2).pow(2) + cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) * sin(dLon / 2).pow(2)
            return 6371 * 2 * atan2(sqrt(a), sqrt(1 - a))
        }
    }
}

fun hasLocationPermission(context: Context) =
    ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

/** Coarse one-shot fix plus reverse geocoding; null when nothing usable is available. */
@SuppressLint("MissingPermission")
suspend fun detectLocation(context: Context): Locations.Detected? {
    if (!hasLocationPermission(context)) return null
    val manager = context.getSystemService(LocationManager::class.java) ?: return null
    val provider = listOf(LocationManager.NETWORK_PROVIDER, LocationManager.FUSED_PROVIDER, LocationManager.GPS_PROVIDER)
        .firstOrNull { runCatching { manager.isProviderEnabled(it) }.getOrDefault(false) }
    val location: Location = provider?.let { name ->
        withTimeoutOrNull(15_000) {
            if (Build.VERSION.SDK_INT >= 30) suspendCancellableCoroutine { continuation ->
                val signal = CancellationSignal()
                continuation.invokeOnCancellation { signal.cancel() }
                manager.getCurrentLocation(name, signal, ContextCompat.getMainExecutor(context)) { continuation.resume(it) }
            } else null
        } ?: manager.getLastKnownLocation(name)
    } ?: listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER, LocationManager.PASSIVE_PROVIDER)
        .firstNotNullOfOrNull { runCatching { manager.getLastKnownLocation(it) }.getOrNull() } ?: return null
    val localities = withContext(Dispatchers.IO) {
        if (!Geocoder.isPresent()) return@withContext emptyList()
        val geocoder = Geocoder(context, Locale.forLanguageTag("ru"))
        val address = if (Build.VERSION.SDK_INT >= 33) withTimeoutOrNull(10_000) {
            suspendCancellableCoroutine { continuation ->
                geocoder.getFromLocation(location.latitude, location.longitude, 1, object : Geocoder.GeocodeListener {
                    override fun onGeocode(addresses: MutableList<android.location.Address>) { continuation.resume(addresses.firstOrNull()) }
                    override fun onError(errorMessage: String?) { continuation.resume(null) }
                })
            }
        } else runCatching { @Suppress("DEPRECATION") geocoder.getFromLocation(location.latitude, location.longitude, 1)?.firstOrNull() }.getOrNull()
        listOfNotNull(address?.locality, address?.subLocality, address?.subAdminArea)
    }
    return Locations.get(context).detect(localities, location.latitude, location.longitude)
}

/** Searchable cities and regions; a region opens its towns and villages. */
@Composable fun LocationPicker(initialRegion: Region?, onDismiss: () -> Unit, onSelect: (Place) -> Unit) {
    val context = LocalContext.current
    val language = LocalLanguage.current
    val locations = remember { Locations.get(context) }
    var regionKey by rememberSaveable { mutableStateOf(initialRegion?.names?.first()) }
    var query by rememberSaveable { mutableStateOf("") }
    var status by remember { mutableStateOf<String?>(null) }
    var detecting by remember { mutableStateOf(false) }
    val region = regionKey?.let { locations.region(it) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) {
        if (attempt == 0) return@LaunchedEffect
        detecting = true; status = null
        when (val found = detectLocation(context)) {
            is Locations.FoundPlace -> onSelect(found.place)
            is Locations.FoundRegion -> { regionKey = found.region.names[0]; query = "" }
            null -> status = "location.notFound"
        }
        detecting = false
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) attempt++ else status = "location.denied"
    }
    val back = { if (region != null) { regionKey = null; query = "" } else onDismiss() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Soft) {
            BackHandler { back() }
            Column(Modifier.safeDrawingPadding().imePadding()) {
                ScreenHeader(region?.let { Locations.name(it.names, language) } ?: s("location.title"),
                    leading = { TextButton(back) { Text(s(if (region != null) "registration.back" else "registration.cancel")) } })
                OutlinedTextField(query, { if (it.length <= 100) query = it }, Modifier.fillMaxWidth().padding(horizontal = 20.dp).testTag("location-search"),
                    placeholder = { Text(s("location.searchPlaceholder")) }, singleLine = true, leadingIcon = { Icon(Icons.Rounded.Search, null) })
                LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    val typed = query.trim()
                    if (region == null && typed.isEmpty()) {
                        item {
                            LocationRow(s(if (detecting) "location.detecting" else "location.useCurrent"), status?.let { s(it) }, Modifier.testTag("location-detect"), enabled = !detecting,
                                icon = { if (detecting) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) else Icon(Icons.Rounded.MyLocation, null, tint = Green) }) {
                                if (hasLocationPermission(context)) attempt++ else permission.launch(Manifest.permission.ACCESS_COARSE_LOCATION)
                            }
                        }
                        item { SectionTitle(s("location.cities")) }
                        items(locations.cities, key = { "c" + it.key }) { place -> LocationRow(Locations.name(place.names, language)) { onSelect(place) } }
                        item { SectionTitle(s("location.regions")) }
                        items(locations.regions, key = { "r" + it.names[0] }) { r ->
                            LocationRow(Locations.name(r.names, language), modifier = Modifier.testTag("region-${r.names[0]}"), chevron = true) { regionKey = r.names[0] }
                        }
                    } else {
                        val matchingRegions = if (region == null) locations.regions.filter { r -> r.names.any { Locations.normalize(it).contains(Locations.normalize(typed)) } } else emptyList()
                        val places = locations.search(typed, region?.places ?: locations.all)
                        if (matchingRegions.isNotEmpty()) {
                            item { SectionTitle(s("location.regions")) }
                            items(matchingRegions, key = { "r" + it.names[0] }) { r ->
                                LocationRow(Locations.name(r.names, language), chevron = true) { regionKey = r.names[0]; query = "" }
                            }
                            item { SectionTitle(s("location.places")) }
                        }
                        items(places, key = { "p" + it.key }) { place ->
                            LocationRow(Locations.name(place.names, language), place.region?.takeIf { region == null }?.let { Locations.name(it, language) }) { onSelect(place) }
                        }
                        if (typed.isNotEmpty() && places.none { p -> p.names.any { Locations.normalize(it) == Locations.normalize(typed) } }) item {
                            LocationRow(s("location.useTyped", typed), modifier = Modifier.testTag("location-typed")) { onSelect(Place(listOf(typed, typed, typed), 0.0, 0.0, region?.names)) }
                        }
                        if (places.isEmpty() && matchingRegions.isEmpty()) item { Hint(s("location.noResults")) }
                    }
                }
            }
        }
    }
}

@Composable private fun SectionTitle(value: String) = Text(value, Modifier.padding(top = 12.dp, bottom = 4.dp), color = Muted, style = MaterialTheme.typography.labelLarge)

@Composable private fun LocationRow(title: String, subtitle: String? = null, modifier: Modifier = Modifier, enabled: Boolean = true, chevron: Boolean = false,
    icon: (@Composable () -> Unit)? = null, onClick: () -> Unit) {
    Surface(modifier.fillMaxWidth().clickable(enabled = enabled, onClick = onClick), shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surface) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            icon?.invoke()
            Column(Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.SemiBold)
                subtitle?.let { Text(it, color = Muted, style = MaterialTheme.typography.bodySmall) }
            }
            if (chevron) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Muted)
        }
    }
}
