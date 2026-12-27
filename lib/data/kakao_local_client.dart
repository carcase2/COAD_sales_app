import 'package:supabase_flutter/supabase_flutter.dart';

class KakaoPlaceHit {
  const KakaoPlaceHit({
    required this.address,
    required this.lat,
    required this.lng,
    this.roadAddress,
    this.placeName,
  });

  final String address;
  final String? roadAddress;
  final String? placeName;
  final double lat;
  final double lng;

  String get displayAddress {
    final road = roadAddress?.trim() ?? '';
    if (road.isNotEmpty) return road;
    return address.trim();
  }

  /// 카카오맵처럼 주소 뒤에 상호를 붙임. 예: 화성시 현대기아로 202-37 코아드
  String get suggestionLabel {
    final addr = displayAddress;
    final place = placeName?.trim() ?? '';
    if (place.isEmpty) return addr;
    if (addr.contains(place)) return addr;
    return '$addr $place';
  }
}

List<KakaoPlaceHit> parseKakaoKeywordDocuments(List<dynamic> documents) {
  final out = <KakaoPlaceHit>[];
  for (final raw in documents) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    final lat = double.tryParse('${map['y'] ?? ''}');
    final lng = double.tryParse('${map['x'] ?? ''}');
    if (lat == null || lng == null) continue;
    final address = (map['address_name'] ?? '').toString().trim();
    final road = (map['road_address_name'] ?? '').toString().trim();
    final place = (map['place_name'] ?? '').toString().trim();
    if (address.isEmpty && road.isEmpty && place.isEmpty) continue;
    out.add(
      KakaoPlaceHit(
        address: address.isNotEmpty
            ? address
            : (road.isNotEmpty ? road : place),
        roadAddress: road.isEmpty ? null : road,
        placeName: place.isEmpty ? null : place,
        lat: lat,
        lng: lng,
      ),
    );
  }
  return out;
}

List<KakaoPlaceHit> parseKakaoAddressDocuments(List<dynamic> documents) {
  final out = <KakaoPlaceHit>[];
  for (final raw in documents) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    final lat = double.tryParse('${map['y'] ?? ''}');
    final lng = double.tryParse('${map['x'] ?? ''}');
    if (lat == null || lng == null) continue;
    final address = (map['address_name'] ?? '').toString().trim();
    String road = '';
    final roadRaw = map['road_address'];
    if (roadRaw is Map) {
      road = (roadRaw['address_name'] ?? '').toString().trim();
    }
    if (address.isEmpty && road.isEmpty) continue;
    out.add(
      KakaoPlaceHit(
        address: address.isNotEmpty ? address : road,
        roadAddress: road.isEmpty ? null : road,
        lat: lat,
        lng: lng,
      ),
    );
  }
  return out;
}

/// `교동 219-17` → `교동 219` 처럼 세부 번지를 빼 비슷한 지번을 더 찾는다.
String? kakaoBunjiRelaxedQuery(String query) {
  final q = query.trim();
  final m = RegExp(r'^(.+?)\s+(\d+)-(\d+)$').firstMatch(q);
  if (m == null) return null;
  final relaxed = '${m.group(1)} ${m.group(2)}';
  return relaxed == q ? null : relaxed;
}

/// `교동 219-17` → `교동`. 로/길 검색은 너무 넓어져서 제외.
String? kakaoAdminAreaQuery(String query) {
  final first = query.trim().split(RegExp(r'\s+')).first;
  if (first.length < 2) return null;
  if (!RegExp(r'(동|면|리|가|읍)$').hasMatch(first)) return null;
  return first == query.trim() ? null : first;
}

/// `교동`, `남양읍`처럼 행정구역 이름만 친 경우.
bool kakaoIsAdminAreaQuery(String query) {
  final t = query.trim();
  if (t.length < 2 || RegExp(r'\d').hasMatch(t)) return false;
  return RegExp(r'(동|면|리|가|읍)$').hasMatch(t);
}

List<KakaoPlaceHit> mergeKakaoHits(
  List<KakaoPlaceHit> keyword, [
  List<KakaoPlaceHit> address = const [],
  List<KakaoPlaceHit> extra = const [],
  List<KakaoPlaceHit> regions = const [],
]) {
  final seen = <String>{};
  final out = <KakaoPlaceHit>[];
  for (final hit in [...keyword, ...address, ...extra, ...regions]) {
    final key = hit.suggestionLabel;
    if (key.isEmpty || seen.contains(key)) continue;
    seen.add(key);
    out.add(hit);
    if (out.length >= 40) break;
  }
  return out;
}

/// 카카오 주소·장소 검색. Edge Function `kakao-local` 을 거친다 — 카카오 키는 함수 비밀값에만 있다.
class KakaoLocalClient {
  KakaoLocalClient({required this.userId, FunctionsClient? functions})
    : _functions = functions;

  /// 로그인한 직원 id. 로그인 전이면 빈 문자열.
  final String Function() userId;
  final FunctionsClient? _functions;

  Future<List<KakaoPlaceHit>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    if (userId().isEmpty) {
      throw StateError('로그인 정보가 없습니다. 다시 로그인해 주세요.');
    }
    if (kakaoIsAdminAreaQuery(q)) {
      return mergeKakaoHits(await _fetchAddressPages(q));
    }
    final keyword = await _fetch(
      'keyword',
      q,
      parseKakaoKeywordDocuments,
    );
    final address = await _fetch(
      'address',
      q,
      parseKakaoAddressDocuments,
    );
    final relaxedQ = kakaoBunjiRelaxedQuery(q);
    final extra = relaxedQ == null
        ? const <KakaoPlaceHit>[]
        : await _fetch(
            'address',
            relaxedQ,
            parseKakaoAddressDocuments,
          );
    final areaQ = kakaoAdminAreaQuery(q);
    final regions = areaQ == null
        ? const <KakaoPlaceHit>[]
        : await _fetchAddressPages(areaQ);
    return mergeKakaoHits(keyword, address, extra, regions);
  }

  Future<List<KakaoPlaceHit>> _fetchAddressPages(String query) async {
    final page1 = await _fetch(
      'address',
      query,
      parseKakaoAddressDocuments,
    );
    if (page1.length < 15) return page1;
    final page2 = await _fetch(
      'address',
      query,
      parseKakaoAddressDocuments,
      page: 2,
    );
    return [...page1, ...page2];
  }

  Future<List<KakaoPlaceHit>> _fetch(
    String type,
    String query,
    List<KakaoPlaceHit> Function(List<dynamic>) parse, {
    int page = 1,
  }) async {
    final functions = _functions ?? Supabase.instance.client.functions;
    try {
      final res = await functions.invoke(
        'kakao-local',
        body: {
          'userId': userId(),
          'type': type,
          'query': query,
          'page': page,
        },
      );
      final body = res.data;
      final docs = body is Map ? body['documents'] : null;
      return docs is List ? parse(docs) : const [];
    } on FunctionException catch (e) {
      final details = e.details;
      throw StateError(
        details is Map && details['error'] != null
            ? details['error'].toString()
            : '주소 검색에 실패했습니다. (${e.status})',
      );
    }
  }
}
