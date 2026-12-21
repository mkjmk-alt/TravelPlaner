import {
  LOCAL_SYNC_TRIPS_KEY, LOCAL_SYNC_SAVED_PLACES_KEY, LEGACY_TRIPS_KEY, LEGACY_SAVED_PLACES_KEY,
  LOCAL_SYNC_BACKUP_PREFIX, SYNC_CHECKPOINT_PREFIX, SYNC_MIGRATION_COMPLETED_PREFIX, comparableSyncPayload
} from './localSyncStorage.js';
import { hashLegacySnapshot } from './legacyUserStateImporter.js';

export const initialScope = 'tripplot.storage.initialScope';
const oldTrips = 'travelplaner_sync_v2_local_trips';
const oldPlaces = 'travelplaner_sync_v2_local_saved_places';
const keys = storage => Array.from({ length: storage.length }, (_, i) => storage.key(i)).filter(Boolean);

export function storageKeys(userID) {
  const prefix = userID ? 'tripplot.account.' + userID + '.' : 'tripplot.guest.';
  return {
    trips: userID ? prefix + 'trips' : LOCAL_SYNC_TRIPS_KEY,
    places: userID ? prefix + 'places' : LOCAL_SYNC_SAVED_PLACES_KEY,
    navigation: prefix + 'navigation',
    currencies: prefix + 'currencies'
  };
}

const guest = storageKeys(null);
export const guestMigrationKeys = [
  [guest.trips, oldTrips, LEGACY_TRIPS_KEY],
  [guest.places, oldPlaces, LEGACY_SAVED_PLACES_KEY],
  [guest.currencies, 'world_pro_currency_favorites_v1'],
  [guest.navigation, 'travelplaner_navigation_state_v1']
];

export function isLegacyAccountStorage(storage) {
  return keys(storage).some(key => [
    SYNC_CHECKPOINT_PREFIX, SYNC_MIGRATION_COMPLETED_PREFIX, LOCAL_SYNC_BACKUP_PREFIX,
    'tripplot.team.', 'tripplot.account.', 'travelplaner_sync_conflict_dismissed_'
  ].some(prefix => key.startsWith(prefix)) || /^sb-.+-auth-token$/.test(key));
}

// The old application overwrote one snapshot for every login. A previous
// sign-in does not prove who owns that snapshot. Keep ambiguous bytes in place
// for recovery, never show them or offer them to the next account for import.
export function initializeGuestStorage(storage) {
  if (storage.getItem(initialScope)) return;
  if (isLegacyAccountStorage(storage)) {
    storage.setItem(initialScope, 'unverified');
    return;
  }

  for (const [target, old, legacy] of guestMigrationKeys) {
    if (storage.getItem(target) !== null) continue;
    const raw = storage.getItem(old) ?? (legacy ? storage.getItem(legacy) : null);
    if (raw === null) continue;
    storage.setItem(target, raw);
    if ((old === oldTrips || old === oldPlaces) &&
        storage.getItem(target) === raw && storage.getItem(old) === raw) storage.removeItem(old);
  }
  storage.setItem(initialScope, 'guest');
}

export function allowLegacyGuestStorage(storage) {
  return storage.getItem(initialScope) === 'guest';
}

// Preserve link management and blocked drafts on a returning user's first
// account sync. Never infer ownership from a trip name or shared ID alone.
export async function verifiedLegacyLinks(storage, userID, remoteRecords) {
  if (!userID || storage.getItem(initialScope) !== 'unverified' || storage.getItem(storageKeys(userID).trips) !== null) return [];
  const read = key => {
    try { return JSON.parse(storage.getItem(key)); } catch { return null; }
  };
  const checkpoint = read(SYNC_CHECKPOINT_PREFIX + userID);
  const old = read(oldTrips);
  if (checkpoint?.userID !== userID || !Array.isArray(old)) return [];
  const records = new Map(remoteRecords.filter(row => row.userID === userID && row.type === 'trip' && !row.deletedAt)
    .map(row => [String(row.recordID), row]));
  const others = keys(storage).filter(key => key.startsWith(SYNC_CHECKPOINT_PREFIX) && key !== SYNC_CHECKPOINT_PREFIX + userID)
    .map(read);
  const result = [];
  for (const trip of old) {
    if (!trip?.sharedId || (!trip.sharedManagementToken && !trip.sharedDraft)) continue;
    if (trip.sharedDraft && trip.sharedDraft.actor !== userID) continue;
    if (records.get(String(trip.id))?.payload?.sharedId !== trip.sharedId) continue;
    const key = 'trip:' + trip.id;
    const entry = checkpoint.entries?.[key];
    if (!entry?.fingerprint || entry.deleted || others.some(other => other?.entries?.[key])) continue;
    if (await hashLegacySnapshot(comparableSyncPayload('trip', trip)) === entry.fingerprint) result.push(trip);
  }
  return result;
}

// Guest imports are a separate decision. Never include them in the account's
// checkpoint replay, even if a record happens to have the same ID.
export async function guestImportSource(storage, reviewed) {
  const read = key => {
    const rows = JSON.parse(storage.getItem(key) ?? '[]');
    if (!Array.isArray(rows)) throw new Error('비로그인 저장 자료를 확인해 주세요.');
    return rows;
  };
  const trips = read(guest.trips).filter(trip => !trip?.localOnly);
  const places = read(guest.places);
  const fingerprint = await hashLegacySnapshot([trips, places]);
  return reviewed === fingerprint ? { trips: [], places: [], fingerprint } : { trips, places, fingerprint };
}

export function clearAccountStorage(storage, userID) {
  if (typeof userID !== 'string' || !userID.trim() || userID === 'guest') throw new Error('삭제할 계정을 확인할 수 없습니다.');
  const exact = new Set([
    ...Object.values(storageKeys(userID)), SYNC_CHECKPOINT_PREFIX + userID, SYNC_MIGRATION_COMPLETED_PREFIX + userID,
    'travelplaner_sync_conflict_dismissed_v1_' + userID, 'tripplot.team.list.' + userID
  ]);
  const prefixes = [
    LOCAL_SYNC_BACKUP_PREFIX + userID + '_', 'tripplot_backup_import_' + userID + '_',
    'tripplot.team.write.' + userID + '.', 'tripplot.team.cache.' + userID + '.'
  ];
  for (const key of keys(storage)) {
    if (exact.has(key) || prefixes.some(prefix => key.startsWith(prefix))) storage.removeItem(key);
  }
}
