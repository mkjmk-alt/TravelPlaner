import { withTripLock } from './sync/tripLock.js';

export function teamSeed(trip) {
  if (trip.localOnly) throw new Error('기기 전용 여행은 공유할 수 없어요.');
  const items = (trip.itinerary || []).flatMap((section, index) =>
    (section.items || []).map((place) => ({
      id: crypto.randomUUID(),
      kind: 'place',
      data: {
        name: String(place.displayName || place.name || '장소'),
        day: index + 1,
        time: /^([01]\d|2[0-3]):[0-5]\d$/.test(place.time) ? place.time : '',
        loc: typeof place.loc === 'string' ? place.loc : '',
      },
    })),
  );
  return { id: crypto.randomUUID(), name: trip.name.trim(), items };
}

export function teamChange(item, data, remove = false) {
  return {
    operation: crypto.randomUUID(),
    revision: item.revision || 0,
    remove,
    item: { id: item.id, kind: item.kind, data },
  };
}

// One storage key per intent keeps an acknowledgement in another tab from
// erasing later edits. Resending the same operation cannot create a second row.
export function teamQueue(storage, actor, trip) {
  const prefix = 'tripplot.team.write.' + actor + '.' + trip + '.';
  function all() {
    const keys = Array.from({ length: storage.length }, (_, i) => storage.key(i));
    return keys
      .filter((key) => key?.startsWith(prefix))
      .map((key) => JSON.parse(storage.getItem(key)))
      .filter(Boolean);
  }
  function add(intent) {
    storage.setItem(prefix + intent.operation, JSON.stringify(intent));
  }
  function discard(intent) {
    storage.removeItem(prefix + intent.operation);
  }
  function latest(intent) {
    return JSON.parse(storage.getItem(prefix + intent.operation) || 'null');
  }
  function approve(intent) {
    const stored = latest(intent);
    if (!stored?.needsApproval) return;
    // Keep the original identity and revision. A newer remote edit must still conflict.
    delete stored.needsApproval;
    add(stored);
  }
  function flush(send) {
    // A waiting tab can still see a stale storage snapshot when the first
    // lock is released. Skip that tick and read the queue on the next poll.
    return withTripLock(() => drain(send), prefix, { ifAvailable: true, busy: [] });
  }
  async function drain(send) {
    const blocked = [];
    for (const queued of all()) {
      const intent = latest(queued);
      if (!intent) continue;
      if (intent.needsApproval) {
        blocked.push({ status: 'forbidden', intent });
        continue;
      }
      if (intent.rejection) {
        blocked.push({ ...intent.rejection, intent });
        continue;
      }
      const result = await send(intent);
      if (result.status === 'ok') {
        discard(intent);
      } else if (result.status === 'forbidden') {
        // A cancelled operation in another tab must stay cancelled.
        if (!latest(intent)) continue;
        const held = { ...intent, needsApproval: true };
        add(held);
        blocked.push({ status: 'forbidden', intent: held });
      } else {
        // A server decision survives reload and polling. A transport failure
        // throws before this point and can retry the original operation.
        if (!latest(intent)) continue;
        const rejection = { status: result.status, current: result.current ?? null };
        const held = { ...intent, rejection };
        add(held);
        blocked.push({ ...rejection, intent: held });
      }
    }
    return blocked;
  }
  function resolve({ intent, current }, useMine) {
    if (!storage.getItem(prefix + intent.operation)) return;
    if (useMine && (current || !intent.remove)) {
      const target = current || { ...intent.item, id: crypto.randomUUID(), revision: 0 };
      add(teamChange(target, intent.item.data, intent.remove));
    }
    discard(intent);
  }
  return { all, add, flush, approve, resolve };
}

export function teamRows(saved, pending, issues) {
  const blocked = new Set(issues.map((x) => x.intent.operation));
  const rows = new Map(saved.map((x) => [x.id, x]));
  for (const change of pending) {
    if (change.needsApproval || change.rejection || blocked.has(change.operation)) continue;
    if (change.remove) rows.delete(change.item.id);
    else rows.set(change.item.id, { ...change.item, revision: change.revision });
  }
  return [...rows.values()];
}

// Joining may return only the ID. Enrich that row with the first actual snapshot.
export function teamListWith(trips, { id, name, role }) {
  const previous = trips.find((t) => t.id === id);
  const summary = { id, name: name || previous?.name || '공동 여행', role: role || previous?.role || '' };
  if (!previous) return [summary, ...trips];
  return trips.map((t) => (t.id === id ? summary : t));
}
