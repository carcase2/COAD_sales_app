import 'dart:convert';

import 'package:coad_customer_calls/data/kakao_local_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

KakaoLocalClient _client(
  MockClientHandler handler, {
  String userId = 'user-1',
}) => KakaoLocalClient(
  userId: () => userId,
  functions: FunctionsClient(
    'https://example.test/functions/v1',
    const {},
    httpClient: MockClient(handler),
  ),
);

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('kakao-local 함수로 장소·주소를 검색해 합친다', () async {
    final sent = <Map<String, dynamic>>[];
    final hits = await _client((req) async {
      expect(req.url.path, '/functions/v1/kakao-local');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      sent.add(body);
      return _json({
        'ok': true,
        'documents': body['type'] == 'keyword'
            ? [
                {
                  'place_name': '코아드',
                  'address_name': '화성시 1',
                  'y': '37.1',
                  'x': '126.8',
                },
              ]
            : [],
      });
    }).search('코아드');

    expect(hits.single.placeName, '코아드');
    expect(sent.map((b) => b['type']), ['keyword', 'address']);
    expect(sent.first, {
      'userId': 'user-1',
      'type': 'keyword',
      'query': '코아드',
      'page': 1,
    });
  });

  test('함수가 돌려준 오류 문구를 그대로 알린다', () {
    expect(
      _client(
        (_) async => _json({'ok': false, 'error': '사용할 수 없는 계정입니다.'}, 403),
      ).search('코아드'),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', '사용할 수 없는 계정입니다.'),
      ),
    );
  });

  test('로그인 전에는 서버를 부르지 않는다', () {
    expect(
      _client((_) async => fail('호출하면 안 된다'), userId: '').search('코아드'),
      throwsStateError,
    );
  });
}
