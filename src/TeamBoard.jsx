import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ArrowLeft, X, Users, RefreshCw, Plus, Pencil, Trash2 } from 'lucide-react';
import { teamSeed, teamQueue, teamChange, teamRows, teamListWith } from './teamBoard.js';
import './teamBoard.css';

const roles = { owner: '소유자', editor: '편집자', viewer: '열람자' };
const types = {
  place: '일정',
  expense: '공동 경비',
  check: '체크리스트',
  note: '내 메모',
  personal: '내 지출',
};
const personal = (kind) => ['note', 'personal'].includes(kind);
const summary = (d) =>
  d
    ? [
        d.day && d.day + '일차',
        d.time,
        d.name,
        d.loc,
        d.amount,
        d.currency,
        d.checked === undefined ? '' : d.checked ? '완료' : '미완료',
      ]
        .filter(Boolean)
        .join(' · ')
    : '삭제됨';
function cached(key) {
  try {
    return JSON.parse(localStorage.getItem(key));
  } catch {
    return null;
  }
}
function remember(key, data) {
  try {
    localStorage.setItem(key, JSON.stringify(data));
  } catch {
    /* Saving an edit still requires a durable write. */
  }
}
function message(error) {
  if (!navigator.onLine || error instanceof TypeError)
    return '인터넷 연결을 확인해 주세요. 연결되면 다시 불러옵니다.';
  return error.message || '연결을 확인해 주세요. 전송 전 변경은 기기에 보관됩니다.';
}

function EntryForm({ item, onSave, onCancel }) {
  const [values, set] = useState(item.data);
  const field = (key, label, props = {}) => (
    <label>
      {label}
      <input
        value={values[key] ?? ''}
        onChange={(e) => set({ ...values, [key]: e.target.value })}
        {...props}
      />
    </label>
  );
  const money = ['expense', 'personal'].includes(item.kind);
  return (
    <form
      className="team-card team-edit"
      onSubmit={(e) => {
        e.preventDefault();
        const data = { ...values, name: values.name.trim() };
        if (data.day) data.day = Number(data.day);
        onSave(teamChange(item, data));
      }}
    >
      <strong>
        {types[item.kind]} {item.revision ? '수정' : '추가'}
      </strong>
      {field('name', item.kind === 'place' ? '장소 이름' : '내용', {
        required: true,
        maxLength: 1000,
        autoFocus: true,
      })}
      {item.kind === 'place' && (
        <>
          <div className="team-row">
            {field('day', '일차', { type: 'number', min: 1, max: 100, required: true })}
            {field('time', '방문 시간', { type: 'time' })}
          </div>
          {field('loc', '주소', { maxLength: 500 })}
        </>
      )}
      {money && (
        <div className="team-row">
          {field('amount', '금액', {
            required: true,
            inputMode: 'decimal',
            pattern: '[0-9]{1,12}([.][0-9]{1,2})?',
          })}
          {field('currency', '통화', { pattern: '[A-Z]{3}', maxLength: 3, required: true })}
        </div>
      )}
      <div className="team-row">
        <button type="button" onClick={onCancel}>
          취소
        </button>
        <button className="team-main" disabled={!values.name.trim()}>
          저장
        </button>
      </div>
    </form>
  );
}

