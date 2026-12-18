# TripPlot 네이티브 앱 개발 및 출시 가이드

## 확정된 기본값

| 항목 | 값 |
| --- | --- |
| 앱 이름 | TripPlot |
| iOS Bundle ID | `com.travelplaner.app` |
| Android Application ID | `com.travelplaner.app` |
| 운영 URL | `https://travelplaner-545.pages.dev/` |
| 딥 링크 | `travelplaner://` |
| 최소 iOS | iOS 16 |
| 최소 Android | Android 8.0 (API 26) |
| Android Target SDK | API 36 |

### 2026-09-16 개발 기준

- iOS: Xcode 27.0, XcodeGen, iOS 16.0 이상, 표시명 `TripPlot`, Bundle ID `com.travelplaner.app`.
- Android: Gradle 8.13, JDK 17.0.20, Android SDK 36, minSdk 26, targetSdk 36, Application ID `com.travelplaner.app`.
- 확인한 개발 빌드: iOS Simulator Debug 빌드와 Android Debug APK 빌드/lint.
- 이 확인은 개발용 빌드 기준이며, 배포 서명·TestFlight·Google Play 업로드를 의미하지 않습니다.

스토어 등록 전에 Bundle ID가 Apple Developer/Google Play Console에서 사용 가능한지 확인해야 합니다. 이미 사용 중이면 `ios/project.yml`과 `android/app/build.gradle.kts`의 값을 함께 변경합니다.

## 로그인 없는 데이터 저장

웹앱은 여행 일정, 지출, 즐겨찾기와 통화 설정을 `localStorage`에 기록합니다. iOS는 `WKWebsiteDataStore.default()`, Android는 `domStorageEnabled = true`를 사용하며 앱 종료 때 WebView 저장소를 지우지 않습니다.

- 앱 종료, 재부팅, 일반 앱 업데이트: 유지
- 앱 삭제 또는 운영체제 설정의 앱 데이터 삭제: 삭제
- 다른 기기: 자동 이전되지 않음
- 로그인: 기존 로컬 일정과 Supabase 클라우드 데이터를 병합

사용자는 JSON 백업 내보내기로 로그인 없이도 복구 파일을 만들 수 있습니다. 민감한 여행 데이터가 사용자 동의 없이 OS 클라우드 백업에 포함되지 않도록 Android 자동 백업은 비활성화했습니다.

iOS Simulator 자동 검증은 `TravelPlanerUITests/PersistenceUITests.swift`에 있습니다. 이 테스트는 온보딩을 닫고 로그인 없이 테스트 일정을 만든 다음 앱을 종료·재실행해 일정 이름이 복원되는지 확인합니다.

```bash
xcodebuild test -project ios/TravelPlaner.xcodeproj \
  -scheme TravelPlaner \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO
```

## WebView 주소 설정

두 네이티브 앱은 같은 웹 코드를 사용하지만 WebView 시작 주소는 빌드 설정에서 주입합니다.

- Debug는 운영 주소를 기본값으로 사용합니다.
- iOS 로컬 실행은 `ios/TravelPlaner/Build/Debug.local.xcconfig.example`을 `Debug.local.xcconfig`으로 복사한 뒤 주소를 바꿉니다. 이 파일은 Git에서 무시됩니다.
- Android 로컬 실행은 에뮬레이터에서 `android/`의 `-PtravelplanerDebugWebUrl=http://10.0.2.2:4173/`처럼 전달합니다. Gradle Debug `BuildConfig`와 Debug 전용 cleartext 예외에만 반영됩니다. 실제 기기에서는 같은 네트워크의 HTTPS 개발 주소를 사용합니다.
- Release는 iOS `Release.xcconfig`와 Android `release` `BuildConfig`가 운영 주소를 직접 사용하므로 로컬 Debug 주소가 섞이지 않습니다.
- HTTP 로컬 네트워킹 예외는 Debug 구성에만 있으며, Android 메인 Manifest와 Release에는 cleartext 차단이 유지됩니다.
- WebView 내부 이동·메시지 브리지는 각 빌드의 주소와 origin을 함께 확인합니다. 주소를 바꾸면 해당 빌드에서만 내부 링크로 인정됩니다.

