package kz.masterapp.core

/** Allocate separate lanes to overlapping intervals, including transitively overlapping groups. */
data class Lane(val event: Event, val index: Int, val count: Int)
fun timelineLanes(events: List<Event>): List<Lane> {
    val sorted = events.filter { it.active }.sortedBy { instant(it.start) }
    val result = mutableListOf<Lane>()
    val group = mutableListOf<Event>()
    fun flush() {
        val ends = mutableListOf<java.time.Instant>()
        val allocated = group.map { event ->
            val lane = ends.indexOfFirst { it <= instant(event.start) }.let { if (it < 0) ends.size else it }
            if (lane == ends.size) ends.add(instant(event.end)) else ends[lane] = instant(event.end)
            event to lane
        }
        result += allocated.map { Lane(it.first, it.second, ends.size) }; group.clear()
    }
    var latest: java.time.Instant? = null
    for (event in sorted) {
        if (latest != null && instant(event.start) >= latest) { flush(); latest = null }
        group += event
        latest = maxOf(latest ?: instant(event.end), instant(event.end))
    }
    flush()
    return result
}
