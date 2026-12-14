import { isKoreanRoutePoint, kakaoDirectionsURL } from './koreaRoutes.js';

export const ROUTE_SETTINGS_STORAGE_KEY = 'tripplot_map_route_settings';

export const normalizeRouteSettings = settings => ({
  mode: settings?.mode === 'road' ? 'road' : 'straight',
  travelMode: settings?.travelMode === 'WALKING' ? 'WALKING' : 'DRIVING'
});

export const getRoutePoint = point => {
  if (!point) return null;
  const rawLat = typeof point.lat === 'function' ? point.lat() : point.lat;
  const rawLng = typeof point.lng === 'function' ? point.lng() : point.lng;
  const isNumeric = value => (typeof value === 'number' || typeof value === 'string') && String(value).trim() !== '';
  if (!isNumeric(rawLat) || !isNumeric(rawLng)) return null;
  const lat = Number(rawLat);
  const lng = Number(rawLng);
  return Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180
    ? { lat, lng }
    : null;
};

const parseDay = day => Number.parseInt(String(day).replace(/[^0-9]/g, ''), 10) || 0;

export const buildItineraryRouteGroups = ({ itinerary = [], activeDay, showFullRoute = false, getPoint = getRoutePoint }) => {
  if (!showFullRoute && (activeDay === 'reserve' || !parseDay(activeDay))) return [];
  const groups = [];
  let previousDayEnd = null;
  itinerary.forEach((plan, index) => {
    const day = parseDay(plan.day) || index + 1;
    if (!showFullRoute && day !== parseDay(activeDay)) return;
    const items = plan.items || [];
    const id = 'day-' + plan.day + '-' + index;
    let group = null;
    let lastStop = null;
    items.forEach((item, itemIndex) => {
      const point = getPoint(item);
      // A missing stop breaks the route. Do not charge for a shortcut over it.
      if (!point) {
        group = null;
        lastStop = null;
        return;
      }
      const label = [item.displayName, item.name].find(value => typeof value === 'string' && value.trim())
        || (day + '일차 ' + (itemIndex + 1) + '번');
      if (showFullRoute && !itemIndex && previousDayEnd) {
        groups.push({
          id: 'bridge-' + previousDayEnd.id + '-' + id, kind: 'bridge',
          points: [previousDayEnd.point, point], labels: [previousDayEnd.label, label]
        });
      }
      if (!group) {
        group = {
          id: itemIndex ? id + '-part-' + itemIndex : id, kind: 'day', day, colorIndex: index,
          continuation: groups.at(-1)?.day === day, points: [], labels: []
        };
        groups.push(group);
      }
      group.points.push(point);
      group.labels.push(label);
      lastStop = { id, point, label };
    });
    if (items.length) previousDayEnd = lastStop;
  });
  return groups;
};

const getRouteTasks = groups => groups.flatMap(group => {
  const points = group.points;
  return points.slice(1).flatMap((destination, index) => {
    const origin = points[index];
    if (!getRoutePoint(origin) || !getRoutePoint(destination)) return [];
    return Number(origin.lat) === Number(destination.lat) && Number(origin.lng) === Number(destination.lng)
      ? []
      : [{ id: `${group.id}-segment-${index}`, group, origin, destination, index }];
  });
});

// A cross-border leg has no domestic road connection either, but cannot open in Kakao.
const needsExternalRoute = ({ origin, destination }) =>
  isKoreanRoutePoint(origin) || isKoreanRoutePoint(destination);

export function koreanRouteLinks(groups, travelMode) {
  return getRouteTasks(groups).filter(needsExternalRoute).map(({ id, group, origin, destination, index }) => ({
    id,
    from: group.labels?.[index] || '출발',
    to: group.labels?.[index + 1] || '도착',
    url: isKoreanRoutePoint(origin) && isKoreanRoutePoint(destination)
      ? kakaoDirectionsURL(origin, destination, travelMode) : null
  }));
}

export const getRouteSegmentCount = groups => getRouteTasks(groups).length;

const routeError = code => Object.assign(new Error(code), { code });

const getRouteErrorKind = error => {
  const code = String(error?.code || '').toUpperCase();
  const message = `${code} ${error?.message || ''}`.toUpperCase();
  if (code === 'ACCOUNT_LIMIT') return 'account-limit';
  if (code === 'SERVICE_LIMIT') return 'service-limit';
  if (code === 'LOGIN_REQUIRED') return 'login';
  if (code === '5' || /ZERO_RESULTS|NOT_FOUND|NO_ROUTE|INVALID_ARGUMENT/.test(message)) return 'no-route';
  if (code === '8' || /RESOURCE_EXHAUSTED|OVER_QUERY_LIMIT|QUOTA|RATE_LIMIT/.test(message)) return 'quota';
  if (code === '7' || /PERMISSION|REQUEST_DENIED|API_NOT|BILLING|API_KEY|FORBIDDEN/.test(message)) return 'permission';
  return 'unavailable';
};

