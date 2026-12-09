import { getRoutePoint } from './itineraryRoutes.js';
import { getGooglePlaceID } from './placeBusinessDetails.js';
import { getItineraryDisplayName, getItineraryNameLookupID } from './itineraryPlaceName.js';

const nonblank = value => typeof value === 'string' ? value.trim() : '';
const pendingDetails = new WeakMap();

export function getSavedPlacePresentation(place, details) {
  const name = getItineraryDisplayName(place) || nonblank(place.name) || nonblank(place.displayName);
  const address = [place.loc, place.address, place.location, place.formatted_address].map(nonblank).find(Boolean) || '';
  const missingName = Boolean(getItineraryNameLookupID(place));
  const lookupID = missingName || !address ? getGooglePlaceID(place) : undefined;
  const mapName = missingName ? nonblank(details?.name) : '';
  const mapAddress = address ? '' : nonblank(details?.address);
  return {
    name: mapName || name || address || mapAddress,
    address: address || mapAddress,
    lookupID,
    fromGoogle: Boolean(mapName || mapAddress),
  };
}

export function fetchSavedPlaceDetails(maps, id) {
  if (!maps || !id) return Promise.resolve(null);
  let requests = pendingDetails.get(maps);
  if (!requests) {
    requests = new Map();
    pendingDetails.set(maps, requests);
  }
  if (!requests.has(id)) {
    const request = (async () => {
      const library = maps.places?.Place ? maps.places : await maps.importLibrary?.('places');
      if (!library?.Place) return null;
      const place = new library.Place({ id });
      await place.fetchFields({ fields: ['displayName', 'formattedAddress'] });
      return { name: nonblank(place.displayName), address: nonblank(place.formattedAddress) };
    })().catch(() => null).finally(() => requests.delete(id));
    requests.set(id, request);
  }
  return requests.get(id);
}

export function getSavedPlaceEntries(favorites, getPoint = getRoutePoint) {
  if (!Array.isArray(favorites)) return [];
  return favorites.flatMap(place => {
    if (!place || typeof place !== 'object' || Array.isArray(place)) return [];
    const { name, address } = getSavedPlacePresentation(place);
    const position = getPoint(place);
    if (!name && !position && !place.id && !place.placeId && !place.place_id) return [];
    return [{ place, name: name || '이름 없는 장소', address, position }];
  });
}
