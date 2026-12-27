import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../tool/make_app_env.dart';

String _jwt(String role) {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'role': role})}.sig';
}

void main() {
  test('공개 값만 앱에 넣고 비밀 키는 뺀다', () {
    final env = buildAppEnv('''
# 주석
BASE_URL=https://example.com
export NEXT_PUBLIC_SUPABASE_ANON_KEY="${_jwt('anon')}"
KAKAO_REST_API_KEY=kakao-value
NEXT_PUBLIC_KAKAO_API_KEY=kakao-value
GEMINI_API_KEY = gemini-value
GOSU_SYNC_TOKEN=gosu-value
SOMETHING_NEW=other-value
''');
    expect(env.included, ['BASE_URL', 'NEXT_PUBLIC_SUPABASE_ANON_KEY']);
    expect(env.skipped, [
      'KAKAO_REST_API_KEY',
      'NEXT_PUBLIC_KAKAO_API_KEY',
      'GEMINI_API_KEY',
      'GOSU_SYNC_TOKEN',
      'SOMETHING_NEW',
    ]);
    expect(env.content, contains('BASE_URL=https://example.com\n'));
    expect(env.content, isNot(contains('-value')));
  });

  test('공개 이름에 관리자 키가 들어 있으면 멈추고, 값은 보여 주지 않는다', () {
    for (final secret in [_jwt('service_role'), 'sb_secret_abc']) {
      expect(
        () => buildAppEnv('SUPABASE_ANON_KEY=$secret'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('SUPABASE_ANON_KEY'), isNot(contains(secret))),
          ),
        ),
      );
    }
    expect(isSecretSupabaseKey('sb_publishable_abc'), isFalse);
  });
}
