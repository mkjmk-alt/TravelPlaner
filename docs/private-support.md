# TripPlot 비공개 문의 운영

## 문의 확인과 답변

1. 운영 권한이 있는 계정으로 Supabase 프로젝트의 Table Editor를 열고 `public.tripplot_support_tickets`를 선택합니다.
2. `reply`가 비어 있고 `expires_at`이 지나지 않은 문의를 `created_at`이 오래된 순서로 확인합니다. `category`와 `message`가 사용자가 보낸 내용입니다.
3. 해당 행의 **reply**에 답변을 일반 텍스트로 입력한 뒤 저장합니다. 최대 4,000자입니다. 다른 열은 수정하지 않습니다. 사용자가 [답변 확인](https://travelplaner-545.pages.dev/support#reply)에서 코드를 입력해 답변을 읽습니다. 메일, 푸시, 운영자 알림은 발송되지 않으므로 문의함을 직접 확인합니다.
4. 비밀번호, 인증 코드, 예약번호, 공유 링크, 확인 코드나 결제 정보를 요청하지 않습니다. 문의만으로 계정 소유자를 확인할 수 없으며 계정 삭제 요청에는 [본인 로그인 후 삭제 경로](https://travelplaner-545.pages.dev/delete-account)를 안내합니다.

문의 유형은 계정·로그인(`account`), 저장·동기화(`sync`), 공유·공동 여행(`sharing`), 개인정보·삭제(`privacy`), 기타(`other`)입니다. 공개 이슈나 외부 채팅으로 문의 내용을 옮기지 않습니다.

## 접근과 보관

- 접수 시 발급한 24자리 코드를 가진 사람은 문의와 답변을 보거나 삭제할 수 있습니다. 원본 코드는 서버에서 다시 찾을 수 없습니다. 코드를 받기 전 연결이 끊긴 경우 접수 여부를 확인할 수 없으며, 다시 보내면 중복 접수될 수 있습니다.
- 문의는 계정과 연결하지 않습니다. 사용자는 답변 확인 화면에서 언제든 해당 문의와 답변을 직접 지울 수 있습니다. 접수 시각에서 720시간 뒤 조회가 끝납니다. 매시 17분에 만료된 문의와 생성 후 1시간이 지난 요청 집계 행을 정리합니다.
- Cloudflare Pages 함수는 시간대별 접속 IP 식별자로 한 시간에 접수 6건, 조회와 삭제 합계 120건을 허용합니다. 같은 네트워크의 사용자에게 제한이 함께 적용될 수 있습니다. 이 식별자와 접속 IP는 문의 행에 포함하지 않습니다.
- Pages에서 기존 계정 삭제 API와 동일한 Supabase URL과 서버 전용 키를 사용합니다. 사용자에게 DB 키를 요청하거나 클라이언트에 서버 키를 넣지 않습니다. 사용자 브라우저에서는 같은 출처의 `POST /api/support`만 사용합니다.

## 배포와 확인

`supabase/migrations/202612210002_private_support.sql`을 웹보다 먼저 적용합니다. [Supabase Cron](https://supabase.com/docs/guides/cron/quickstart)에서 `tripplot-expire-support`가 활성 상태인지 확인하고 첫 실행 이후 실행 내역을 점검합니다. 인증 계정 없이도 접수, 화면 초기화, 대기 중 조회, 운영자 답변 반영, 본인 삭제, 재조회 불가 순서로 테스트할 수 있습니다. 테스트용 가상 내용만 사용합니다.

- `npm test`로 API의 입력 제한, 응답 필드, 오류 처리와 기존 기능을 검사합니다.
- `npm run test:support:db`는 임시 PostgreSQL에서 권한, 동시 접수 제한, 답변, 만료와 삭제를 검사합니다. 스케줄 등록은 로컬 대역으로 확인합니다.
- `npm run test:support:ui`와 `TRIPPLOT_TEST_BROWSER=webkit npm run test:support:ui`는 모의 API로 화면을 검사합니다.
