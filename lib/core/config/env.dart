/// 빌드 시 `--dart-define=BASE_URL=https://example.com` 으로 주입.
/// 그다음 앱 설정, 그다음 앱 설정 파일([kAppEnvAsset])의 `BASE_URL` ([AppDependencies.effectiveBaseUrl]).
const String kBaseUrlDefine = String.fromEnvironment(
  'BASE_URL',
  defaultValue: '',
);

/// COAD_home 웹(메일 발송 `/api/send-mail` 등) 기본 주소.
/// 설정 파일의 `BASE_URL`이 비어 있을 때 사용.
const String kDefaultCoadHomeUrl = 'https://coadsales.netlify.app';

/// 앱에 묶이는 설정 파일. `dart tool/make_app_env.dart` 가 `.env` 에서 공개 값만 골라 만든다.
/// 앱에 묶인 값은 누구나 꺼내 볼 수 있으니 비밀 키는 Edge Function 비밀값으로 둔다.
const String kAppEnvAsset = 'assets/config/app.env';