function Room({ id, actor, call, leave, updateList }) {
  const key = 'tripplot.team.cache.' + actor + '.' + id;
  const [board, setBoard] = useState(() => cached(key));
  const [kind, setKind] = useState('place');
  const [editor, setEditor] = useState(null);
  const [notice, setNotice] = useState('');
  const [invitation, setInvitation] = useState(null);
  const code = invitation?.code;
  const [copied, setCopied] = useState(false);
  const [busy, setBusy] = useState(false);
  const [pending, setPending] = useState([]);
  const lock = useRef(false);
  const queue = useMemo(() => teamQueue(localStorage, actor, id), [actor, id]);
  const cursor = board?.cursor;
  useEffect(() => {
    if (!invitation) return;
    const timeout = setTimeout(() => setInvitation(null), Math.max(0, invitation.expiresAt - Date.now()));
    return () => clearTimeout(timeout);
  }, [invitation]);
  const refresh = useCallback(
    async (action, args = {}) => {
      if (lock.current) return;
      lock.current = true;
      setBusy(true);
      try {
        let inviteCode = code;
        if (action) {
          const result = await call(action, { id, ...args });
          if (result.status === 'conflict')
            throw Error('다른 사람이 수정해 되돌릴 수 없습니다. 새로고침해 주세요.');
          if (result.status !== 'ok') throw Error('권한 또는 입력 내용을 확인해 주세요.');
          if (action === 'delete') {
            localStorage.removeItem(key);
            updateList({ id }, true);
            queue.all().forEach((intent) => queue.resolve({ intent }, false));
            leave();
            return;
          }
          if (action === 'invite') {
            inviteCode = result.code;
            setInvitation({ code: inviteCode, expiresAt: result.expiresAt ?? Date.now() + 86400000 });
            setCopied(false);
          } else if (action === 'role' || action === 'cancel') {
            setInvitation(null);
            inviteCode = undefined;
          }
        }
        if (!navigator.onLine) throw Error('오프라인입니다. 연결되면 다시 확인합니다.');
        await queue.flush((intent) => call('write', { id, ...intent }));
        const next = await call('open', { id, since: cursor, inviteCode });
        if (next.inviteActive === false) setInvitation(null);
        if (next.status === 'forbidden') {
          localStorage.removeItem(key);
          updateList({ id }, true);
          setEditor(null);
          setBoard(null);
          throw Error('접근 권한이 없거나 삭제된 여행입니다. 여행이 삭제됐다면 목록에서 ‘내 기록’을 확인하세요.');
        }
        if (next.status === 'ok') {
          setBoard(next);
          remember(key, next);
          updateList(next);
        } else if (next.status !== 'unchanged') throw Error('여행 정보를 확인할 수 없어요.');
        setNotice('');
      } catch (error) {
        setNotice(message(error));
      } finally {
        lock.current = false;
        setBusy(false);
        setPending(queue.all());
      }
    },
    [call, code, cursor, id, key, leave, queue, updateList],
  );

  useEffect(() => {
    const tick = () => {
      if (!document.hidden) void refresh();
    };
    tick();
    const timer = setInterval(tick, 5000);
    window.addEventListener('online', tick);
    document.addEventListener('visibilitychange', tick);
    return () => {
      clearInterval(timer);
      window.removeEventListener('online', tick);
      document.removeEventListener('visibilitychange', tick);
    };
  }, [refresh]);
  function send(intent) {
    try {
      if (queue.all().some((x) => x.item.id === intent.item.id))
        throw Error('이 항목에 전송 대기 중인 수정이 있어요.');
      queue.add(intent);
      setPending(queue.all());
      setEditor(null);
      void refresh();
    } catch (error) {
      setNotice(message(error));
    }
  }
  function resolve(block, mine) {
    try {
      if (mine && block.status === 'forbidden') queue.approve(block.intent);
      else queue.resolve(block, mine);
      setPending(queue.all());
      void refresh();
    } catch (error) {
      setNotice(message(error));
    }
  }
  // Decisions must remain visible even after reopening offline.
  const problems = pending.flatMap((intent) => {
    if (intent.needsApproval) return [{ status: 'forbidden', intent }];
    return intent.rejection ? [{ ...intent.rejection, intent }] : [];
  });
  const allowed = board && (board.role !== 'viewer' || personal(kind));
  const rows = teamRows(board?.items || [], pending, problems).filter((x) => x.kind === kind);
  return (
    <>
      <div className="team-row">
        <button onClick={leave}>
          <ArrowLeft size={16} /> 목록
        </button>
        <button onClick={() => refresh()} disabled={busy}>
          <RefreshCw size={15} /> 새로고침
        </button>
      </div>
      {notice && <p role="alert">{notice}</p>}
      {board && (
        <>
          <div className="team-row">
            <h2>{board.name}</h2>
            <b>{roles[board.role]}</b>
          </div>
          <p role="status">
            {pending.length ? '기기 보관 중 ' + pending.length + '건' : '열린 동안 5초마다 변경 사항 확인'}
          </p>
          {board.role === 'owner' && board.name.startsWith('내 기록 · ') && (
            <p className="team-card">보관된 개인 기록은 ‘내 메모’와 ‘내 지출’에서 확인하세요.</p>
          )}
          {board.undo && !pending.length && !editor && (
            <button
              disabled={busy}
              onClick={() => {
                if (window.confirm(board.undo.name + ' 항목의 마지막 변경을 되돌릴까요?'))
                  void refresh('undo', { operation: board.undo.operation });
              }}
            >
              내 마지막 변경 되돌리기 · {board.undo.name}
            </button>
          )}
          {pending
            .filter((x) => !problems.some((i) => i.intent.operation === x.operation))
            .map((x) => (
              <p key={x.operation}>
                전송 대기 · {x.remove ? '삭제 · ' : ''}
                {summary(x.item.data)}
              </p>
            ))}
          {problems.map((block) => {
            const { status, intent, current } = block;
            const conflict = status === 'conflict';
            const canApprove =
              status === 'forbidden' && (board.role !== 'viewer' || personal(intent.item.kind));
            const saved = board.items.find((row) => row.id === intent.item.id);
            return (
              <section className="team-card team-warning" key={intent.operation} role="alert">
                <strong>
                  {conflict
                    ? '다른 참여자가 이 항목을 바꿨어요'
                    : status === 'forbidden'
                      ? canApprove
                        ? '보관한 변경을 다시 보낼까요?'
                        : '편집 권한이 없습니다'
                      : '입력 내용을 확인해 주세요'}
                </strong>
                <p>내 변경 · {intent.remove ? '삭제' : summary(intent.item.data)}</p>
                {canApprove && (
                  <>
                    <p>권한이 없어 저장하지 못한 변경입니다. 직접 보내기 전까지 기기에만 보관합니다.</p>
                    {intent.revision > 0 && <p>현재 일정 · {summary(saved?.data)}</p>}
                  </>
                )}
                {conflict && <p>현재 일정 · {summary(current?.data)}</p>}
                <div className="team-row">
                  <button disabled={busy} onClick={() => resolve(block, false)}>
                    내 변경 취소
                  </button>
                  {canApprove && (
                    <button disabled={busy} className="team-main" onClick={() => resolve(block, true)}>
                      다시 보내기
                    </button>
                  )}
                  {conflict && (current || !intent.remove) && (
                    <button disabled={busy} className="team-main" onClick={() => resolve(block, true)}>
                      {current ? '내 변경 적용' : '새 항목으로 복구'}
                    </button>
                  )}
                </div>
              </section>
            );
          })}
          {board.role === 'owner' && (
            <details className="team-card">
              <summary>참여자 관리 · {board.members.length}명</summary>
              <p>
                코드는 한 명이 24시간 안에 사용할 수 있어요. 같은 권한으로 다시 발급하면 이전 코드가
                만료됩니다.
              </p>
              <div className="team-row">
                {['editor', 'viewer'].map((role) => (
                  <button key={role} disabled={busy} onClick={() => refresh('invite', { role })}>
                    {roles[role]} 초대
                  </button>
                ))}
              </div>
              {code && (
                <>
                  <input
                    aria-label="발급한 초대 코드"
                    readOnly
                    value={code}
                    onFocus={(e) => e.target.select()}
                  />
                  <button
                    onClick={async () => {
                      try {
                        await navigator.clipboard.writeText(code);
                        setCopied(true);
                      } catch {
                        setNotice('코드를 직접 복사해 주세요.');
                      }
                    }}
                  >
                    {copied ? '복사됨' : '코드 복사'}
                  </button>
                </>
              )}
              <button disabled={busy} onClick={() => refresh('cancel')}>
                미사용 코드 취소
              </button>
              {board.members
                .filter((m) => m.role !== 'owner')
                .map((member) => (
                  <label key={member.id} className="team-row">
                    {member.name || member.id.slice(0, 8)}
                    <select
                      disabled={busy}
                      value={member.role}
                      onChange={(e) => {
                        const role = e.target.value;
                        if (window.confirm('참여자 권한을 변경할까요? 미사용 초대 코드도 만료됩니다.'))
                          void refresh('role', { member: member.id, role });
                      }}
                    >
                      <option value="editor">편집자</option>
                      <option value="viewer">열람자</option>
                      <option value="remove">참여 해제</option>
                    </select>
                  </label>
                ))}
            </details>
          )}
          <nav className="team-row">
            {Object.entries(types).map(([key, label]) => (
              <button key={key} aria-pressed={kind === key} disabled={!!editor} onClick={() => setKind(key)}>
                {label}
              </button>
            ))}
          </nav>
          <div className="team-row">
            <small>{personal(kind) ? '나만 볼 수 있어요' : '모든 참여자가 볼 수 있어요'}</small>
            {allowed && !editor && (
              <button
                className="team-main"
                onClick={() =>
                  setEditor({
                    id: crypto.randomUUID(),
                    kind,
                    data: {
                      name: '',
                      ...(kind === 'place'
                        ? { day: 1, time: '', loc: '' }
                        : ['expense', 'personal'].includes(kind)
                          ? { currency: 'KRW' }
                          : {}),
                    },
                  })
                }
              >
                <Plus size={16} />
                {types[kind]} 추가
              </button>
            )}
          </div>
          {editor && <EntryForm item={editor} onSave={send} onCancel={() => setEditor(null)} />}
          {!rows.length && !editor && <p className="team-card">등록된 항목이 없어요.</p>}
          {rows.map((item) => {
            const data = item.data;
            const waiting = pending.some((x) => x.item.id === item.id);
            return (
              <article key={item.id} className="team-card team-row">
                {kind === 'check' && (
                  <input
                    type="checkbox"
                    checked={!!data.checked}
                    aria-label={data.name}
                    disabled={!allowed || waiting}
                    onChange={() => send(teamChange(item, { ...data, checked: !data.checked }))}
                  />
                )}
                <div className="team-text">
                  {kind === 'place' && (
                    <small>
                      {data.day}일차 · {data.time || '시간 미정'}
                    </small>
                  )}
                  <strong>{data.name}</strong>
                  {data.loc && <small>{data.loc}</small>}
                  {data.amount && (
                    <small>
                      {data.amount} {data.currency}
                    </small>
                  )}
                </div>
                {allowed && !editor && !waiting && (
                  <>
                    <button aria-label={data.name + ' 수정'} onClick={() => setEditor(item)}>
                      <Pencil size={16} />
                    </button>
                    <button
                      aria-label={data.name + ' 삭제'}
                      onClick={() => {
                        if (window.confirm(data.name + ' 항목을 삭제할까요?'))
                          send(teamChange(item, data, true));
                      }}
                    >
                      <Trash2 size={16} />
                    </button>
                  </>
                )}
              </article>
            );
          })}
          {board.role === 'owner' && (
            <button
              disabled={busy}
              className="team-danger"
              onClick={() => {
                if (window.confirm('공동 일정과 내 기록은 삭제됩니다. 다른 참여자가 서버에 저장한 개인 메모와 지출은 각자의 ‘내 기록’ 여행에 보관됩니다. 미전송 수정은 옮겨지지 않습니다. 공동 여행을 삭제할까요?'))
                  void refresh('delete');
              }}
            >
              공동 여행 삭제
            </button>
          )}
        </>
      )}
    </>
  );
}

