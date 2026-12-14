package com.travelplaner.nativepreview

import com.travelplaner.nativepreview.domain.*
import org.junit.Assert.*
import org.junit.Test

class TripDirectionsTest {
    @Test fun classifiesOffshoreIslandsAndNorthernDomesticStops() {
        val domestic = listOf(
            37.97 to 124.68, 37.83 to 124.71, 34.69 to 125.2, 34.88 to 125.41,
            37.24 to 131.87, 37.49 to 130.9, 33.117 to 126.27, 33.96 to 126.3,
            37.91 to 126.75, 38.37 to 128.16, 38.58 to 128.37
        )
        domestic.forEach { (lat, lng) -> assertTrue(Coordinate(lat, lng).usesKoreanDirections()) }
        listOf(34.7 to 129.4, 33.59 to 130.4, 37.97 to 126.55).forEach { (lat, lng) ->
            assertFalse(Coordinate(lat, lng).usesKoreanDirections())
        }
    }

    @Test fun usesDayOrderAndKeepsDomesticAndOverseasDirectionsSeparate() {
        fun stop(lat: Double, lng: Double) =
            MapMarker(lat.toString(), Coordinate(lat, lng), "개인 메모", MapMarker.Kind.Day(1))
        val first = stop(37.5759, 126.9768)
        val second = stop(37.572, 126.975)
        val japan = stop(34.65, 129.46)
        val projection = MapProjection(emptyList(), 0, listOf(
            MapRoute(1, listOf(first, first, second, japan)),
            MapRoute(2, listOf(japan, stop(43.06, 141.35)))
        ))
        val domestic = projection.directionsForDay(1).single()
        assertTrue(domestic.link(true).startsWith("https://map.kakao.com/link/by/walk/"))
        assertTrue(domestic.link(false).contains("/car/"))
        assertTrue(domestic.link(true).endsWith(",37.572,126.975"))
        assertFalse(domestic.link(true).contains(first.label))
        val overseas = projection.directionsForDay(2).single()
        assertTrue(overseas.link(true).endsWith("travelmode=walking"))
        assertTrue(overseas.link(false).endsWith("travelmode=driving"))
        assertTrue(projection.directionsForDay(0).isEmpty())
    }
}
