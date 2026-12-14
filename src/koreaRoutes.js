// Conservative coverage areas for the mainland, Jeju and offshore islands.
// Keep Tsushima and northern Kyushu on Google routing.
export function isKoreanRoutePoint({ lat, lng }) {
  return (lat >= 34.72 && lat <= 37.85 && lng >= 125.6 && lng <= 129.65)
    || (lat >= 33.95 && lat <= 34.72 && lng >= 125 && lng <= 128.83)
    || (lat >= 33.05 && lat <= 33.65 && lng >= 126.1 && lng <= 127.05)
    || (lat >= 37.85 && lat <= 38.32 && lng >= 127.05 && lng <= 129.45)
    || (lat >= 38.32 && lat <= 38.62 && lng >= 128.25 && lng <= 128.65)
    || (lat >= 37.2 && lat <= 37.6 && lng >= 130.75 && lng <= 131.9)
    || (lat >= 37.85 && lat <= 37.99 && lng >= 126.68 && lng <= 127.05)
    || (lat >= 37.99 && lat <= 38.15 && lng >= 126.88 && lng <= 127.05)
    || (lat >= 38.32 && lat <= 38.4 && lng >= 127.85 && lng <= 128.25)
    || (lat >= 38.32 && lat <= 38.34 && lng >= 127.1 && lng <= 127.35)
    || (lat >= 37.78 && lat <= 38.03 && lng >= 124.55 && lng <= 124.83)
    || (lat >= 34.56 && lat <= 35.16 && lng >= 125.12 && lng <= 125.6);
}

export function kakaoDirectionsURL(origin, destination, travelMode) {
  const mode = travelMode === 'WALKING' ? 'walk' : 'car';
  return 'https://map.kakao.com/link/by/' + mode
    + '/' + encodeURIComponent('출발') + ',' + origin.lat + ',' + origin.lng
    + '/' + encodeURIComponent('도착') + ',' + destination.lat + ',' + destination.lng;
}
