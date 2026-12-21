import { LOCAL_SYNC_TRIPS_KEY } from './localSyncStorage.js';

const deviceLock = 'tripplot.local.trips';
const stampKey = 'tripplot.local.trips.written';

// Web Locks serialize writers but a renderer can be granted the next lock
// while it still has a stale localStorage replica. Record just one sequence
// number in IndexedDB, whose committed transactions are shared across tabs.
// No trip contents or account identifiers are copied into this database.
async function openReceipts() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open('tripplot-local-writes', 1);
    request.onupgradeneeded = () => request.result.createObjectStore('receipts');
    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve(request.result);
  });
}

function receipt(db, value) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction('receipts', value === undefined ? 'readonly' : 'readwrite');
    const store = tx.objectStore('receipts');
    const request = value === undefined ? store.get(stampKey) : store.put(value, stampKey);
    tx.oncomplete = () => resolve(request.result);
    tx.onabort = () => reject(tx.error);
  });
}

const visibleStamp = () => Number(localStorage.getItem(stampKey)) || 0;

function waitForStorage(stamp) {
  if (!stamp || visibleStamp() >= stamp) return;
  // Clearing localStorage separately from IndexedDB can leave an old receipt.
  if (!visibleStamp() && Date.now() - stamp > 30000) return;
  return new Promise((resolve, reject) => {
    const finish = () => {
      clearTimeout(timer);
      window.removeEventListener('storage', check);
      if (visibleStamp() >= stamp) resolve();
      else reject(new Error('다른 탭의 저장이 아직 반영되지 않았습니다. 잠시 후 다시 시도해 주세요.'));
    };
    const check = () => { if (visibleStamp() >= stamp) finish(); };
    const timer = setTimeout(finish, 2000);
    window.addEventListener('storage', check);
    check();
  });
}

async function writeDeviceTrips(action, tripsKey) {
  // Some private browsers allow localStorage but disable IndexedDB.
  const db = await openReceipts().catch(() => null);
  if (!db) return action();
  try {
    const latest = await receipt(db).catch(() => undefined);
    await waitForStorage(latest);
    const before = localStorage.getItem(tripsKey);
    const result = await action();
    if (before !== localStorage.getItem(tripsKey)) {
      // The marker follows the trip data in localStorage's ordered updates.
      // A receipt failure must not undo a successful user save.
      const stamp = Math.max(Date.now(), visibleStamp() + 1);
      try {
        localStorage.setItem(stampKey, String(stamp));
        await receipt(db, stamp);
      } catch {
        // Keep the Web Lock even where extra storage is unavailable.
      }
    }
    return result;
  } finally {
    db.close();
  }
}

export function withTripLock(action, name = deviceLock, { ifAvailable = false, busy, tripsKey = LOCAL_SYNC_TRIPS_KEY } = {}) {
  if (!globalThis.navigator?.locks?.request) return Promise.resolve().then(action);
  return navigator.locks.request(name, { ifAvailable }, lock => {
    if (!lock) return busy;
    return name === deviceLock ? writeDeviceTrips(action, tripsKey) : action();
  });
}
