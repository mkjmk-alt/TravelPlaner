import { canonicalSyncJson } from './legacyUserStateImporter.js';
import { removeShareMetadata } from '../tripWorkflow.js';
import { applySchedule, sameSchedule, scheduleForLink } from '../sharedSchedule.js';

const idOf = trip => String(trip.id);
const indexByID = trips => new Map(trips.map(trip => [idOf(trip), trip]));
const equal = (a, b) => a === b || canonicalSyncJson(a) === canonicalSyncJson(b);
const changedKeys = (before, after) => [...new Set([...Object.keys(before), ...Object.keys(after)])]
  .filter(key => key !== 'updatedAt' && key !== 'sharedDraft' && !equal(before[key], after[key]));

function queueEdit(before, next, actor) {
  if (!next.sharedId || next.sharedId !== before.sharedId || next.localOnly || sameSchedule(before, next)) {
    return next;
  }
  // Keep the original common ancestor, even across successive offline edits.
  const draft = before.sharedDraft ?? { actor, base: scheduleForLink(before) };
  return { ...next, sharedDraft: { ...draft, version: crypto.randomUUID() } };
}

export function privateCopy(trip) {
  return {
    ...removeShareMetadata(trip), id: crypto.randomUUID(),
    name: trip.name + ' (내 수정본)', createdAt: Date.now(), updatedAt: Date.now()
  };
}

// The personal account owns journals and expenses. The device owns the
// management token and unsent edits, and only for the matching share link.
export function restoreLinkMetadata(remote, local, actor) {
  const next = { ...remote };
  delete next.sharedDraft;
  delete next.sharedManagementToken;
  if (!local?.sharedId || (next.sharedId && local.sharedId !== next.sharedId)) return next;
  const draft = local.sharedDraft;
  if (draft && draft.actor != null && draft.actor !== actor) return next;
  if (!next.sharedId) next.sharedId = local.sharedId;
  if (local.sharedManagementToken) next.sharedManagementToken = local.sharedManagementToken;
  if (local.sharedSourceTripID != null) {
    next.id = local.id;
    next.sharedSourceTripID = local.sharedSourceTripID;
  }
  if (!draft) return next;
  const restored = applySchedule(next, scheduleForLink(local));
  // Importing device data is not consent to publish a guest edit.
  restored.sharedDraft = draft.actor === actor ? draft : {
    ...draft, actor, blocked: true, version: crypto.randomUUID(),
    error: '로그인 전에 수정한 내용입니다. 공유하려면 확인 후 다시 시도해 주세요.'
  };
  return restored;
}

// Three-way merge: this tab's starting point, its edit, and the current device
// snapshot. Absence in an old tab must never delete another tab's new trip.
export function mergeTripEdits(before, proposed, stored, actor = null, onCopy) {
  const initial = indexByID(before);
  const desired = indexByID(proposed);
  const merged = indexByID(stored);
  const added = [];
  let conflicts = 0;
  for (const [id, original] of initial) {
    const current = merged.get(id);
    if (desired.has(id) || !current) continue;
    if (changedKeys(original, current).length) conflicts++;
    else merged.delete(id);
  }
  for (const [id, next] of desired) {
    const original = initial.get(id);
    const current = merged.get(id);
    if (!original && !current) {
      added.push(next);
      continue;
    }
    const keys = original ? changedKeys(original, next) : [];
    if (original && !keys.length) continue;
    if (current && !changedKeys(current, next).length) continue;
    // A schedule edit can affect several coupled fields (e.g. moving to
    // reserve). Do not combine halves of two independent schedule operations.
    const incompatible = !original || !current ||
      (current.sharedDraft && current.sharedDraft.actor !== actor) ||
      // Never publish a stale editor's input to a new audience.
      (current.sharedId && current.sharedId !== original.sharedId && !sameSchedule(original, next)) ||
      (!sameSchedule(original, current) && !sameSchedule(original, next) && !sameSchedule(current, next)) ||
      keys.some(key => !equal(original[key], current[key]) && !equal(current[key], next[key]));
    if (incompatible) {
      const copy = privateCopy(next);
      added.push(copy);
      onCopy?.(next, copy);
      conflicts++;
      continue;
    }
    const updated = { ...current };
    for (const key of keys) {
      if (Object.hasOwn(next, key)) updated[key] = next[key];
      else delete updated[key];
    }
    if (next.updatedAt !== original.updatedAt) updated.updatedAt = next.updatedAt;
    if (!updated.sharedId) delete updated.sharedDraft;
    merged.set(id, queueEdit(current, updated, actor));
  }

  // Preserve the most recent order unless the user actually reordered trips.
  const wanted = [...desired.keys()].filter(id => initial.has(id) && merged.has(id));
  const prior = [...initial.keys()].filter(id => desired.has(id) && merged.has(id));
  let order = [...merged.keys()];
  if (wanted.some((id, i) => id !== prior[i])) {
    let i = 0;
    order = order.map(id => initial.has(id) && desired.has(id) ? wanted[i++] : id);
  }
  return { trips: [...added, ...order.map(id => merged.get(id))], conflicts };
}

export function canRemoveTrip(stored, source) {
  const current = stored.find(item => item.id === source.id);
  return Boolean(current && !changedKeys(source, current).length);
}

export async function revokeLink(trip, request, accessToken = '') {
  try {
    await request({
      method: 'DELETE',
      id: trip.sharedId,
      accessToken: trip.sharedManagementToken ? '' : accessToken,
      managementToken: trip.sharedManagementToken
    });
  } catch (error) {
    // A retry after a lost response can find the exact link already gone.
    if (error.status !== 404) throw error;
  }
}