URL에는 scheme과 host를 포함하고 query·fragment·인증 정보를 넣지 않습니다. 운영 빌드는 HTTPS 주소만 사용하며, 지도 키와 URL은 서로 다른 설정 값으로 관리합니다.

## 오프라인 웹 셸 캐시

Production 빌드는 Vite 해시 JS/CSS와 번들 자산 목록을 `shell-assets.json`으로 생성합니다. 서비스 워커는 이 목록을 버전별 셸 캐시에 사전 저장하고, 문서 요청만 캐시된 `index.html`로 복구합니다. JS·CSS·사진 요청이 실패할 때 HTML을 대신 반환하지 않으며, `/api/` 응답은 캐시하지 않습니다.

첫 정상 실행 후 오프라인 콜드 스타트에서 실제 저장 일정이 열리는지 여부는 iOS·Android 기기 검증 항목으로 남아 있습니다. 지도 타일·장소 검색은 온라인 기능으로 안내하며, 이 캐시는 오프라인 지도 제공을 의미하지 않습니다.

## 초기 복구 화면

앱 설정 요청은 8초 제한 시간과 취소 가능한 `AbortController`로 감싸며, 설정 API가 오프라인이어도 빈 설정으로 앱 시작을 계속 시도합니다. 웹 앱 모듈을 불러오지 못하거나 초기 렌더링에서 예외가 발생하면 저장 데이터 삭제 없이 복구 화면을 표시합니다.

- 네트워크 실패·연결 지연·앱 로드 오류를 구분해 안내합니다.
- **다시 시도**는 현재 부팅 흐름을 재실행하고, **앱 다시 시작**은 페이지를 새로고침합니다.
- 자동 `localStorage` 삭제나 여행 데이터 초기화 동작은 포함하지 않습니다.
- iOS `WKWebView`와 Android `WebView`도 메인 프레임 로드가 실패하면 네트워크가 연결되어 있더라도 흰 화면 대신 복구 화면을 표시합니다. 네트워크 단절과 앱 서버 연결 실패를 별도 문구로 구분합니다.
- 네이티브 오류 화면이 표시되어도 기기 저장소의 여행 데이터는 삭제하지 않습니다.
- 실제 WKWebView·Android WebView에서 오프라인 force-stop/relaunch까지 통과해야 오프라인 콜드 스타트 완료로 판정합니다.

2026년 9월 23일 실제 iOS Simulator에서 로컬 서버를 중단한 뒤 재실행했을 때 `NSURLErrorDomain -1004` 연결 실패가 확인되었습니다. 따라서 이번 단계에서는 서버 연결 실패 복구 화면을 보강했지만, 서비스 워커 캐시만으로 오프라인 콜드 스타트가 되는지는 아직 출시 수용 기준으로 승인하지 않았습니다. 정상 실행 후 캐시가 준비된 운영 빌드에서 iOS·Android 각각 비행기 모드 force-stop/relaunch를 다시 확인해야 합니다.

## iOS 설정

1. `ios/TravelPlaner.xcodeproj`를 Xcode에서 엽니다.
2. TravelPlaner 타깃의 Signing & Capabilities에서 Apple Developer Team을 선택합니다.
3. 실제 Bundle ID를 확인합니다.
4. 현재 위치 버튼을 위한 위치 권한 문구를 검토합니다.
5. 실기기에서 위치, Google 로그인, JSON/ICS/PNG 저장을 점검합니다.
6. Archive 후 TestFlight 내부 테스트에 업로드합니다.

`ios/project.yml`을 수정했다면 `xcodegen generate`를 다시 실행합니다.

## Supabase 인증 리디렉션

Google OAuth, 이메일 확인과 비밀번호 재설정이 네이티브 앱으로 돌아오려면 Supabase Dashboard의 Authentication → URL Configuration → Redirect URLs에 다음 주소를 추가해야 합니다.

```text
travelplaner://auth/callback
```

