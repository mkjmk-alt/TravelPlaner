import { privateBackupTrip } from './tripWorkflow.js';

// Private media lives outside trip records. Compound keys preserve numeric vs string item IDs.
const photoLimit = 2.5 * 1024 * 1024;
const fileLimit = 20 * 1024 * 1024;
const extensions = { pdf: 'application/pdf', png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', heic: 'image/heic', heif: 'image/heif' };
const validID = id => Number.isSafeInteger(id) || (typeof id === 'string' && id.trim() !== '');
const tripItems = trip => [...(trip.itinerary || []).flatMap(day => day.items || []), ...(trip.reserveItems || [])];
const invalid = () => new Error('백업의 사진 또는 예약 첨부 파일을 확인해주세요.');

function fileType(name) {
  if (typeof name !== 'string' || !name || new TextEncoder().encode(name).length > 255 ||
      /[/\\:\p{Cc}]/u.test(name) || name.startsWith('.')) throw invalid();
  const suffix = /\.([a-z0-9]+)$/iu.exec(name);
  const type = suffix && extensions[suffix[1].toLowerCase()];
  if (typeof type !== 'string') throw invalid();
  return type;
}

function checkBase64(base64, limit) {
  if (typeof base64 !== 'string' || !base64.length || base64.length > 4 * Math.ceil(limit / 3) ||
      base64.length % 4 || !/^[A-Za-z0-9+/]+={0,2}$/u.test(base64) || atob(base64).length > limit) throw invalid();
}

function checkPhoto(url) {
  const comma = url.indexOf(',');
  if (!['data:image/png;base64', 'data:image/jpeg;base64', 'data:image/gif;base64', 'data:image/webp;base64'].includes(url.slice(0, comma))) throw invalid();
  checkBase64(url.slice(comma + 1), photoLimit);
}

let connection;
function database() {
  if (!connection) connection = new Promise((resolve, reject) => {
    const request = indexedDB.open('tripplot-private-media', 1);
    request.onupgradeneeded = () => {
      const files = request.result.createObjectStore('files', { keyPath: ['account', 'trip', 'kind', 'owner', 'id'] });
      files.createIndex('trip', ['account', 'trip']);
    };
    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve(request.result);
  }).catch(error => { connection = undefined; throw error; });
  return connection;
}

async function transaction(mode, run) {
  const db = await database();
  return new Promise((resolve, reject) => {
    const tx = db.transaction('files', mode);
    const result = run(tx.objectStore('files'));
    tx.oncomplete = () => resolve(result?.result);
    tx.onabort = () => reject(tx.error || invalid());
  });
}

export function localTripMedia(account, trip) {
  return transaction('readonly', store => store.index('trip').getAll([account || 'guest', trip]));
}

// A remote removal needs only the owner IDs, not the file contents.
export async function localReservationOwners(account, trip) {
  const prefix = [account || 'guest', trip, 'reservation'];
  const keys = await transaction('readonly', store => store.getAllKeys(IDBKeyRange.bound(prefix, [...prefix, []])));
  return new Set(keys.map(key => key[3]));
}

// A duplicate has a new trip ID and may have new stop IDs. Copy only this
// account's linked rows. No file bytes enter a trip, link or sync operation.
export async function copyLocalMedia(account, copies) {
  const inserted = [];
  await transaction('readwrite', store => {
    for (const { source, target } of copies) {
      const places = tripItems(target);
      const ids = new Map(tripItems(source).map((item, i) => [item.id, places[i]?.id]));
      const journals = new Set((target.journalEntries || []).map(entry => entry.id));
      const request = store.index('trip').openCursor([account || 'guest', source.id]);
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor) return;
        const row = cursor.value;
        const owner = row.kind === 'photo' && journals.has(row.owner) ? row.owner
          : row.kind === 'reservation' ? ids.get(row.owner) : undefined;
        if (validID(owner)) {
          store.add({ ...row, trip: target.id, owner });
          inserted.push([row.account, target.id, row.kind, owner, row.id]);
        }
        cursor.continue();
      };
    }
  });
  return () => removeInsertedMedia(inserted);
}

async function removeInsertedMedia(keys) {
  if (keys.length) await transaction('readwrite', store => { for (const key of keys) store.delete(key); });
}

export function localAlbumPhotos(account, trip) {
  const prefix = [account || 'guest', trip, 'photo'];
  return transaction('readonly', store => store.getAll(IDBKeyRange.bound(prefix, [...prefix, []])));
}

export function localReservationFiles(account, trip, owner) {
  const prefix = [account || 'guest', trip, 'reservation', owner];
  return transaction('readonly', store => store.getAll(IDBKeyRange.bound(prefix, [...prefix, []])));
}

export function removeLocalMedia(record) {
  return transaction('readwrite', store => store.delete([record.account, record.trip, record.kind, record.owner, record.id]));
}

// Only after confirmed account deletion. All compound keys begin with account,
// so one range removes its private files without loading photos into memory.
export async function removeAccountMedia(account) {
  if (typeof account !== 'string' || !account.trim() || account === 'guest') throw new TypeError('An account ID is required.');
  const range = IDBKeyRange.bound([account], [account + '\0'], false, true);
  await transaction('readwrite', store => store.delete(range));
}