export function detachLink(stored, source) {
  return stored.map(item => item.id === source.id && item.sharedId === source.sharedId
    ? removeShareMetadata(item) : item);
}

// Do not publish a URL until this device can manage the link. The callback
// commits the receipt and the most recent trip inside the local write lock.
export async function publishLink(trip, request, save, accessToken = '') {
  const data = await request({
    method: 'POST', tripData: { ...scheduleForLink(trip), shareMode: 'collaborative' }, accessToken
  });
  try {
    await save(data);
  } catch (error) {
    try {
      await request({ method: 'DELETE', id: data.id, managementToken: data.management_token });
    } catch (cleanup) {
      if (cleanup.status !== 404) {
        throw new Error('링크를 저장하지 못했고 서버의 공유 해제도 확인하지 못했습니다. 연결 상태를 확인해 주세요.');
      }
    }
    throw error;
  }
  return data;
}

export function attachLink(stored, source, data) {
  const current = stored.find(item => item.id === source.id);
  if (!current || current.sharedId || !sameSchedule(source, current)) {
    throw new Error('다른 탭에서 여행이 변경되었습니다. 최신 일정을 확인한 뒤 다시 공유해 주세요.');
  }
  if (!data.management_token) throw new Error('공유 관리 정보를 받지 못했습니다.');
  return stored.map(item => item === current ? {
    ...current, sharedId: data.id, shareMode: 'collaborative', sharedManagementToken: data.management_token
  } : item);
}

// All requests run outside the short local-storage lock. A PATCH always
// includes the timestamp read with the exact schedule being replaced.
export async function exchangeSchedule(trip, request) {
  const id = trip.sharedId;
  const draft = trip.sharedDraft;
  if (draft?.conflict || draft?.blocked) return null;
  const read = () => request({ id });
  try {
    const remote = await read();
    if (!draft) return sameSchedule(trip, remote.trip_data) ? null : { incoming: remote.trip_data };
    // A previous PATCH may have succeeded just before the network dropped.
    if (sameSchedule(trip, remote.trip_data)) return { saved: true };
    if (!sameSchedule(draft.base, remote.trip_data)) return { conflict: remote.trip_data };
    if (!remote.updated_at) return { blocked: true, error: '공유 일정의 저장 시각을 확인할 수 없습니다.' };
    await request({
      method: 'PATCH', id, tripData: scheduleForLink(trip), expectedUpdatedAt: remote.updated_at,
      managementToken: trip.sharedManagementToken || ''
    });
    return { saved: true };
  } catch (error) {
    if (!draft) return null;
    if (error.status === 409) {
      try {
        const latest = await read();
        return sameSchedule(trip, latest.trip_data) ? { saved: true } : { conflict: latest.trip_data };
      } catch {
        // A failed conflict read must not turn into an automatic overwrite.
        return { blocked: true, error: '다른 수정이 있습니다. 최신 일정을 다시 확인해 주세요.' };
      }
    }
    return {
      blocked: error.status >= 400 && error.status < 500 && ![408, 429].includes(error.status),
      error: error.status ? error.message : '연결 후 다시 전송합니다.'
    };
  }
}

function clearDraft(trip) {
  const clean = { ...trip };
  delete clean.sharedDraft;
  return clean;
}

export function removedPlaces(before, after) {
  const places = trip => [...(trip.itinerary || []).flatMap(day => day.items || []), ...(trip.reserveItems || [])];
  const remaining = new Set(places(after).map(item => item.id));
  return places(before).filter(item => item.id == null || !remaining.has(item.id));
}

export function finishExchange(current, sent, result, { actor = null, reservationOwners = new Set() } = {}) {
  if (!result || !current || current.sharedId !== sent.sharedId || current.id !== sent.id) return current;
  const active = current.sharedDraft;
  if (result.incoming) {
    if (active || !sameSchedule(current, sent)) return current;
    const wouldLoseDetails = removedPlaces(current, result.incoming).some(item =>
      reservationOwners.has(item.id) || [item.memo, item.reservationNumber, item.reservationUrl, item.menuURL]
        .some(value => typeof value === 'string' && value.trim())
    );
    if (wouldLoseDetails) {
      return { ...current, sharedDraft: {
        actor, version: crypto.randomUUID(), protectsPrivate: true,
        base: scheduleForLink(current), conflict: scheduleForLink(result.incoming)
      } };
    }
    return applySchedule(current, result.incoming);
  }
  if (!active || active.actor !== sent.sharedDraft?.actor) return current;
  if (active.version !== sent.sharedDraft.version) {
    // A newer edit was saved during this request. Only advance its ancestor.
    if (result.saved && sameSchedule(active.base, sent.sharedDraft.base)) {
      return { ...current, sharedDraft: { ...active, base: scheduleForLink(sent) } };
    }
    return current;
  }
  if (result.saved) return clearDraft(current);
  if (result.conflict) {
    return { ...current, sharedDraft: { ...active, conflict: scheduleForLink(result.conflict) } };
  }
  if (active.error === result.error && active.blocked === result.blocked) return current;
  return { ...current, sharedDraft: { ...active, ...result } };
}

export function resolveShare(trip, choice) {
  const draft = trip.sharedDraft;
  if (!draft) return trip;
  if (choice === 'detach' && draft.blocked) return removeShareMetadata(trip);
  if (choice === 'server' && draft.conflict) return clearDraft(applySchedule(trip, draft.conflict));
  const base = choice === 'mine' && draft.conflict ? draft.conflict : draft.base;
  return { ...trip, sharedDraft: { actor: draft.actor, base, version: crypto.randomUUID() } };
}