iOS는 `ASWebAuthenticationSession`, Android는 기본 브라우저를 사용합니다. 콜백이 앱에 도착하면 같은 WebView 원본 주소로 변환해 Supabase 세션 교환을 완료합니다. 운영 웹의 기존 로그인 리디렉션은 변경되지 않습니다.

네이티브 인증 브리지는 운영 Supabase 프로젝트의 HTTPS 호스트(`eiktqxrgsjrtmoyzuupn.supabase.co`)와 정확한 콜백(`travelplaner://auth/callback`)만 허용합니다. 다른 HTTPS 주소나 같은 스킴의 임의 경로는 인증 세션 또는 WebView 콜백으로 처리하지 않습니다.

2026년 9월 2일 기준 Supabase 운영 프로젝트의 Redirect URLs에 `travelplaner://auth/callback` 등록을 완료했고, 기존 웹 리디렉션과 함께 총 2개가 유지되는 것을 확인했습니다.

## 네이티브 WebView 보안 경계

iOS와 Android Release WebView 안에는 HTTPS 운영 호스트(`travelplaner-545.pages.dev`)만 표시합니다. 다른 웹 주소는 시스템 브라우저나 해당 앱으로 넘기며, 알 수 없는 커스텀 스킴은 차단합니다. Debug에서 별도 주소를 지정하면 그 빌드의 지정 origin만 내부 주소로 인정합니다.

- Android 네이티브 브리지는 모든 iframe에 노출되는 레거시 `addJavascriptInterface` 대신, 빌드에 주입된 origin과 메인 프레임만 허용하는 AndroidX WebKit 메시지 채널을 사용합니다.
- 인증 브리지는 운영 페이지에서 요청한 정확한 Supabase 인증 호스트만 엽니다.
- 위치 권한, 파일 선택, 네이티브 파일 저장은 운영 페이지에서 시작한 요청만 처리합니다.
- Android는 파일 URL 접근과 혼합 HTTP 콘텐츠를 차단하고 Safe Browsing을 활성화합니다.
- Android WebView 원격 디버깅은 디버그 빌드에서만 활성화됩니다.
- iOS 스크립트 메시지는 빌드에 주입된 scheme·host·port를 확인합니다.
- 다운로드 파일명에서 경로 구분자와 제어 문자를 제거해 앱 임시 폴더 또는 사용자가 선택한 위치에만 저장합니다.

`npm run native:security`는 Manifest, Info.plist와 양쪽 WebView 소스의 필수 보안 불변 조건을 검사합니다. 네이티브 릴리스 빌드 전에 반드시 실행합니다.

API 36 가상기기의 `userdebug` 시스템 이미지는 앱의 비활성화 호출과 무관하게 WebView 개발자 도구를 강제로 제공할 수 있습니다. 따라서 가상기기의 디버그 소켓 존재만으로 출시 앱 설정을 판정하지 않습니다. Release APK의 `android:debuggable=false`와 빌드된 코드의 `FLAG_DEBUGGABLE` 조건을 함께 확인하고, 최종 제출 전 일반 사용자 빌드의 실기기에서도 다시 확인합니다.

## 계정 삭제 활성화

로그인한 사용자는 앱 헤더의 **계정 삭제**에서 `삭제`를 직접 입력한 뒤 인증 계정과 클라우드 데이터를 영구 삭제할 수 있습니다. Google Play의 외부 삭제 URL은 다음과 같습니다.

```text
https://travelplaner-545.pages.dev/delete-account.html
```

운영 활성화에는 다음 두 가지가 모두 필요합니다.

1. Cloudflare Pages의 Settings → Variables and Secrets에 `SUPABASE_SECRET_KEY`를 **Secret**으로 추가하고 Production을 다시 배포합니다. 새 `sb_secret_...` 키를 권장하며 기존 `SUPABASE_SERVICE_ROLE_KEY`도 서버 전용 하위 호환됩니다.
2. `/api/shared-trips`가 운영 배포에서 정상 동작하는지 확인한 다음 Supabase SQL Editor에서 `supabase/migrations/202609010001_account_deletion.sql`을 실행합니다. 이 마이그레이션은 공유 일정에 `owner_id`를 추가하고, 공유 테이블의 직접 접근을 차단하며, 사용자 상태를 본인 계정에만 허용합니다.

