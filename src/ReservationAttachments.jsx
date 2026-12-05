import { useEffect, useState } from 'react';
import { addReservationFile, localReservationFiles, removeLocalMedia, reservationDownload } from './portableMedia';

export default function ReservationAttachments({ account, trip, owner }) {
  const [files, setFiles] = useState([]);
  const [busy, setBusy] = useState(true);
  const [error, setError] = useState('');
  useEffect(() => {
    let active = true;
    localReservationFiles(account, trip, owner)
      .then(rows => { if (active) setFiles(rows); })
      .catch(() => { if (active) setError('이 기기의 첨부 파일을 읽지 못했어요.'); })
      .finally(() => { if (active) setBusy(false); });
    return () => { active = false; };
  }, [account, trip, owner]);

  async function change(action) {
    setBusy(true);
    setError('');
    try {
      await action();
      setFiles(await localReservationFiles(account, trip, owner));
    } catch (issue) { setError(issue.message); }
    finally { setBusy(false); }
  }

  return <fieldset disabled={busy}>
    <legend>예약 첨부 파일</legend>
    <p>이 기기에 보관하며, 여행 백업을 내보낼 때 파일을 포함해요.</p>
    {files.map(file => <div key={file.id}>
      <a href={reservationDownload(file)} download={file.name}>{file.name}</a>
      <button type="button" aria-label={file.name + ' 삭제'} onClick={() => change(() => removeLocalMedia(file))}>삭제</button>
    </div>)}
    <label>파일 추가 <input type="file" accept=".pdf,.jpg,.jpeg,.png,.heic,.heif" onChange={event => {
      const file = event.target.files?.[0];
      event.target.value = '';
      if (file) void change(() => addReservationFile(account, trip, owner, file));
    }} /></label>
    {error && <p role="alert">{error}</p>}
  </fieldset>;
}
