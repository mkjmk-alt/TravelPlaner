import { canonicalSyncJson } from './sync/legacyUserStateImporter.js';

export const MAX_BACKUP_BYTES = 20 * 1024 * 1024;

const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const validID = id => (typeof id === 'string' && id.trim().length > 0) || Number.isSafeInteger(id);

function privateTrip(value) {
  const trip = { ...value };
  for (const key of ['sharedId', 'sharedManagementToken', 'localOnly']) delete trip[key];
  return trip;
}

export async function readTripBackup(file) {
  if (file.size > MAX_BACKUP_BYTES) throw new Error('20 MiB 이하의 여행 백업을 선택해주세요.');
  const bytes = await file.arrayBuffer();
  const hash = await crypto.subtle.digest('SHA-256', bytes);
  const digest = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, '0')).join('');
  let data;
  try {
    data = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
  } catch {
    throw new Error('UTF-8 형식의 여행 JSON 파일을 선택해주세요.');
  }
  if (!isObject(data) || typeof data.name !== 'string' || !data.name.trim() ||
      !Array.isArray(data.itinerary) || !data.itinerary.length || data.itinerary.length > 100) {
    throw new Error('여행 이름과 1~100일의 일정이 있는 백업을 선택해주세요.');
  }
  for (const key of ['expenses', 'reserveItems', 'journalEntries', 'checklist', 'settlementParticipants']) {
    if (data[key] !== undefined && (!Array.isArray(data[key]) || !data[key].every(isObject))) throw new Error('백업의 목록 형식을 확인해주세요.');
  }
  for (const key of ['budgetSettings', 'travelDetails', 'reminders']) {
    if (data[key] !== undefined && !isObject(data[key])) throw new Error('백업의 여행 설정 형식을 확인해주세요.');
  }
  let places = data.reserveItems?.length || 0;
  for (const day of data.itinerary) {
    if (!isObject(day) || !Array.isArray(day.items) || !day.items.every(isObject)) throw new Error('일차별 장소 목록을 확인해주세요.');
    places += day.items.length;
  }
  if (places > 10000) throw new Error('장소는 최대 10,000개까지 가져올 수 있어요.');
  // A missing legacy ID must resolve to the same value when either client imports the file.
  const keys = new Set();
  function normalizePlaces(items, prefix) {
    return items.map((item, index) => {
      const id = item.id ?? `import-${digest}-${prefix}${index}`;
      if (!validID(id) || keys.has(id)) throw new Error('일정에 중복되거나 잘못된 장소 ID가 있어요.');
      keys.add(id);
      const name = typeof item.name === 'string' && !item.name.trim() ? item.displayName : item.name ?? item.displayName;
      if (typeof name !== 'string' || !name.trim()) throw new Error('장소 이름을 확인해주세요.');
      if (item.time && !/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(item.time)) throw new Error('일정 시간을 확인해주세요.');
      return { ...item, id, name };
    });
  }
  data.itinerary = data.itinerary.map((day, index) => ({
    ...day, day: index + 1, items: normalizePlaces(day.items, 'day-' + (index + 1) + '-item-')
  }));
  if (data.reserveItems) data.reserveItems = normalizePlaces(data.reserveItems, 'reserve-');
  if (data.id != null && !validID(data.id)) throw new Error('여행 ID를 확인해주세요.');
  if (data.id != null) data.id = String(data.id);
  for (const field of ['createdAt', 'updatedAt']) {
    if (data[field] != null && !Number.isSafeInteger(data[field])) throw new Error('여행 저장 시각을 확인해주세요.');
  }
  for (const field of ['startDate', 'endDate']) {
    if (!data[field]) continue;
    const date = new Date(data[field]);
    if (typeof data[field] !== 'string' || !Number.isFinite(date.getTime()) ||
        date.toISOString().slice(0, 10) !== data[field]) throw new Error('여행 날짜를 확인해주세요.');
  }
  if (data.startDate && data.endDate) {
    const days = (Date.parse(data.endDate) - Date.parse(data.startDate)) / 86400000 + 1;
    if (days < 1 || days > 100) throw new Error('여행 기간은 1~100일로 설정해주세요.');
    while (data.itinerary.length < days) data.itinerary.push({ day: data.itinerary.length + 1, items: [] });
  } else if (data.startDate || data.endDate) {
    const duration = (data.itinerary.length - 1) * 86400000;
    data.startDate ||= new Date(Date.parse(data.endDate) - duration).toISOString().slice(0, 10);
    data.endDate ||= new Date(Date.parse(data.startDate) + duration).toISOString().slice(0, 10);
  }
  return { digest, data: privateTrip(data) };
}

export function planTripRestore(data, digest, trips, receiptID) {
  const originalID = validID(data.id) ? data.id : 'import-' + digest;
  const lookup = id => trips.find(trip => String(trip.id) === String(id));
  if (receiptID != null) {
    const previous = lookup(receiptID);
    return previous ? { kind: 'existing', id: previous.id } : { kind: 'deleted' };
  }
  const original = lookup(originalID);
  if (!original) return { kind: 'new', id: originalID };
  if (canonicalSyncJson(privateTrip(original)) === canonicalSyncJson(data)) return { kind: 'existing', id: original.id };
  return { kind: 'conflict' };
}