비밀키는 계정 삭제 서버 함수에서만 사용하며 `VITE_` 접두사를 붙이거나 Git, 브라우저 코드, 로그에 기록하면 안 됩니다. 로컬 Pages Functions 테스트가 필요하면 `.dev.vars.example`을 `.dev.vars`로 복사하고 실제 값은 커밋하지 않습니다.

삭제 API는 Supabase access token으로 본인을 확인한 뒤 `shared_trips.owner_id`, `user_state.user_id`, Auth 사용자 순서로 삭제합니다. 기기의 로그인 없는 로컬 일정은 계정과 분리해 유지됩니다.

## 공유 일정 API와 RLS

공유 일정의 생성·조회·수정·해제는 Cloudflare Pages Function인 `/api/shared-trips`를 거칩니다. Supabase 관리자 비밀키는 서버 런타임에서만 사용하고 브라우저 번들에는 포함하지 않습니다.

- `GET`은 지정한 공유 코드 한 건에서 공개 일정을 읽습니다. 기존 사본에도 같은 공개 범위를 적용합니다.
- `POST`는 일정에 필요한 필드만 보관합니다. 로그인 토큰을 확인하면 소유자를 기록하고 생성 기기에 공유 해제용 관리 토큰을 한 번 반환합니다.
- `PATCH`는 읽기 전용 링크를 제외하고 `expected_updated_at`이 일치할 때만 저장합니다. 시각이 빠지면 428, 먼저 변경된 경우 409를 반환합니다.
- `DELETE`는 소유자 로그인이나 생성 기기의 관리 토큰을 확인하고 서버 사본을 삭제합니다. 관리 토큰은 SHA-256 해시로만 저장합니다.
- 링크를 받은 사람은 여행 이름, 국가, 날짜, 장소·예비 목록, 시간과 위치를 볼 수 있습니다. 일기, 지출, 개인 메모, 사진, 숙소와 항공 정보는 `src/sharedSchedule.js`의 공유 범위에서 제외됩니다.
- 웹은 15초마다 새 일정을 확인합니다. 전송하지 못한 수정은 기기에 보관하고, 충돌이 생기면 사용자가 두 일정을 비교하고 선택할 때까지 전송을 멈춥니다.
- `shared_trips`는 `anon`, `authenticated`의 직접 권한을 회수하고 서버 함수만 접근합니다.
- `user_state`는 RLS로 로그인한 본인의 `user_id` 행만 조회·저장할 수 있습니다.

`202609010001_account_deletion.sql` 마이그레이션은 운영에 적용 완료되었습니다. 공유 해제를 추가할 때는 새 컬럼을 먼저 준비해야 하므로 아래 순서를 지킵니다.

1. `supabase/migrations/202609020001_shared_trip_management.sql`을 실행해 nullable 관리 토큰 해시 컬럼을 추가합니다.
2. Pages Function과 새 프런트 버전을 배포합니다.
3. Cloudflare Production에 `SUPABASE_SECRET_KEY`가 연결됐는지 확인합니다.
4. 기존 공유 UUID의 조회·수정과 새 공유 UUID의 생성·해제를 확인합니다.
5. 같은 공유 링크와 로그인 동기화를 다시 확인합니다.

새 컬럼은 nullable이므로 마이그레이션을 먼저 적용해도 기존 공유 링크가 중단되지 않습니다. 기존 익명 공유에는 관리 토큰이 없으므로 생성 기기 토큰으로 해제할 수 없지만, 로그인 소유자가 기록된 공유는 소유자 인증으로 해제할 수 있습니다.

## Android 설정

1. Android Studio에서 `android/` 폴더를 엽니다.
2. JDK 17과 Android SDK 36을 선택합니다.
3. `./gradlew assembleDebug lint`로 검증합니다.
4. 로컬에서 준비된 업로드 키와 인증서 지문을 `android/UPLOAD_KEY.md`에서 확인합니다.
5. 비밀 키는 Git에 추가하지 말고 로컬 `keystore.properties` 또는 `TRAVELPLANER_ANDROID_*` CI Secret으로 관리합니다.
6. `./gradlew bundleStoreRelease lintRelease`로 서명 설정을 검증하면서 AAB를 만들고 내부 테스트 트랙에 업로드합니다.

