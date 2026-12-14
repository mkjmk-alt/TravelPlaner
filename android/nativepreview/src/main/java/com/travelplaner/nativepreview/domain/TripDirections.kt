package com.travelplaner.nativepreview.domain

import java.net.URLEncoder

// Keep nearby Japanese islands on Google Maps.
internal fun Coordinate.usesKoreanDirections(): Boolean =
    latitude in 34.72..37.85 && longitude in 125.6..129.65 ||
    latitude in 33.95..34.72 && longitude in 125.0..128.83 ||
    latitude in 33.05..33.65 && longitude in 126.1..127.05 ||
    latitude in 37.85..38.32 && longitude in 127.05..129.45 ||
    latitude in 38.32..38.62 && longitude in 128.25..128.65 ||
    latitude in 37.2..37.6 && longitude in 130.75..131.9 ||
    latitude in 37.85..37.99 && longitude in 126.68..127.05 ||
    latitude in 37.99..38.15 && longitude in 126.88..127.05 ||
    latitude in 38.32..38.4 && longitude in 127.85..128.25 ||
    latitude in 38.32..38.34 && longitude in 127.1..127.35 ||
    latitude in 37.78..38.03 && longitude in 124.55..124.83 ||
    latitude in 34.56..35.16 && longitude in 125.12..125.6

data class TripDirections(val origin: MapMarker, val destination: MapMarker, val domestic: Boolean) {
    fun link(walking: Boolean): String {
        val from = origin.coordinate
        val to = destination.coordinate
        val start = "${from.latitude},${from.longitude}"
        val end = "${to.latitude},${to.longitude}"
        if (domestic) {
            val mode = if (walking) "walk" else "car"
            val departure = URLEncoder.encode("출발", "UTF-8")
            val arrival = URLEncoder.encode("도착", "UTF-8")
            return "https://map.kakao.com/link/by/$mode/$departure,$start/$arrival,$end"
        }
        val mode = if (walking) "walking" else "driving"
        return "https://www.google.com/maps/dir/?api=1&origin=$start&destination=$end&travelmode=$mode"
    }
}

fun MapProjection.directionsForDay(day: Int): List<TripDirections> =
    routes.filter { it.day == day }.flatMap { route ->
        route.markers.zipWithNext().mapNotNull { (from, to) ->
            val domestic = from.coordinate.usesKoreanDirections()
            if (from.coordinate == to.coordinate || domestic != to.coordinate.usesKoreanDirections()) null
            else TripDirections(from, to, domestic)
        }
    }
