import { useEffect, useRef, useState } from 'react';
import { Link2, LockKeyhole } from 'lucide-react';
import './linkSharing.css';

export function LinkShareDialog({ trip, revoking = false, onCancel, onConfirm }) {
  const dialog = useRef(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    const element = dialog.current;
    element.showModal();
    return () => element.close();
  }, []);
  return (
    <dialog className="link-share-dialog" ref={dialog} aria-labelledby="link-share-title"
      onCancel={event => { event.preventDefault(); if (!busy) onCancel(); }}>
      <Link2 aria-hidden="true" size={22} />
      <h2 id="link-share-title">{revoking ? '공유를 해제할까요?' : '여행 일정을 공유할까요?'}</h2>
      <strong>{trip.name}</strong>
      {revoking ? (
        <>
          <p>기존 링크로 더 이상 일정을 열거나 수정할 수 없어요.</p>
          <section>
            <b>내 여행과 개인 기록은 유지됩니다</b>
            <p>공유 링크와 서버의 공유 사본만 삭제해요. 상대가 이미 내려받은 파일은 상대 기기에 남습니다.</p>
          </section>
        </>
      ) : (
        <>
          <p>링크를 가진 사람은 일정을 볼 수 있고 참여하면 수정할 수 있어요.</p>
          <section>
            <b>함께 보는 내용</b>
            <p>여행 이름과 국가, 날짜, 일차별 장소와 예비 목록, 방문 시간, 위치</p>
            <b><LockKeyhole aria-hidden="true" size={14} />공유하지 않는 내용</b>
            <p>일기, 사진, 메모, 지출과 예산, 항공·숙소 정보, 첨부 파일, 체크리스트</p>
          </section>
          <p>장소 이름이나 주소에 사적인 내용을 적었다면 먼저 수정해 주세요.</p>
        </>
      )}
      <div className="link-share-actions">
        <button type="button" onClick={onCancel} disabled={busy}>취소</button>
        <button type="button" className={revoking ? 'link-revoke' : 'link-primary'} disabled={busy}
          onClick={async () => { setBusy(true); try { await onConfirm(); } finally { setBusy(false); } }}>
          {revoking ? (busy ? '해제 중…' : '공유 해제하기') : (busy ? '링크 만드는 중…' : '일정만 공유하기')}
        </button>
      </div>
    </dialog>
  );
}

function ScheduleSummary({ label, trip }) {
  const group = (name, items) => !items?.length ? null : (
    <li key={name}><b>{name}</b> {items.map(item =>
      [item.time, item.displayName || item.name, item.loc].filter(Boolean).join(' ')
    ).join(' → ')}</li>
  );
  return (
    <section>
      <strong>{label} · {trip.name}</strong>
      {(trip.country || trip.startDate || trip.endDate) && (
        <p>{[trip.country, trip.startDate, trip.endDate].filter(Boolean).join(' · ')}</p>
      )}
      <ul>
        {trip.itinerary?.map((day, index) => group((index + 1) + '일차', day.items))}
        {group('예비 목록', trip.reserveItems)}
      </ul>
    </section>
  );
}

export function SharedEditNotices({ trips, online, resolve }) {
  if (!trips.length) return null;
  return (
    <div className="share-notices">
      {trips.map(trip => {
        const { conflict, error, blocked, protectsPrivate } = trip.sharedDraft;
        return (
          <div key={trip.id} className="share-notice" role={error || conflict ? 'alert' : 'status'}>
            {conflict ? (
              <>
                <b>{protectsPrivate ? '개인 기록이 있는 장소가 공유 일정에서 빠졌어요' : '다른 사람이 먼저 일정을 수정했어요'}</b>
                <p>{protectsPrivate
                  ? '내 수정본에 기록을 보관하거나, 내 수정을 적용해 장소를 다시 공유할 수 있어요.'
                  : '내 변경은 기기에 보관했어요. 두 일정을 비교해 주세요.'}</p>
                <div className="share-compare">
                  <ScheduleSummary label="내 수정" trip={trip} />
                  <ScheduleSummary label="공유 일정" trip={conflict} />
                </div>
                <div className="link-share-actions">
                  <button type="button" onClick={() => resolve(trip, 'server')}>내 수정본 복사 후 공유 일정 받기</button>
                  <button type="button" className="link-primary" onClick={() => resolve(trip, 'mine')}>내 수정 적용</button>
                </div>
              </>
            ) : (
              <>
                <b>{trip.name} · 공유 대기 중</b>
                <p>내 수정은 이 기기에 저장했습니다. {error || (online ? '공유 일정에 반영하고 있어요.' : '연결되면 다시 전송합니다.')}</p>
                {error && (
                  <div className="link-share-actions">
                    <button type="button" disabled={!online} onClick={() => resolve(trip, 'retry')}>다시 시도</button>
                    {blocked && !trip.sharedManagementToken && (
                      <button type="button" onClick={() => resolve(trip, 'detach')}>공유에서 나와 내 여행으로 보관</button>
                    )}
                  </div>
                )}
              </>
            )}
          </div>
        );
      })}
    </div>
  );
}