업로드 키는 `android/travelplaner-upload.jks`에 로컬로 생성했고 비밀번호는 macOS 로그인 키체인의 `TravelPlaner Android Upload Key` 항목에만 저장했습니다. JKS와 비밀번호는 Git에 포함되지 않습니다. 현재 서명된 AAB는 `android/app/build/outputs/bundle/release/app-release.aab`이며 Gradle Release Lint, JAR 서명과 bundletool 구조 검증을 통과했습니다. 2026년 9월 7일 보안 검증 빌드의 SHA-256은 `eb4a2d3738e89ac0588ce64c74826acb49069d47cc357e0e5b41f3ae6ddb0886`입니다. 키 없이 실행한 일반 `bundleRelease` 결과는 구조 검증용 미서명 AAB일 수 있으므로 Play Console에는 반드시 `bundleStoreRelease` 결과만 업로드합니다.

Android 런처 아이콘은 적응형 아이콘과 원형 아이콘을 함께 제공하며 Android 13 이상의 테마 아이콘을 위한 단색 레이어도 포함합니다. API 36 Pixel 가상기기에서 원형 마스크 표시와 잘림 여부를 확인했습니다.

서명된 `1.0.0 (1)` Release APK도 API 36 가상기기에 새로 설치해 콜드 스타트, 운영 WebView 온보딩 렌더링과 크래시 로그 부재를 확인했습니다. 완성 Manifest에는 카메라·마이크·사진 권한이 없고 위치, 네트워크 및 Android 8~9 다운로드용 저장 권한만 있습니다.

2026년 9월 7일 API 36 가상기기의 서명된 Release 앱에서 로그인하지 않은 상태로 `Persistence_0907` 테스트 일정을 생성했습니다. `am force-stop` 후 `LaunchState: COLD` 재실행과 APK의 `install -r` 업데이트 재설치를 각각 수행한 뒤에도 일정 카드가 복원되는 것을 화면에서 확인했습니다. 이 검증은 앱 데이터 삭제나 재설치가 아닌 실제 프로세스 종료 및 데이터 보존 업데이트 조건으로 수행했습니다.

같은 Release 앱에서 현재 위치 버튼을 눌렀을 때 Android 시스템 권한 창이 표시되고, 거절하면 앱의 위치 오류 안내가 나타나는 것을 확인했습니다. 이후 위치 권한을 다시 허용하고 가상 위치를 주입한 뒤 현재 위치 버튼을 다시 누르면 지도 중심에 파란 현재 위치 표시가 나타나 권한 복구 경로도 정상 동작했습니다.

네트워크를 끈 상태로 Release 앱을 콜드 스타트하면 저장된 일정과 함께 오프라인 안내가 표시됐습니다. 네트워크를 복구하자 앱을 다시 시작하지 않아도 안내가 사라졌고 기존 일정은 계속 유지되어, 오프라인 진입과 온라인 복구 흐름을 확인했습니다.

Android 뒤로가기는 열린 웹 대화상자의 접근성 `닫기` 버튼을 먼저 실행하도록 처리했습니다. API 36 Debug 시뮬레이터에서 여행 생성 창을 연 뒤 키보드 닫기와 모달 닫기를 순서대로 수행해도 `MainActivity`가 유지되는 것을 확인했습니다. 열린 대화상자가 없을 때만 WebView 기록 이동 또는 앱 종료로 이어집니다.

2026년 9월 7일 보안 검증에서는 운영 호스트 내부 이동이 WebView에 유지되고 외부 HTTPS 주소는 Chrome으로 전달되며 WebView URL은 운영 주소에 남는 것을 API 36 가상기기에서 확인했습니다. iOS 최신 개발 서명 아카이브는 `ios/DerivedData/TravelPlaner-1.0.0-build1-security-v2.xcarchive`이며 코드 서명, `com.travelplaner.app`, 버전 `1.0.0 (1)`을 재검증했습니다.

