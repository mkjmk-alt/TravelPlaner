import { getRoutePoint } from './itineraryRoutes.js';
import { getGooglePlaceID } from './placeBusinessDetails.js';
import { getItineraryDisplayName, getItineraryNameLookupID } from './itineraryPlaceName.js';

const nonblank = value => typeof value === 'string' ? value.trim() : '';
const savedAddress = place => [place.loc, place.address, place.location, place.formatted_address, place.formattedAddress]
  .map(nonblank).find(Boolean) || '';
const normalizeText = value => nonblank(value).normalize('NFKC').replace(/\s+/g, ' ').toLowerCase();
const pendingDetails = new WeakMap();

function sameLocation(left, right) {
  const leftName = normalizeText(nonblank(left.name) || left.displayName);
  const rightName = normalizeText(nonblank(right.name) || right.displayName);
  if (leftName && rightName && leftName !== rightName) return false;

  const leftPoint = getRoutePoint(left);
  const rightPoint = getRoutePoint(right);
  if (leftPoint && rightPoint) return leftPoint.lat === rightPoint.lat && leftPoint.lng === rightPoint.lng;

  const address = normalizeText(savedAddress(left));
  return Boolean(address && address !== 'selected from map' && address !== leftName && address !== rightName
    && address === normalizeText(savedAddress(right)));
}

export function findSavedPlace(favorites, place, tripID) {
  if (!place || !Array.isArray(favorites)) return undefined;
  const googleID = getGooglePlaceID(place);
  const recordID = place.id == null ? '' : String(place.id);
  const candidates = favorites.filter(item => {
    if (!item || typeof item !== 'object') return false;
    const itemGoogleID = getGooglePlaceID(item);
    return !googleID || !itemGoogleID || googleID === itemGoogleID;
  });
  const sameRecord = item => recordID && item.id != null && String(item.id) === recordID;
  if (googleID) {
    const matches = candidates.filter(item => getGooglePlaceID(item) === googleID);
    if (matches.length) return matches.find(sameRecord) || matches[0];
  }
  const record = candidates.find(sameRecord);
  if (record) return record;
  const source = recordID && candidates.find(item =>
    item.favoriteSourceItemId === recordID && item.favoriteSourceTripId === tripID);
  if (source) return source;
  const geographicMatches = candidates.filter(item => sameLocation(place, item));
  return geographicMatches.length === 1 ? geographicMatches[0] : undefined;
}

export function toggleSavedPlace(favorites, place, makeID, tripID) {
  const existing = findSavedPlace(favorites, place, tripID);
  if (existing) return favorites.filter(item => item !== existing);
  const saved = { ...place, id: makeID() };
  delete saved.routeOrderFixed;
  if (place.id != null && !getGooglePlaceID(place)) {
    saved.favoriteSourceItemId = String(place.id);
    saved.favoriteSourceTripId = tripID;
  }
  return [...favorites, saved];
}

export function getSavedPlacePresentation(place, details) {
  const name = getItineraryDisplayName(place) || nonblank(place.name) || nonblank(place.displayName);
  const address = savedAddress(place);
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
    if (!name && !position && place.id == null && !getGooglePlaceID(place)) return [];
    return [{ place, name: name || '이름 없는 장소', address, position }];
  });
}
