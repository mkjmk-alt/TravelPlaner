import { useEffect, useRef, useState } from 'react';
import { Heart, Plus } from 'lucide-react';
import PlaceBusinessDetails from './PlaceBusinessDetails.jsx';
import { getGooglePlaceID } from './placeBusinessDetails.js';
import { fetchSavedPlaceDetails, getSavedPlacePresentation } from './savedPlacePresentation.js';

export default function SavedPlaceRow({ entry, maps, selected, onOpen, onSchedule, onRemove }) {
  const { place, position } = entry;
  const row = useRef(null);
  const [result, setResult] = useState(null);
  const { lookupID } = getSavedPlacePresentation(place);
  const details = result?.id === lookupID && result?.maps === maps ? result?.details : null;
  const presentation = getSavedPlacePresentation(place, details);
  const name = presentation.name || entry.name;
  const { address, fromGoogle } = presentation;

  useEffect(() => {
    if (!maps || !lookupID) return;
    let active = true;
    const load = () => {
      void fetchSavedPlaceDetails(maps, lookupID).then(details => {
        if (active) setResult({ id: lookupID, maps, details });
      });
    };
    if (typeof IntersectionObserver === 'undefined') {
      load();
      return () => { active = false; };
    }
    const observer = new IntersectionObserver(entries => {
      if (!entries.some(entry => entry.isIntersecting)) return;
      observer.disconnect();
      load();
    });
    observer.observe(row.current);
    return () => { active = false; observer.disconnect(); };
  }, [maps, lookupID]);

  return (
    <div ref={row} onClick={onOpen}
      style={{ display: 'flex', alignItems: 'center', gap: '12px', padding: '10px', backgroundColor: selected ? '#fef2f2' : 'transparent', borderRadius: '12px', cursor: position || getGooglePlaceID(place) ? 'pointer' : 'default', border: '1px solid transparent' }}>
      <div style={{ width: '42px', height: '42px', backgroundColor: 'white', borderRadius: '10px', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '21px', border: '1px solid #f3f4f6', flexShrink: 0 }}>{place.emoji || '📍'}</div>
      <div style={{ flex: 1, minWidth: 0 }}>
        <h3 style={{ fontSize: '13px', fontWeight: '800', color: '#111827', margin: '0 0 4px 0', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{name}</h3>
        <p style={{ fontSize: '10px', fontWeight: '700', color: '#9ca3af', margin: 0, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{address || '주소 정보 없음'}</p>
        {fromGoogle && <small className="itinerary-name-attribution" translate="no">Google Maps</small>}
        <PlaceBusinessDetails place={{ ...place, name, loc: address }} />
      </div>
      <div style={{ display: 'flex', gap: '6px', flexShrink: 0 }}>
        {onSchedule && (
          <button type="button" onClick={event => {
            event.stopPropagation();
            onSchedule({ ...place, name: entry.name, loc: entry.address, address: entry.address }, { name, address, fromGoogle });
          }}
            style={{ padding: '8px', backgroundColor: '#eff6ff', border: 'none', color: '#3b82f6', borderRadius: '9px', cursor: 'pointer', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
            aria-label={`${name} 일정에 추가`} title="일정에 추가">
            <Plus size={16} />
          </button>
        )}
        <button type="button" onClick={event => { event.stopPropagation(); onRemove(); }}
          style={{ padding: '8px', backgroundColor: '#fef2f2', border: 'none', color: '#ef4444', borderRadius: '9px', cursor: 'pointer', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
          title="즐겨찾기에서 제거">
          <Heart size={16} fill="currentColor" />
        </button>
      </div>
    </div>
  );
}