같은 날 iPhone 17 Pro iOS 26.5 Simulator에서 `PersistenceUITests.testAnonymousTripSurvivesColdRelaunch`를 실행해 `iOS저장0907` 일정 생성, 앱 종료, 콜드 재실행 후 일정 복원을 실제 WKWebView UI로 확인했습니다.

웹 다운로드는 Android 10 이상에서 추가 저장 공간 권한 없이 시스템 다운로드 관리자로 저장합니다. 공개 다운로드 폴더 쓰기 권한이 필요한 Android 8~9에서만 `WRITE_EXTERNAL_STORAGE`를 실행 중 요청하며, Manifest 권한도 API 28까지만 적용합니다. Android 12 이상은 `dataExtractionRules`로 클라우드 백업과 기기 간 자동 이전에서 앱 데이터를 제외합니다.

## 필수 실기기 확인표

- [ ] 첫 실행과 온보딩
- [ ] 로그인하지 않고 일정 생성 → 앱 강제 종료 → 재실행 후 일정 유지
- [ ] 앱 업데이트 설치 후 로컬 일정 유지
- [ ] 이메일 로그인과 Google OAuth
- [ ] 로그인 후 로컬/클라우드 일정 병합
- [ ] 계정 삭제 → 재로그인 불가 및 클라우드 데이터 제거 확인
- [ ] 새 공유 생성 → 다른 브라우저에서 조회·수정 → 생성 기기에서 공유 해제 → 기존 링크 404 확인
- [ ] 현재 위치 권한 허용/거절/설정에서 재허용
- [ ] Google 지도 경로 링크가 외부 지도 앱에서 열림
- [ ] 예약 링크와 새 창 링크
- [ ] JSON 백업 저장 및 가져오기
- [ ] iCalendar/CSV/지출 통계 PNG 저장
- [ ] Android 시스템 뒤로가기와 iOS 화면 가장자리 뒤로가기
- [ ] 오프라인 실행 안내와 네트워크 복구 후 다시 시도
- [ ] 작은 iPhone, 큰 iPhone, iPad, 작은 Android, 태블릿 레이아웃

## 스토어 제출 전 필요한 외부 정보

> 현재 보류: Apple Developer Program과 Google Play Console의 가입·결제·신원 확인, TestFlight/Play Console 업로드는 계정 결제를 진행할 때까지 수행하지 않습니다. 로컬 빌드, 서명 산출물 검증, 시뮬레이터·에뮬레이터 테스트 등 결제 없이 가능한 개발 작업만 계속합니다.

- Apple Developer Program 및 Google Play Console 계정
- 최종 Bundle/Application ID 승인
- 배포 인증서, 프로비저닝 프로파일, Android 업로드 키의 외부 보안 백업과 Play App Signing 등록
- 앱 소개 문구, 카테고리, 연령 등급
- iPhone/iPad/Android 스토어 스크린샷
- 개인정보처리방침: `https://travelplaner-545.pages.dev/privacy.html`
- 지원 페이지: `https://travelplaner-545.pages.dev/support.html`
- 계정 삭제: `https://travelplaner-545.pages.dev/delete-account.html`

스토어 소개 문구, 심사 메모, 개인정보 설문 초안, 스크린샷 목록과 업로드 절차는 [`docs/store-submission.md`](store-submission.md)에 정리했습니다.

선택적 회원가입, 계정 삭제 UI·서버 함수·공개 삭제 페이지, 공유 일정 API가 구현되어 있습니다. 2026년 9월 1일 기준 Cloudflare Production Secret과 Supabase RLS 마이그레이션을 운영에 적용했고, 기존 공유 링크의 API 조회와 화면 로드를 재검증했습니다.

Android 업로드 키와 서명된 AAB까지 로컬 준비가 완료됐습니다. 실제 TestFlight/Play 업로드는 계정 소유자의 개발자 등록, 신원·결제 확인과 스토어 콘솔 접근이 필요합니다.