// Keep successful paths in bounded session memory, never in local storage or
// trip backups. In-flight deduplication also covers rapid view/day switching.
export const createRoadRouteResolver = ({ computeRoutes, cacheLimit = 128 }) => {
  const cache = new Map();
  return (origin, destination, travelMode, token) => {
    const request = {
      origin: getRoutePoint(origin),
      destination: getRoutePoint(destination),
      travelMode,
      fields: ['path', 'warnings'],
      polylineQuality: 'HIGH_QUALITY'
    };
    const key = JSON.stringify(request);
    if (cache.has(key)) {
      const cached = cache.get(key);
      cache.delete(key);
      cache.set(key, cached);
      return cached;
    }
    const pending = Promise.resolve().then(() => computeRoutes(request, token)).then(response => {
      const route = response?.routes?.[0];
      const path = (route?.path || []).map(getRoutePoint).filter(Boolean);
      if (path.length < 2) throw routeError('NO_ROUTE');
      return { path, warnings: (route.warnings || []).filter(warning => typeof warning === 'string') };
    }).catch(error => {
      if (cache.get(key) === pending) cache.delete(key);
      throw error;
    });
    cache.set(key, pending);
    while (cache.size > cacheLimit) cache.delete(cache.keys().next().value);
    return pending;
  };
};

export function createAccountRoadRouteResolver(accountID, fetcher = fetch) {
  const resolve = createRoadRouteResolver({
    computeRoutes: async ({ origin, destination, travelMode }, token) => {
      const response = await fetcher('/api/road-routes', {
        method: 'POST',
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: JSON.stringify({ origin, destination, travelMode })
      });
      const result = await response.json();
      if (!response.ok) throw routeError(result?.code || 'UNAVAILABLE');
      return { routes: [result] };
    }
  });
  return (origin, destination, travelMode, session) => {
    if (!accountID || session?.user?.id !== accountID || !session.access_token) {
      return Promise.reject(routeError('LOGIN_REQUIRED'));
    }
    return resolve(origin, destination, travelMode, session.access_token);
  };
}

export function getDisplayedRoutes(groups, mode, roadSegments) {
  if (mode !== 'road') return groups.filter(group => group.points.length > 1).map(group => ({ ...group, path: group.points }));
  const roads = new Map(roadSegments.map(segment => [segment.id, segment]));
  return getRouteTasks(groups).map(({ id, group, origin, destination }) =>
    roads.get(id) || { ...group, id, fallback: true, path: [origin, destination] });
}

export const resolveRoadRouteGroups = async ({ groups, resolveRoute, travelMode = 'DRIVING', signal }) => {
  const tasks = getRouteTasks(groups).filter(task => !needsExternalRoute(task));
  const results = new Array(tasks.length);
  const failures = [];
  let nextIndex = 0;
  let error = null;
  const throwIfAborted = () => {
    if (signal?.aborted) throw Object.assign(new Error('Route request cancelled'), { name: 'AbortError' });
  };
  const worker = async () => {
    while (nextIndex < tasks.length && !error) {
      throwIfAborted();
      const index = nextIndex++;
      const { id, group, origin, destination } = tasks[index];
      try {
        const route = await resolveRoute(origin, destination, travelMode);
        throwIfAborted();
        if (!route?.path || route.path.length < 2) throw routeError('NO_ROUTE');
        results[index] = {
          id, groupId: group.id, kind: group.kind, day: group.day,
          colorIndex: group.colorIndex, path: route.path, warnings: route.warnings || []
        };
      } catch (cause) {
        throwIfAborted();
        const kind = getRouteErrorKind(cause);
        failures.push({ id, error: kind });
        if (kind !== 'no-route') error = kind;
      }
    }
  };
  // A small queue prevents long trips from flooding the directions service.
  await Promise.all(Array.from({ length: Math.min(2, tasks.length) }, worker));
  throwIfAborted();
  const segments = results.filter(Boolean);
  const warnings = segments.flatMap(segment => segment.warnings)
    .filter(message => typeof message === 'string' && message.trim()).map(message => message.trim());
  if (segments.length && travelMode === 'WALKING') {
    warnings.unshift('Google 도보 경로는 베타 서비스로, 일부 보도나 보행로가 누락될 수 있어요.');
  }
  return {
    segments,
    failures,
    total: tasks.length,
    error,
    warnings: [...new Set(warnings)]
  };
};
