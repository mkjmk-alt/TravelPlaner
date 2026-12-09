import assert from 'node:assert/strict';
import test from 'node:test';
import { fetchSavedPlaceDetails, getSavedPlaceEntries, getSavedPlacePresentation } from '../src/savedPlacePresentation.js';

test('a synced place with coordinates and no address stays visible and selectable', () => {
  const place = { id: 'coordinate-only', name: '저장한 위치', loc: '', lat: 43.06, lng: 141.35 };
  assert.deepEqual(getSavedPlaceEntries([place]), [
    { place, name: '저장한 위치', address: '', position: { lat: 43.06, lng: 141.35 } }
  ]);
});

test('legacy address fields work and missing coordinates do not produce a map marker', () => {
  const place = { id: 'address-only', displayName: '내 장소', address: '베트남 나트랑', lat: null, lng: '' };
  const outOfRange = { id: 'invalid-position', loc: '다른 장소', lat: 91, lng: 12 };
  const [legacy, invalid] = getSavedPlaceEntries([place, null, [], {}, outOfRange]);
  assert.deepEqual(legacy, { place, name: '내 장소', address: '베트남 나트랑', position: null });
  assert.deepEqual(invalid, { place: outOfRange, name: '다른 장소', address: '다른 장소', position: null });
  assert.equal(getSavedPlaceEntries([place, null, [], {}, outOfRange]).length, 2);
});

test('an iPhone Google reference uses live name and address without changing the saved record', async () => {
  const place = Object.freeze({ id: 'ios', nativePlaceSource: 'google', placeId: 'hall', name: '지도에서 선택한 장소', loc: '' });
  const calls = [];
  const maps = { places: { Place: class {
    constructor({ id }) { this.id = id; }
    async fetchFields({ fields }) {
      calls.push([this.id, ...fields]);
      this.displayName = '세종문화회관';
      this.formattedAddress = '서울 종로구 세종대로 175';
    }
  } } };
  const fallback = getSavedPlacePresentation(place);
  assert.equal(fallback.lookupID, 'hall');
  const [details] = await Promise.all([fetchSavedPlaceDetails(maps, fallback.lookupID), fetchSavedPlaceDetails(maps, fallback.lookupID)]);
  assert.deepEqual(calls, [['hall', 'displayName', 'formattedAddress']]);
  const display = getSavedPlacePresentation(place, details);
  assert.equal(display.name, '세종문화회관');
  assert.equal(display.address, '서울 종로구 세종대로 175');
  assert.equal(display.fromGoogle, true);
  assert.equal(place.name, '지도에서 선택한 장소');
  assert.equal(place.loc, '');
});

test('saved names and addresses take precedence over a Google fallback', () => {
  const place = { googlePlaceId: 'hall', name: '원래 이름', displayName: '우리 모임', address: '직접 입력한 주소' };
  const details = { name: 'Google 이름', address: 'Google 주소' };
  const display = getSavedPlacePresentation(place, details);
  assert.equal(display.lookupID, undefined);
  assert.equal(display.name, '우리 모임');
  assert.equal(display.address, '직접 입력한 주소');
  assert.equal(display.fromGoogle, false);
});

test('a legacy Google reference can resolve without masking an existing name', () => {
  const place = { place_id: 'legacy-hall', name: '내가 저장한 이름', displayName: '지도에서 선택한 장소' };
  const display = getSavedPlacePresentation(place, { name: 'Google 이름', address: 'Google 주소' });
  assert.equal(display.lookupID, 'legacy-hall');
  assert.equal(display.name, '내가 저장한 이름');
  assert.equal(display.address, 'Google 주소');
});

test('a Google ID alone keeps the saved row visible before Google details arrive', () => {
  const place = { googlePlaceId: 'only-id' };
  assert.equal(getSavedPlaceEntries([place])[0]?.place, place);
  assert.equal(getSavedPlacePresentation(place).lookupID, 'only-id');
});
