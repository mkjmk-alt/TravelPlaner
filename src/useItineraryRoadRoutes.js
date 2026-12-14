import { useEffect, useMemo, useState } from 'react';
import { createAccountRoadRouteResolver, getRouteSegmentCount, koreanRouteLinks, resolveRoadRouteGroups } from './itineraryRoutes';

export default function useItineraryRoadRoutes({ groups, settings, isReady, session }) {
  const accountID = session?.access_token && session.user?.id;
  const resolver = useMemo(() => createAccountRoadRouteResolver(accountID), [accountID]);
  const [snapshot, setSnapshot] = useState(null);
  const [retry, setRetry] = useState(0);
  const externalRoutes = useMemo(() => settings.mode === 'road'
    ? koreanRouteLinks(groups, settings.travelMode) : [], [groups, settings.mode, settings.travelMode]);
  const total = getRouteSegmentCount(groups) - externalRoutes.length;
  const requestKey = settings.mode === 'road' && total > 0
    ? JSON.stringify({ groups, travelMode: settings.travelMode })
    : '';

  useEffect(() => {
    if (!isReady || !requestKey || !accountID) return;
    const controller = new AbortController();
    // Schedule only the settled order when users reorder items or change days.
    const timer = setTimeout(async () => {
      try {
        const resolveRoute = (origin, destination, mode) => resolver(origin, destination, mode, session);
        if (controller.signal.aborted) return;
        const request = JSON.parse(requestKey);
        const result = await resolveRoadRouteGroups({ ...request, resolveRoute, signal: controller.signal });
        if (!controller.signal.aborted) setSnapshot({ key: requestKey, retry, resolver, ...result });
      } catch (error) {
        if (!controller.signal.aborted && error?.name !== 'AbortError') {
          setSnapshot({ key: requestKey, retry, resolver, segments: [], failures: [], warnings: [], error: 'unavailable' });
        }
      }
    }, 300);
    return () => {
      clearTimeout(timer);
      controller.abort();
    };
  }, [isReady, requestKey, retry, accountID, resolver, session]);

  const current = snapshot?.resolver === resolver && snapshot.key === requestKey && snapshot.retry === retry ? snapshot : null;
  const guest = Boolean(requestKey && !accountID);
  return {
    segments: current?.segments || [],
    failures: current?.failures || [],
    warnings: current?.warnings || [],
    error: guest ? 'login' : current?.error || null,
    status: guest ? 'error' : !requestKey || !isReady ? 'idle' : !current ? 'loading' : current.error ? 'error' : 'ready',
    total,
    externalRoutes,
    requestKey,
    retry,
    onRetry: () => setRetry(value => value + 1)
  };
}
