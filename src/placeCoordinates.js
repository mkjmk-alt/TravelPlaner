import { getRoutePoint } from './itineraryRoutes.js';
import { getGooglePlaceID } from './placeBusinessDetails.js';

export function missingCoordinateIDs(itinerary, reserveItems, favorites) {
  const places = [...itinerary.flatMap(day => day.items || []), ...reserveItems, ...(favorites || [])];
  return [...new Set(places.filter(place => !getRoutePoint(place)).map(getGooglePlaceID).filter(Boolean))].sort();
}

export function createPlaceCoordinateResolver(maps) {
  const requests = new Map();
  return id => {
    if (requests.has(id)) return requests.get(id);
    const request = (async () => {
      const library = maps.places?.Place ? maps.places : await maps.importLibrary('places');
      const place = new library.Place({ id });
      await place.fetchFields({ fields: ['location'] });
      return getRoutePoint(place.location);
    })().catch(() => null).then(point => {
      if (!point) requests.delete(id);
      return point;
    });
    requests.set(id, request);
    return request;
  };
}

export function mapPlacePoint(place, coordinates) {
  return getRoutePoint(place) || coordinates?.get(getGooglePlaceID(place)) || null;
}