export async function saveLocalPhoto(account, trip, owner, url) {
  checkPhoto(url);
  const record = { account: account || 'guest', trip, kind: 'photo', owner, id: 'photo', url };
  await transaction('readwrite', store => store.put(record));
  return record;
}

export async function addReservationFile(account, trip, owner, file) {
  fileType(file.name);
  if (!file.size || file.size > fileLimit) throw new Error('첨부 파일은 20 MiB 이하만 저장할 수 있어요.');
  const base64 = await new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(reader.error);
    reader.onload = () => resolve(reader.result.split(',')[1]);
    reader.readAsDataURL(file);
  });
  const record = { account: account || 'guest', trip, kind: 'reservation', owner, id: crypto.randomUUID(), name: file.name, base64 };
  await transaction('readwrite', store => store.add(record));
  return record;
}

export function reservationDownload(record) {
  return 'data:' + fileType(record.name) + ';base64,' + record.base64;
}

export function tripWithoutMedia(trip) {
  const clean = { ...trip };
  delete clean.reservationAttachments;
  if (Array.isArray(clean.journalEntries)) clean.journalEntries = clean.journalEntries.map(entry => {
    const copy = { ...entry };
    delete copy.imageDataUrl;
    delete copy.imageFileName;
    return copy;
  });
  return clean;
}

export function getPrivateCloudTrip(trip) {
  const cloudTrip = tripWithoutMedia(trip);
  // Older web versions stored album photos in the account. Keep those bytes
  // on an ordinary sync. New device-only photos live in IndexedDB.
  if (Array.isArray(cloudTrip.journalEntries)) {
    cloudTrip.journalEntries.forEach((entry, index) => {
      const legacyPhoto = trip.journalEntries[index]?.imageDataUrl;
      if (typeof legacyPhoto === 'string') entry.imageDataUrl = legacyPhoto;
    });
  }
  // The creator-only revocation secret must remain in this device's local storage.
  delete cloudTrip.sharedManagementToken;
  delete cloudTrip.sharedDraft;
  return cloudTrip;
}

export function portableTrip(trip, records) {
  const backup = privateBackupTrip(tripWithoutMedia(trip));
  const photos = new Map(records.filter(row => row.kind === 'photo').map(row => [row.owner, row.url]));
  backup.journalEntries?.forEach((entry, index) => {
    const url = photos.get(entry.id) || trip.journalEntries[index].imageDataUrl;
    if (url) entry.imageDataUrl = url;
  });
  const owners = new Set(tripItems(trip).map(item => item.id));
  const attachments = records.filter(row => row.kind === 'reservation' && owners.has(row.owner))
    .map(({ owner: itemId, id, name, base64 }) => ({ itemId, id, name, base64 }));
  if (attachments.length) backup.reservationAttachments = attachments;
  return backup;
}

export function backupMediaRecords(data, target, account = 'guest', existing = false) {
  const rows = [];
  const prefix = { account: account || 'guest', trip: target.id };
  const items = tripItems(data);
  const targets = tripItems(target);
  const itemIDs = new Set(targets.map(item => item.id));
  const sourceIDs = new Set(items.map(item => item.id));
  const journals = target.journalEntries || [];
  const journalIDs = new Set(journals.map(entry => entry.id));
  for (const [index, entry] of (data.journalEntries || []).entries()) {
    if (!entry.imageDataUrl) continue;
    checkPhoto(entry.imageDataUrl);
    const owner = existing ? entry.id : journals[index]?.id;
    if (existing && (!journalIDs.has(owner) || journals.find(row => row.id === owner)?.imageDataUrl)) continue;
    if (!validID(owner)) throw invalid();
    rows.push({ ...prefix, kind: 'photo', owner, id: 'photo', url: entry.imageDataUrl });
  }
  const files = data.reservationAttachments ?? [];
  if (!Array.isArray(files)) throw invalid();
  for (const file of files) {
    if (!file || !validID(file.itemId) || !sourceIDs.has(file.itemId) || typeof file.id !== 'string' ||
        !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/iu.test(file.id)) throw invalid();
    fileType(file.name);
    checkBase64(file.base64, fileLimit);
    const owner = file.itemId;
    if (existing && !itemIDs.has(owner)) continue;
    if (!itemIDs.has(owner)) throw invalid();
    rows.push({ ...prefix, kind: 'reservation', owner, id: file.id.toLowerCase(), name: file.name, base64: file.base64 });
  }
  const keys = new Set(rows.map(row => JSON.stringify([row.kind, row.owner, row.id])));
  if (keys.size !== rows.length) throw invalid();
  return rows;
}

// Only insert missing keys. Return a compensating action for a stale or failed trip save.
export async function persistBackupMedia(data, target, account, existing = false) {
  const rows = backupMediaRecords(data, target, account, existing);
  const inserted = [];
  if (rows.length) await transaction('readwrite', store => {
    for (const row of rows) {
      const key = [row.account, row.trip, row.kind, row.owner, row.id];
      store.getKey(key).onsuccess = event => {
        if (event.target.result === undefined) {
          store.add(row);
          inserted.push(key);
        }
      };
    }
  });
  return () => removeInsertedMedia(inserted);
}
