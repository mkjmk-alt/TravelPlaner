import { useCallback, useEffect, useMemo, useState } from 'react';
import { createPlaceCoordinateResolver, mapPlacePoint, missingCoordinateIDs } from './placeCoordinates';

export default function useMapPlaceCoordinates({ maps, itinerary, reserveItems, favorites }) {
  const key = useMemo(() => JSON.stringify(missingCoordinateIDs(itinerary, reserveItems, favorites)),
    [itinerary, reserveItems, favorites]);
  const resolve = useMemo(() => maps && createPlaceCoordinateResolver(maps), [maps]);
  const [snapshot, setSnapshot] = useState(null);

  useEffect(() => {
    if (!resolve || key === '[]') return;
    const ids = JSON.parse(key);
    const coordinates = new Map();
    let index = 0;
    let cancelled = false;
    const worker = async () => {
      while (!cancelled && index < ids.length) {
        const id = ids[index++];
        const point = await resolve(id);
        if (point) coordinates.set(id, point);
      }
    };
    Promise.all(Array.from({ length: Math.min(4, ids.length) }, worker)).then(() => {
      if (!cancelled) setSnapshot({ key, resolve, coordinates });
    });
    return () => { cancelled = true; };
  }, [key, resolve]);

  const coordinates = snapshot?.key === key && snapshot.resolve === resolve ? snapshot.coordinates : null;
  const getPoint = useCallback(place => mapPlacePoint(place, coordinates), [coordinates]);
  return { getPoint, ready: key === '[]' || Boolean(coordinates) };
}
