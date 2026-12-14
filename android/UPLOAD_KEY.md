# TravelPlaner Android 업로드 키 운영 메모

이 문서에는 비밀번호나 개인 신원 정보를 기록하지 않습니다.

## 현재 로컬 구성

- 키 파일: `android/travelplaner-upload.jks` — Git ignore, 권한 `600`
- 공개 인증서: `android/travelplaner-upload-cert.pem` — 개인키가 없어 Git 저장 가능
- 별칭: `travelplaner-upload`
- 키체인 서비스: `TravelPlaner Android Upload Key`
- 키체인 계정: `TravelPlaner`
- 알고리즘: RSA 4096 / SHA256withRSA
- 인증서 SHA-256: `DB:10:6A:AD:55:0F:75:23:32:81:CE:2F:4F:CE:7C:B1:E6:4F:A8:12:64:FF:50:14:88:04:10:97:18:C6:D8:72`

## 서명 빌드

아래 명령은 비밀번호를 터미널에 출력하지 않고 로그인 키체인에서 읽어 Gradle 환경변수로만 전달합니다.

```bash
cd android
upload_secret="$(security find-generic-password -a 'TravelPlaner' -s 'TravelPlaner Android Upload Key' -w)"
TRAVELPLANER_ANDROID_STORE_FILE="$PWD/travelplaner-upload.jks" \
TRAVELPLANER_ANDROID_STORE_PASSWORD="$upload_secret" \
TRAVELPLANER_ANDROID_KEY_ALIAS='travelplaner-upload' \
TRAVELPLANER_ANDROID_KEY_PASSWORD="$upload_secret" \
./gradlew bundleStoreRelease lintRelease
unset upload_secret
```

출력 AAB는 `android/app/build/outputs/bundle/release/app-release.aab`입니다. 매 빌드 후 SHA-256을 새로 기록합니다.

## TripPlot Native 서명과 지도 확인

네이티브 미리보기의 패키지 이름은 `com.travelplaner.app.nativepreview`입니다. 기존 WebView 앱은 `com.travelplaner.app`을 사용합니다.

1. Android SDK Platform 37.2와 JDK 17 도구 모음을 설치합니다. 이 프로젝트는 Gradle을 JDK 21에서 실행하고 컴파일에 JDK 17을 사용해 검증했습니다.
2. `android/native-maps.properties` 또는 환경 변수에 Android 전용 `TRIPPLOT_MAPS_API_KEY`를 설정합니다. 키를 Git에 추가하지 마세요.
3. 위 명령에서 Gradle 실행 줄을 `./gradlew :nativepreview:assembleRelease :nativepreview:bundleRelease :nativepreview:lintRelease`로 교체합니다. 키 파일이 다른 작업 폴더에 있으면 `TRAVELPLANER_ANDROID_STORE_FILE`에 해당 파일의 절대 경로를 지정합니다.
4. Android SDK의 `apksigner verify --print-certs nativepreview/build/outputs/apk/release/nativepreview-release.apk`로 서명자를 확인합니다. AAB 경로는 `nativepreview/build/outputs/bundle/release/nativepreview-release.aab`입니다.
5. [Google Cloud의 Android 앱 제한](https://developers.google.com/maps/api-security-best-practices)에 같은 패키지 이름과 각 서명 인증서의 SHA-1을 쌍으로 등록합니다. 직접 설치하는 APK와 Play에서 받는 앱은 서명자가 다를 수 있습니다. Play 배포 전에는 Play Console의 앱 서명 인증서도 확인하세요.
6. 서명한 APK에서 지도 탭을 열어 지도가 표시되고 앱이 계속 실행되는지 확인합니다. 키를 비워 두고 수행하는 자동화 검사는 실제 지도 인증을 검증하지 않습니다.

## 반드시 완료할 백업

1. `travelplaner-upload.jks`를 암호화된 외장 저장소나 신뢰할 수 있는 비밀 저장소에 별도 보관합니다.
2. 키체인 암호는 비밀번호 관리자에 별도로 보관합니다. JKS와 암호의 유일한 사본을 같은 기기에만 두지 않습니다.
3. Play Console에서 Play App Signing을 켜고 위 업로드 인증서 지문과 일치하는지 확인합니다.
4. 키를 분실하거나 노출한 경우 임의로 새 키로 재출시하지 말고 Play Console의 업로드 키 재설정 절차를 사용합니다.

업로드 키는 앱 서명 키와 다릅니다. Play App Signing을 사용하면 Google이 최종 앱 서명 키를 보호하고, 이 로컬 키는 AAB 업로드 권한 확인에 사용됩니다.
