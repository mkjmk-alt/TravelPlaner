import { containsLinkID } from './tripWorkflow.js';

// The web client and Pages Function use the same public contract, including
// when reading legacy records that were stored before this filter existed.
const headers = ['id', 'name', 'country', 'startDate', 'endDate', 'createdAt', 'updatedAt'];
const placeFields = [
  'id', 'name', 'displayName', 'time', 'loc', 'lat', 'lng', 'placeId', 'googlePlaceId',
  'place_id', 'emoji', 'category', 'routeOrderFixed'
];

// Validate the original response before projecting public fields. In
// particular, a missing list must not be interpreted as an intentional delete.
export function isSharedSchedule(trip) {
  const validPlaces = list => Array.isArray(list) && list.every(place =>
    place && typeof place === 'object' && !Array.isArray(place) &&
    (place.time == null || typeof place.time === 'string')
  );
  return typeof trip?.name === 'string' && trip.name.trim().length > 0 &&
    (trip.shareMode == null || ['readOnly', 'collaborative'].includes(trip.shareMode)) &&
    Array.isArray(trip.itinerary) && trip.itinerary.every(day => validPlaces(day?.items)) &&
    (trip.reserveItems === undefined || validPlaces(trip.reserveItems));
}

function pick(source, keys) {
  const result = {};
  for (const key of keys) {
    const value = source?.[key];
    if (typeof value === 'string' || typeof value === 'boolean' || Number.isFinite(value)) {
      result[key] = value;
    }
  }
  return result;
}

const places = (items) => Array.isArray(items) ? items.map(item => pick(item, placeFields)) : [];

export function publicSchedule(trip) {
  const result = pick(trip, headers);
  if (containsLinkID(result.id, trip?.sharedId)) delete result.id;
  if (['readOnly', 'collaborative'].includes(trip?.shareMode)) result.shareMode = trip.shareMode;
  if (Array.isArray(trip?.itinerary)) {
    result.itinerary = trip.itinerary.map((plan, index) => ({
      ...pick(plan, ['orderMode']),
      day: Number.isSafeInteger(plan?.day) ? plan.day : index + 1,
      items: places(plan?.items)
    }));
  }
  if (Array.isArray(trip?.reserveItems)) result.reserveItems = places(trip.reserveItems);
  return result;
}

export function scheduleForLink(trip) {
  const schedule = publicSchedule(trip);
  if (trip.sharedId && trip.sharedSourceTripID != null) schedule.id = trip.sharedSourceTripID;
  if (containsLinkID(schedule.id, trip.sharedId)) delete schedule.id;
  return schedule;
}

export function sameSchedule(a, b) {
  function comparable(trip) {
    const schedule = scheduleForLink(trip);
    // Legacy links may have no ID or creation time. These fields are local
    // identity metadata, never evidence of an itinerary change.
    delete schedule.id;
    delete schedule.createdAt;
    delete schedule.updatedAt;
    schedule.reserveItems ??= [];
    return JSON.stringify(schedule);
  }
  return comparable(a) === comparable(b);
}

// A shared update owns only the public fields. Find local notes by stable place
// ID even when a collaborator moves the place to another day or the reserve.
export function applySchedule(local, received) {
  const schedule = publicSchedule(received);
  const byID = new Map();
  for (const list of [...(local.itinerary || []).map(day => day.items), local.reserveItems]) {
    for (const item of list || []) if (item.id != null) byID.set(item.id, item);
  }
  const withPrivateFields = item => {
    const original = byID.get(item.id);
    if (!original) return item;
    const privateFields = { ...original };
    for (const field of placeFields) delete privateFields[field];
    return { ...privateFields, ...item };
  };
  const result = { ...local, ...schedule, id: local.id };
  for (const key of ['country', 'startDate', 'endDate', 'shareMode']) {
    if (!Object.hasOwn(schedule, key)) delete result[key];
  }
  if (schedule.itinerary) {
    result.itinerary = schedule.itinerary.map((day, i) => {
      const details = { ...local.itinerary?.[i] };
      delete details.orderMode;
      return { ...details, ...day, items: day.items.map(withPrivateFields) };
    });
  }
  result.reserveItems = (schedule.reserveItems || []).map(withPrivateFields);
  return result;
}
