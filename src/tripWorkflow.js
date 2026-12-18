export function isCollaborativeCopy(trip) {
  return Boolean(trip?.sharedId && (trip.sharedSourceTripID != null || trip.id === 'shared-' + trip.sharedId));
}

export function tripDisplayTitle(trip) {
  return isCollaborativeCopy(trip) ? '공동 편집본 · ' + trip.name : trip?.name;
}

export function removeShareMetadata(trip) {
  const local = { ...trip };
  for (const field of ['sharedId', 'sharedManagementToken', 'sharedDraft', 'sharedSourceTripID', 'shareMode']) delete local[field];
  return local;
}

// Old copies can retain the link code in their ID even after detaching.
export function containsLinkID(id, sharedId) {
  return Boolean((sharedId && id === 'shared-' + sharedId) ||
    /^shared-[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id));
}

export function privateBackupTrip(trip) {
  const copy = removeShareMetadata(trip);
  delete copy.localOnly;
  if (containsLinkID(trip.id, trip.sharedId)) delete copy.id;
  return copy;
}

function validDate(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return '';
  const date = new Date(value);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value ? value : '';
}

// Date-only ISO strings parse at UTC midnight, independent of the device's DST offset.
export function tripDayCount(start, end) {
  if (!validDate(start) || !validDate(end) || start > end) return 0;
  return (Date.parse(end) - Date.parse(start)) / 86400000 + 1;
}

export function getTripStatus(trip, today) {
  const start = validDate(trip?.startDate);
  const end = validDate(trip?.endDate) || start;
  if (!start) return 'unknown';
  if (today < start) return 'upcoming';
  return today > end ? 'past' : 'ongoing';
}

export function groupTripsByStatus(trips, today) {
  const groups = [
    { key: 'ongoing', label: '여행 중', trips: [] },
    { key: 'upcoming', label: '다가오는 여행', trips: [] },
    { key: 'past', label: '지난 여행', trips: [] },
    { key: 'unknown', label: '날짜 미정', trips: [] }
  ];
  const groupsByKey = new Map(groups.map(group => [group.key, group.trips]));
  for (const trip of trips) groupsByKey.get(getTripStatus(trip, today)).push(trip);

  for (const group of groups) {
    if (group.key === 'unknown') continue;
    const direction = group.key === 'upcoming' ? 1 : -1;
    group.trips.sort((first, second) => direction * first.startDate.localeCompare(second.startDate));
  }
  return groups.filter(group => group.trips.length);
}