export default function TeamBoard({ actor, rpc, source, onClose, onLegacy, onLegacyCreate }) {
  const dialog = useRef(null);
  const [id, setId] = useState(null);
  const creation = useRef(null);
  const [code, setCode] = useState('');
  const [name, setName] = useState(source?.name || '');
  const [alias, setAlias] = useState('');
  const listKey = 'tripplot.team.list.' + actor;
  const [trips, setTrips] = useState(() => cached(listKey) || []);
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const call = useCallback((action, input = {}) => rpc(action, { ...input, actor }), [actor, rpc]);
  const leave = useCallback(() => setId(null), []);
  const [notReady, setNotReady] = useState(false);
  const listVersion = useRef(0);
  const updateList = useCallback(
    (trip, removed = false) => {
      listVersion.current++;
      const saved = cached(listKey) || [];
      const next = removed ? saved.filter((t) => t.id !== trip.id) : teamListWith(saved, trip);
      remember(listKey, next);
      setTrips(next);
    },
    [listKey],
  );
  useEffect(() => {
    const modal = dialog.current;
    modal.showModal();
    return () => modal.close();
  }, []);
  useEffect(() => {
    if (id) return;
    let active = true;
    const refresh = async () => {
      const version = ++listVersion.current;
      try {
        if (!navigator.onLine) throw Error('오프라인');
        const result = await call('list');
        if (!active || version !== listVersion.current) return;
        if (result.status !== 'ok') throw Error('다시 로그인해 주세요.');
        setNotReady(false);
        setTrips(result.trips);
        remember(listKey, result.trips);
        setNotice('');
      } catch (error) {
        if (!active || version !== listVersion.current) return;
        if (error?.code === 'PGRST202') setNotReady(true);
        setNotice(message(error));
      }
    };
    void refresh();
    window.addEventListener('online', refresh);
    return () => {
      active = false;
      window.removeEventListener('online', refresh);
    };
  }, [call, id, listKey]);
  async function enter(join) {
    if (busy) return;
    setBusy(true);
    try {
      if (!join && creation.current?.name !== name.trim()) creation.current = teamSeed({ ...source, name });
      const result = join
        ? await call('join', { code: code.trim(), name: alias.trim() })
        : await call('create', creation.current);
      if (result.status !== 'ok')
        throw Error(join ? '초대 코드가 만료됐거나 올바르지 않습니다.' : '여행 이름과 일정을 확인해 주세요.');
      updateList(join ? result : { ...result, name: creation.current.name, role: 'owner' });
      creation.current = null;
      setCode('');
      setNotice('');
      setId(result.id);
    } catch (error) {
      if (error?.code === 'PGRST202') setNotReady(true);
      setNotice(message(error));
    } finally {
      setBusy(false);
    }
  }
  return (
    <dialog ref={dialog} className="team-board" aria-label="공동 여행" onCancel={onClose}>
      <header className="team-row">
        <strong>
          <Users size={18} /> TripPlot 공동 여행
        </strong>
        <button aria-label="공동 여행 닫기" onClick={onClose}>
          <X size={19} />
        </button>
      </header>
      <div className="team-body">
        {id ? (
          <Room key={id} id={id} actor={actor} call={call} leave={leave} updateList={updateList} />
        ) : (
          <>
            {notice && <p role="alert">{notice}</p>}
            {trips.map((t) => (
              <button className="team-card team-row" key={t.id} onClick={() => setId(t.id)}>
                {t.name}
                <b>{roles[t.role]}</b>
              </button>
            ))}
            {notReady ? (
              source &&
              onLegacyCreate && (
                <div className="team-card">
                  <strong>{source.name}</strong>
                  <p>
                    기존 링크로 일정과 예비 장소를 공유할 수 있습니다. 링크로 참여하면 수정도 가능합니다.
                    일기, 지출, 메모와 첨부 파일은 공유하지 않습니다.
                  </p>
                  <button className="team-main" onClick={onLegacyCreate}>
                    기존 공유 링크 만들기
                  </button>
                </div>
              )
            ) : (
              <>
                <form
                  className="team-card"
                  onSubmit={(e) => {
                    e.preventDefault();
                    void enter(false);
                  }}
                >
                  <strong>{source ? '내 일정으로 공동 여행 시작' : '새 공동 여행'}</strong>
                  <p>
                    {source
                      ? '장소 이름, 날짜별 순서, 시간, 주소만 가져옵니다. 개인 여행은 그대로 남고 이후 변경은 별도로 저장됩니다.'
                      : '함께 수정할 일정과 경비를 한곳에서 관리하세요.'}
                  </p>
                  <input
                    required
                    maxLength={160}
                    aria-label="공동 여행 이름"
                    placeholder="여행 이름"
                    value={name}
                    onChange={(e) => setName(e.target.value)}
                  />
                  <button disabled={busy || !name.trim()} className="team-main">
                    공동 여행 만들기
                  </button>
                </form>
                <form
                  className="team-card"
                  onSubmit={(e) => {
                    e.preventDefault();
                    void enter(true);
                  }}
                >
                  <strong>초대받은 여행</strong>
                  <input
                    aria-label="공동 여행 초대 코드"
                    placeholder="일회용 초대 코드"
                    value={code}
                    onChange={(e) => setCode(e.target.value)}
                  />
                  <input
                    aria-label="참여 이름"
                    maxLength={24}
                    placeholder="소유자에게 보일 이름"
                    value={alias}
                    onChange={(e) => setAlias(e.target.value)}
                  />
                  <button disabled={busy || !code.trim()} className="team-main">
                    코드로 참여
                  </button>
                </form>
              </>
            )}
            {onLegacy && <button onClick={onLegacy}>기존 공유 링크 열기</button>}
          </>
        )}
      </div>
    </dialog>
  );
}
