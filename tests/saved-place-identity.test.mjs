import assert from 'node:assert/strict';
import test from 'node:test';
import { findSavedPlace, toggleSavedPlace } from '../src/savedPlacePresentation.js';
import { convertLegacyUserStateRows } from '../src/sync/legacyUserStateImporter.js';

test('starring a second same-name Google branch preserves the first, then removes only the second', () => {
  const old = { id: 'record-a', placeId: 'north', name: 'Cafe', loc: 'Mall', lat: 40, lng: 110 };
  const second = { ...old, id: undefined, googlePlaceId: 'south', placeId: undefined };
  assert.equal(findSavedPlace([old], second), undefined);
  const saved = toggleSavedPlace([old], second, () => 'record-b');
  assert.deepEqual(saved.map(place => place.id), ['record-a', 'record-b']);
  assert.equal(findSavedPlace(saved, { place_id: 'south', name: 'Renamed' }), saved[1]);
  assert.deepEqual(toggleSavedPlace(saved, { place_id: 'south' }), [old]);
});

test('record and Google IDs beat earlier geographic matches and reject conflicting Google IDs', () => {
  const old = { id: 'other', name: 'Cafe', address: 'Street 1' };
  const right = { ...old, id: 'saved', googlePlaceId: 'branch' };
  assert.equal(findSavedPlace([old, right], { ...old, id: 'saved' }), right);
  assert.equal(findSavedPlace([old, right], { ...right, id: 'itinerary' }), right);
  assert.equal(findSavedPlace([old, right], { ...right, id: old.id }), right);
  assert.equal(findSavedPlace([right], { ...right, googlePlaceId: 'different' }), undefined);
});

test('manual pins use their coordinates and legacy place address fields can qualify matching names', () => {
  const east = { name: 'Pin', lat: 37.5, lng: 127.1 };
  const west = { name: 'Pin', lat: '37.5', lng: '126.9' };
  assert.equal(findSavedPlace([east, west], { ...west, lng: 126.9 }), west);
  const address = { name: 'My Cafe', formatted_address: '  Seoul Road 10  ' };
  assert.equal(findSavedPlace([address], { displayName: 'my cafe', loc: 'Seoul Road 10' }), address);
  assert.equal(findSavedPlace([address], { name: 'My Cafe', address: 'Seoul Road 20' }), undefined);
  assert.equal(findSavedPlace([east, west], { name: 'Pin' }), undefined);
  assert.equal(findSavedPlace([east], { ...west, loc: 'Mall' }), undefined);
  assert.equal(findSavedPlace([{ name: 'Cafe', loc: 'Cafe' }], { name: 'Cafe', loc: 'Cafe' }), undefined);
  assert.equal(findSavedPlace([address, { ...address }], { name: 'My Cafe', loc: 'Seoul Road 10' }), undefined);
});

test('a local manual itinerary item can be starred and unstarred after edits with only its original ID', () => {
  const item = { id: 17, name: '휴식' };
  const saved = toggleSavedPlace([], item, () => 'local-record', 'trip-one');
  assert.equal(findSavedPlace(saved, { ...item, name: '휴식 시간' }, 'trip-one'), saved[0]);
  assert.equal(findSavedPlace(saved, item, 'trip-two'), undefined);
  assert.deepEqual(toggleSavedPlace(saved, item, undefined, 'trip-one'), []);
});

test('legacy import accepts Google-only IDs while keeping every previously imported record identity', () => {
  const value = [
    { googlePlaceId: 'id-only' },
    { id: 'saved-uuid', placeId: 'older-id', googlePlaceId: 'other' },
    { place_id: 'legacy-map', googlePlaceId: 'other' },
    { placeId: 'native-map', place_id: 'old', googlePlaceId: 'other' },
    { googlePlaceId: 'branch', loc: 'Seoul Road 10' }
  ];
  const result = convertLegacyUserStateRows('account', [{ key: 'world_pro_fav_v1', value }]);
  assert.deepEqual(result.invalidEntries, []);
  assert.deepEqual(result.records.map(record => record.recordID),
    ['id-only', 'saved-uuid', 'legacy-map', 'native-map', 'legacy-1bjkwxkhnefkg18']);
  assert.deepEqual(result.records[0].payload, { id: 'id-only', googlePlaceId: 'id-only' });
});
