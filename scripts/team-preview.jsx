import { useState } from 'react';
import { createRoot } from 'react-dom/client';
import TeamBoard from '../src/TeamBoard.jsx';

const root = document.getElementById('root');
const actors = root.dataset.actors.split(',');
const sample = {
  name: '오사카 여행',
  itinerary: [
    {
      items: [
        { name: '오사카성', time: '10:00' },
        { name: '카페', time: '14:00' },
      ],
    },
  ],
};
async function rpc(action, input) {
  const res = await fetch('/rpc', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ actor: input.actor, action, input }),
  });
  if (!res.ok) throw new Error('테스트 서버를 확인하세요.');
  return res.json();
}
export function Practice() {
  const [person, setPerson] = useState(null);
  return (
    <main className="team-preview">
      <p>TripPlot · 로컬 연습</p>
      <h1>공동 여행 테스트</h1>
      <p>
        두 탭에서 서로 다른 계정을 선택하세요. 첫 계정에서 여행을 만들고 초대 코드를 복사해 두 번째 계정으로
        참여하세요.
      </p>
      <p>실제 여행과 분리된 연습용 DB입니다. 서버를 종료하면 연습 여행은 사라집니다.</p>
      {actors.slice(0, 3).map((id, i) => (
        <button key={id} onClick={() => setPerson(i)}>
          연습 계정 {i + 1}
        </button>
      ))}
      {person !== null && (
        <TeamBoard
          actor={actors[person]}
          rpc={rpc}
          source={person === 0 ? sample : null}
          onClose={() => setPerson(null)}
        />
      )}
    </main>
  );
}
createRoot(root).render(<Practice />);
