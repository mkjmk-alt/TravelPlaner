import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { createPlaceCoordinateResolver, mapPlacePoint, missingCoordinateIDs } from '../src/placeCoordinates.js';
import { buildItineraryRouteGroups, createAccountRoadRouteResolver, getDisplayedRoutes, resolveRoadRouteGroups } from '../src/itineraryRoutes.js';
import { getSavedPlaceEntries } from '../src/savedPlacePresentation.js';
import { createNearbyOrderPreview } from '../src/itineraryOrder.js';

const start = { lat: 0, lng: 0 };
const stop = { lat: 0, lng: 2 };
const end = { lat: 1, lng: 2 };
const native = Object.freeze({ id: 'native', nativePlaceSource: 'google', placeId: 'tokyo' });
const group = { id: 'day-1', kind: 'day', points: [start, stop, end] };

test('the web autocomplete request keeps its session token and allows destinations worldwide', () => {
  const app = readFileSync(new URL('../src/App.jsx', import.meta.url), 'utf8');
  const request = app.match(/AutocompleteSuggestion\.fetchAutocompleteSuggestions\(\{([^}]+)\}\)/)?.[1];
  assert.ok(request);
  assert.match(request, /input: query/);
  assert.match(request, /sessionToken: autocompleteSessionTokenRef.current/);
  assert.doesNotMatch(request, /includedRegionCodes|locationRestriction|componentRestrictions/);
});

test('native references share a transient location across route, favorite and distance-order actions', async () => {
  const itinerary = [{ day: 1, items: [start, native, end] }];
  const calls = [];
  const resolve = createPlaceCoordinateResolver({ places: { Place: class {
    constructor({ id }) { this.id = id; }
    async fetchFields(request) {
      calls.push([this.id, request.fields]);
      this.location = { lat: () => stop.lat, lng: () => stop.lng };
    }
  } } });
  assert.deepEqual(missingCoordinateIDs(itinerary, [native], [native, { ...end, googlePlaceId: 'known' }]), ['tokyo']);
  const [point] = await Promise.all([resolve('tokyo'), resolve('tokyo')]);
  assert.deepEqual(calls, [['tokyo', ['location']]]);
  const coordinates = new Map([['tokyo', point]]);
  const getPoint = place => mapPlacePoint(place, coordinates);
  assert.deepEqual(buildItineraryRouteGroups({ itinerary, activeDay: 1, getPoint })[0].points, group.points);
  const [favorite] = getSavedPlaceEntries([native], getPoint);
  assert.deepEqual(favorite.position, stop);
  assert.equal(favorite.place, native);
  const preview = createNearbyOrderPreview(itinerary[0], getPoint);
  assert.equal(preview.missingCount, 0);
  assert.equal(preview.items.find(item => item.id === 'native').lat, undefined);
  assert.equal(getPoint({ placeId: 'missing' }), null);
  assert.deepEqual(getPoint({ ...start, placeId: 'tokyo' }), start);
});

test('failed place lookups remain unlocated and can be retried', async () => {
  let attempts = 0;
  const resolve = createPlaceCoordinateResolver({ importLibrary: async () => ({ Place: class {
    async fetchFields() {
      if (++attempts === 1) throw new Error('unavailable');
      this.location = stop;
    }
  } }) });
  assert.equal(await resolve('tokyo'), null);
  assert.deepEqual(await resolve('tokyo'), stop);
});

test('route requests use the current account, reuse paths on token refresh and reject guests even on cache hits', async () => {
  const requests = [];
  const path = [start, { lat: 0.1, lng: 0.2 }, stop];
  const fetcher = async (url, options) => {
    requests.push({ url, ...options });
    return Response.json({ path, warnings: [] });
  };
  const session = (id, token) => ({ user: { id }, access_token: token });
  const first = createAccountRoadRouteResolver('a', fetcher);
  const second = createAccountRoadRouteResolver('b', fetcher);
  const args = [start, stop, 'WALKING'];
  await Promise.all([first(...args, session('a', 'first')), first(...args, session('a', 'first'))]);
  await first(...args, session('a', 'refreshed'));
  for (const unauthorized of [null, session('b', 'other'), session('a', '')]) {
    await assert.rejects(first(...args, unauthorized), { code: 'LOGIN_REQUIRED' });
  }
  await second(...args, session('b', 'other'));
  assert.deepEqual(requests.map(request => request.headers.authorization), ['Bearer first', 'Bearer other']);
  for (const request of requests) {
    assert.equal(request.url, '/api/road-routes');
    assert.equal(request.method, 'POST');
    assert.deepEqual(JSON.parse(request.body), { origin: start, destination: stop, travelMode: 'WALKING' });
  }
});

test('guests get straight segments and allowance errors preserve already calculated road segments', async () => {
  const straight = getDisplayedRoutes([group], 'road', []);
  assert.deepEqual(straight.map(segment => segment.path), [[start, stop], [stop, end]]);
  const curved = [start, { lat: 1, lng: 1 }, stop];
  for (const [code, error] of [['ACCOUNT_LIMIT', 'account-limit'], ['SERVICE_LIMIT', 'service-limit'], ['LOGIN_REQUIRED', 'login']]) {
    const resolve = createAccountRoadRouteResolver('a', async (_, { body }) => JSON.parse(body).origin.lng === 0
      ? Response.json({ path: curved }) : Response.json({ code }, { status: code === 'LOGIN_REQUIRED' ? 401 : 429 }));
    const result = await resolveRoadRouteGroups({ groups: [group], resolveRoute: (...args) =>
      resolve(...args, { user: { id: 'a' }, access_token: 'token' }) });
    assert.equal(result.error, error);
    assert.deepEqual(getDisplayedRoutes([group], 'road', result.segments).map(segment => segment.path), [curved, [stop, end]]);
  }
});
