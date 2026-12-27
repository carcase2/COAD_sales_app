// `.env` 에서 공개돼도 되는 값만 골라 앱에 묶을 `assets/config/app.env` 를 만든다.
//
//   dart tool/make_app_env.dart                 # 빌드 전에 실행
//   dart tool/make_app_env.dart --allow-empty   # .env 가 없는 CI 용
//
// 앱에 묶인 파일은 누구나 꺼내 볼 수 있다. 비밀 키는 [publicEnvKeys] 에 넣지 말고
// Supabase Edge Function 의 비밀값으로 둔다.
import 'dart:convert';
import 'dart:io';

const publicEnvKeys = {
  'BASE_URL',
  'COAD_HOME_URL',
  'MAIL_API_URL',
  'MES_API_URL',
  'NEXT_PUBLIC_SUPABASE_URL',
  'NEXT_PUBLIC_SUPABASE_ANON_KEY',
  'NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY',
  'NEXT_PUBLIC_SUPPORT_SUPABASE_URL',
  'NEXT_PUBLIC_SUPPORT_SUPABASE_ANON_KEY',
  'SUPABASE_URL',
  'SUPABASE_ANON_KEY',
};

const _header = '# tool/make_app_env.dart 가 만든 파일. 직접 고치지 말고 .env 를 고친다.';
final _line = RegExp(r'^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$');

class AppEnv {
  const AppEnv(this.content, this.included, this.skipped);

  final String content;
  final List<String> included;
  final List<String> skipped;
}

/// 이름은 공개용이어도 값이 Supabase 관리자 키면 true.
bool isSecretSupabaseKey(String value) {
  if (value.contains('sb_secret_')) return true;
  final jwt = RegExp(r'eyJ[\w-]+\.([\w-]+)\.[\w-]+').firstMatch(value);
  if (jwt == null) return false;
  try {
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(jwt.group(1)!))),
    );
    return payload is! Map || payload['role'] != 'anon';
  } on FormatException {
    return true;
  }
}

/// 관리자 키가 섞여 있으면 [FormatException]. 메시지에 값은 넣지 않는다.
AppEnv buildAppEnv(String source) {
  final lines = <String>[_header];
  final included = <String>[];
  final skipped = <String>[];
  for (final raw in const LineSplitter().convert(source)) {
    final match = _line.firstMatch(raw);
    if (match == null) continue;
    final name = match.group(1)!;
    if (!publicEnvKeys.contains(name)) {
      skipped.add(name);
      continue;
    }
    final value = match.group(2)!.trim();
    if (isSecretSupabaseKey(value)) {
      throw FormatException('$name 에 Supabase 관리자(service_role) 키가 들어 있습니다.');
    }
    included.add(name);
    lines.add('$name=$value');
  }
  return AppEnv('${lines.join('\n')}\n', included, skipped);
}

void main(List<String> args) {
  final root = File.fromUri(Platform.script).parent.parent;
  final source = File('${root.path}/.env');
  final target = File('${root.path}/assets/config/app.env');
  final allowEmpty = args.contains('--allow-empty');

  if (!source.existsSync() && !allowEmpty) _fail('.env 가 없습니다: ${source.path}');

  final AppEnv env;
  try {
    env = buildAppEnv(source.existsSync() ? source.readAsStringSync() : '');
  } on FormatException catch (e) {
    _fail(e.message);
  }

  bool has(List<String> names) => names.any(env.included.contains);
  if (!allowEmpty &&
      !(has(['NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_URL']) &&
          has([
            'NEXT_PUBLIC_SUPABASE_ANON_KEY',
            'NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY',
            'SUPABASE_ANON_KEY',
          ]))) {
    _fail('.env 에 Supabase 주소나 공개 키가 없습니다.');
  }

  target.parent.createSync(recursive: true);
  target.writeAsStringSync(env.content);
  stdout.writeln('앱에 넣은 설정: ${env.included.join(', ')}');
  if (env.skipped.isNotEmpty) {
    stdout.writeln('앱에서 뺀 설정: ${env.skipped.join(', ')}');
  }
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}
