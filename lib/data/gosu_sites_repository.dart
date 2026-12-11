import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:coad_customer_calls/core/config/env.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// 홈 · 허브에 보여 줄 홈페이지 문의 건수.
class GosuSiteCounts {
  const GosuSiteCounts({
    required this.today,
    this.todayReceiving = 0,
    this.todayAccepted = 0,
    required this.receiving,
    required this.stale,
    required this.cancelNoReason,
  });

  final int today;

  /// 오늘 접수 중 아직 접수중(통화 필요) / 접수완료 이후.
  final int todayReceiving;
  final int todayAccepted;
  final int receiving;
  final int stale;
  final int cancelNoReason;

  static const empty = GosuSiteCounts(
    today: 0,
    receiving: 0,
    stale: 0,
    cancelNoReason: 0,
  );
}

class GosuSyncResult {
  const GosuSyncResult({required this.ok, this.statusChanges = 0, this.error});

  final bool ok;
  final int statusChanges;
  final String? error;
}

/// 고수 사이트 홈페이지 문의(coad-gosu-followup 동기화 결과).
/// 앱은 읽기 + 통화/취소 사유 기록(gosu_site_followups 추가)만 한다.
class GosuSitesRepository {
  GosuSitesRepository();

  final SupabaseClient _client = Supabase.instance.client;

  /// 고수 현장 테이블(gosu_sites·gosu_site_followups·gosu_sync_runs·뷰 gosu_sites_board)은
  /// DB의 gosu 스키마에 있다. public 의 같은 이름은 옛 앱 버전용 호환 뷰라 새 코드는 쓰지 않는다.
  late final SupabaseQuerySchema _gosu = _client.schema('gosu');

  static const String _board = 'gosu_sites_board';

  /// 보드는 최근 180일 접수만 (통계용 과거 건 제외) — 웹과 같음.
  static const int boardDays = 180;

  String _boardSinceIso() => DateTime.now()
      .toUtc()
      .subtract(const Duration(days: boardDays))
      .toIso8601String();

  /// 서버는 한 번에 1000건까지만 돌려준다 (limit 를 더 크게 줘도 잘린다).
  /// 1000건씩 나눠 끝까지 받는다. [maxRows] 는 혹시 모를 폭주 방지.
  Future<List<GosuSite>> _fetchAll(
    Future<List<dynamic>> Function(int from, int to) page, {
    int maxRows = 5000,
  }) async {
    const size = 1000;
    final out = <GosuSite>[];
    while (out.length < maxRows) {
      final res = await page(out.length, out.length + size - 1);
      out.addAll(_sites(res));
      if (res.length < size) break;
    }
    return out;
  }

  List<GosuSite> _sites(List<dynamic> rows) => rows
      .whereType<Map>()
      .map((e) => GosuSite.fromJson(Map<String, dynamic>.from(e)))
      .toList();

  /// 접수중 (최근 180일). 최신 접수가 위.
  Future<List<GosuSite>> fetchReceiving() async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .eq('worker_status', kGosuSiteReceiving)
          .gte('received_at', _boardSinceIso())
          .order('received_at', ascending: false)
          .order('gosu_id')
          .range(from, to),
    );
  }

  /// 진행 중 (접수중·설치완료·취소를 뺀 고수 상태, 최근 180일) + 앱에 '방문일 확정'을 적은 접수중(②).
  /// 단계(①~⑪)는 [gosuStageFor] 로 나눈다.
  Future<List<GosuSite>> fetchInProgress() async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .not(
            'worker_status',
            'in',
            '("$kGosuSiteReceiving","$kGosuSiteCanceled","설치완료")',
          )
          .gte('received_at', _boardSinceIso())
          .order('received_at', ascending: false)
          .order('gosu_id')
          .range(from, to),
    );
  }

  /// 하루(한국 날짜)에 들어온 건 — 상태 무관.
  Future<List<GosuSite>> fetchReceivedOn(String ymd) =>
      fetchReceivedBetween(ymd, ymd);

  /// [fromYmd, toYmdInclusive] (한국 날짜)에 들어온 건 — 상태 무관.
  Future<List<GosuSite>> fetchReceivedBetween(
    String fromYmd,
    String toYmdInclusive,
  ) async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .gte('received_at', seoulDayStartUtcIso(fromYmd))
          .lt('received_at', seoulDayEndExclusiveUtcIso(toYmdInclusive))
          .order('received_at', ascending: false)
          .order('gosu_id')
          .range(from, to),
    );
  }

  /// 기간 접수 건수 (금일 접수 타일의 홈페이지 몫).
  Future<int> countReceivedBetween(String fromYmd, String toYmdInclusive) {
    return _gosu
        .from('gosu_sites')
        .count(CountOption.exact)
        .gte('received_at', seoulDayStartUtcIso(fromYmd))
        .lt('received_at', seoulDayEndExclusiveUtcIso(toYmdInclusive));
  }

  /// [fromYmd, toYmdInclusive] 에 앱 기록(통화·방문 결과 등)이 있었거나 고수에서 바뀐 건.
  String _updatedOr(String fromYmd, String toYmdInclusive) {
    final a = seoulDayStartUtcIso(fromYmd);
    final b = seoulDayEndExclusiveUtcIso(toYmdInclusive);
    return 'and(last_followup_at.gte.$a,last_followup_at.lt.$b),'
        'and(gosu_updated_at.gte.$a,gosu_updated_at.lt.$b)';
  }

  /// 기간 업데이트 — 앱 기록이 있었거나 고수 상태가 바뀐 건 (금일 업데이트의 홈페이지 몫).
  Future<List<GosuSite>> fetchUpdatedBetween(
    String fromYmd,
    String toYmdInclusive,
  ) async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .or(_updatedOr(fromYmd, toYmdInclusive))
          .order('received_at', ascending: false)
          .order('gosu_id')
          .range(from, to),
    );
  }

  Future<int> countUpdatedBetween(String fromYmd, String toYmdInclusive) {
    return _gosu
        .from(_board)
        .count(CountOption.exact)
        .or(_updatedOr(fromYmd, toYmdInclusive));
  }

  static const String _closedStatuses = '("$kGosuSiteCanceled","설치완료")';

  /// 종료 전 (취소·설치완료 제외, 최근 180일) — 팔로업중의 홈페이지 몫.
  Future<List<GosuSite>> fetchOpen() async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .not('worker_status', 'in', _closedStatuses)
          .gte('received_at', _boardSinceIso())
          .order('received_at', ascending: false)
          .order('gosu_id')
          .range(from, to),
    );
  }

  Future<int> countOpen() {
    return _gosu
        .from(_board)
        .count(CountOption.exact)
        .not('worker_status', 'in', _closedStatuses)
        .gte('received_at', _boardSinceIso());
  }

  // ---- 고수 사이트 동기화 (coad-gosu-followup POST /api/sync) ----

  /// 마지막 동기화가 이보다 오래되면 화면을 열 때 자동으로 동기화한다 (웹과 같은 15분).
  static const Duration autoSyncAfter = Duration(minutes: 15);
  static Future<GosuSyncResult>? _inFlight;

  bool get canSync => gosuSyncToken.isNotEmpty;

  /// 고수 사이트에서 지금 가져온다 (보통 20~30초). 이미 돌고 있으면 그 결과를 같이 기다린다.
  Future<GosuSyncResult> syncNow() {
    return _inFlight ??= _postSync().whenComplete(() => _inFlight = null);
  }

  /// 마지막 성공 동기화가 [autoSyncAfter] 보다 오래됐으면 동기화. 동기화했으면 true.
  Future<bool> syncIfStale() async {
    if (!canSync) return false;
    // 자동 동기화는 조용히 도는 것이라, 오프라인 등으로 실패해도 화면을 막지 않는다.
    try {
      final last = await fetchLastSyncAt();
      if (last != null &&
          DateTime.now().toUtc().difference(last) < autoSyncAfter) {
        return false;
      }
      final r = await syncNow();
      return r.ok;
    } catch (_) {
      return false;
    }
  }

  Future<GosuSyncResult> _postSync() async {
    if (!canSync) {
      return const GosuSyncResult(
        ok: false,
        // 직원 화면에 뜨는 문구 — 설정 이름(GOSU_SYNC_TOKEN) 대신 할 일을 알린다.
        error: '이 앱 버전에서는 고수 새로고침을 쓸 수 없습니다. 앱을 최신으로 업데이트하거나 관리자에게 알려 주세요.',
      );
    }
    try {
      final res = await http
          .post(
            Uri.parse('$gosuFollowupUrl/api/sync'),
            headers: {'x-sync-token': gosuSyncToken},
          )
          .timeout(const Duration(seconds: 75));
      Map<String, dynamic> body = const {};
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (res.statusCode == 200 && body['ok'] == true) {
        return GosuSyncResult(
          ok: true,
          statusChanges: (body['statusChanges'] as num?)?.toInt() ?? 0,
        );
      }
      return GosuSyncResult(
        ok: false,
        error: res.statusCode == 401
            ? '고수 새로고침 권한이 없습니다. 관리자에게 알려 주세요. (401)'
            : '고수에서 가져오지 못했습니다. 잠시 후 다시 시도해 주세요. (${res.statusCode})',
      );
    } on TimeoutException {
      return const GosuSyncResult(
        ok: false,
        error: '고수 동기화가 오래 걸려 중단했습니다. 잠시 후 다시 시도해 주세요.',
      );
    } catch (e) {
      // 영어 예외 원문은 로그로만 — 대부분 네트워크 끊김이다.
      debugPrint('gosu sync 실패: $e');
      return const GosuSyncResult(
        ok: false,
        error: '고수에서 가져오지 못했습니다. 네트워크를 확인하고 다시 시도해 주세요.',
      );
    }
  }

  /// 최근 [days]일 안에 접수취소된 건. 취소일이 비면 고수 마지막 수정일로 판단.
  Future<List<GosuSite>> fetchCanceled({int days = 30}) async {
    final since = DateTime.now()
        .toUtc()
        .subtract(Duration(days: days))
        .toIso8601String();
    final res = await _gosu
        .from(_board)
        .select()
        .eq('worker_status', kGosuSiteCanceled)
        .or(
          'canceled_at.gte.$since,and(canceled_at.is.null,gosu_updated_at.gte.$since)',
        )
        .order('received_at', ascending: false);
    return _sites(res);
  }

  /// 방문예정일이 [fromYmd, toYmdInclusive] 안에 있는 건 (한국 날짜).
  Future<List<GosuSite>> fetchVisitsBetween(
    String fromYmd,
    String toYmdInclusive,
  ) => fetchDateBetween('onsite_at', fromYmd, toYmdInclusive);

  /// [column] (onsite_at · measured_at · installed_at) 이 [fromYmd, toYmdInclusive] 안에 있는 건.
  Future<List<GosuSite>> fetchDateBetween(
    String column,
    String fromYmd,
    String toYmdInclusive,
  ) async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .gte(column, seoulDayStartUtcIso(fromYmd))
          .lt(column, seoulDayEndExclusiveUtcIso(toYmdInclusive))
          .order(column)
          .order('gosu_id')
          .range(from, to),
    );
  }

  /// 날짜(YYYY-MM-DD) 칸 [column] (last_next_action_at · last_tentative_install_at) 이
  /// [fromYmd, toYmdInclusive] 안에 있는 건.
  Future<List<GosuSite>> fetchYmdBetween(
    String column,
    String fromYmd,
    String toYmdInclusive,
  ) async {
    return _fetchAll(
      (from, to) => _gosu
          .from(_board)
          .select()
          .gte(column, fromYmd)
          .lt(column, addDaysToYmd(toYmdInclusive, 1))
          .order(column)
          .order('gosu_id')
          .range(from, to),
    );
  }

  /// 내 담당 건 알림용: [fromYmd] 부터 [toYmdInclusive] 까지 방문·정밀실측·설치일이 있는 진행 건 +
  /// 접수중·진행 중 건 (다음 통화 예정일·멈춘 건 점검용). 담당자 이름으로 거른다.
  Future<List<GosuSite>> fetchOpenForWorker(String workerName) async {
    final res = await _gosu
        .from(_board)
        .select()
        .eq('worker_name', workerName)
        .not('worker_status', 'in', '("$kGosuSiteCanceled","설치완료")')
        .gte('received_at', _boardSinceIso())
        .order('received_at', ascending: false)
        .limit(1000);
    return _sites(res);
  }

  Future<GosuSite?> fetchSite(String gosuId) async {
    final res = await _gosu
        .from(_board)
        .select()
        .eq('gosu_id', gosuId)
        .maybeSingle();
    return res == null ? null : GosuSite.fromJson(res);
  }

  Future<List<GosuSiteFollowup>> fetchFollowups(String gosuId) async {
    final res = await _gosu
        .from('gosu_site_followups')
        .select()
        .eq('gosu_id', gosuId)
        .order('created_at', ascending: false);
    return res
        .whereType<Map>()
        .map((e) => GosuSiteFollowup.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 취소 사유를 이미 적은 건의 gosu_id.
  Future<Set<String>> fetchCancelReasonIds(Iterable<String> gosuIds) async {
    final ids = gosuIds.toList();
    if (ids.isEmpty) return {};
    final out = <String>{};
    for (var i = 0; i < ids.length; i += 200) {
      final chunk = ids.sublist(i, (i + 200).clamp(0, ids.length));
      final res = await _gosu
          .from('gosu_site_followups')
          .select('gosu_id')
          .eq('stage', kGosuSiteCancelStage)
          .inFilter('gosu_id', chunk);
      for (final r in res.whereType<Map>()) {
        out.add(r['gosu_id'].toString());
      }
    }
    return out;
  }

  /// 마지막 동기화 시각 (coad-gosu-followup 이 20분마다 / 웹 목록을 열 때 돌린다).
  Future<DateTime?> fetchLastSyncAt() async {
    final res = await _gosu
        .from('gosu_sync_runs')
        .select('ran_at')
        .eq('ok', true)
        .order('ran_at', ascending: false)
        .limit(1)
        .maybeSingle();
    return res == null ? null : parseSupabaseTimestampUtc(res['ran_at']);
  }

  Future<GosuSiteCounts> fetchCounts() async {
    final results = await Future.wait([
      fetchReceivedOn(todayYmdSeoul()),
      fetchReceiving(),
      fetchCanceled(),
    ]);
    final canceled = results[2];
    final withReason = await fetchCancelReasonIds(
      canceled.map((s) => s.gosuId),
    );
    final now = DateTime.now();
    return GosuSiteCounts(
      today: results[0].length,
      todayReceiving: results[0]
          .where((s) => gosuSiteBucket(s) == GosuSiteBucket.receiving)
          .length,
      todayAccepted: results[0]
          .where((s) => gosuSiteBucket(s) == GosuSiteBucket.accepted)
          .length,
      receiving: results[1].length,
      stale: results[1]
          .where((s) => gosuSiteStaleReason(s, now: now) != null)
          .length,
      cancelNoReason: canceled
          .where((s) => !withReason.contains(s.gosuId) && s.gosuMemo == null)
          .length,
    );
  }

  /// 통화 기록 (접수중 건).
  Future<void> insertCall({
    required GosuSite site,
    required int round,
    required String outcome,
    required String content,
    required String author,
    String? nextCallYmd,
    String? visitLabel,
  }) async {
    await _gosu.from('gosu_site_followups').insert({
      'gosu_id': site.gosuId,
      'stage': site.workerStatus,
      'result': gosuSiteCallResultText(round, outcome),
      'reason': content.trim(),
      // 통화 결과 '취소'는 다음 통화가 없어 예정일 없이 남긴다.
      'next_action': visitLabel != null
          ? '$kGosuSiteVisitPrefix$visitLabel'
          : nextCallYmd == null
          ? null
          : '${round + 1}차 통화',
      'next_action_at': nextCallYmd,
      'author': author,
    });
  }

  /// 방문 결과 (고수 접수완료·체크시트 미제출 건, 방문일 당일부터).
  /// 일정 변경이면 [newVisitLabel] ("11/28(금) 14:00") 을 '방문 예정 …' 으로 남긴다.
  Future<void> insertVisitResult({
    required GosuSite site,
    required String outcome,
    required String? note,
    required String author,
    String? newVisitLabel,
  }) async {
    final n = note?.trim() ?? '';
    await _gosu.from('gosu_site_followups').insert({
      'gosu_id': site.gosuId,
      'stage': kGosuVisitStage,
      'result': gosuVisitResultText(outcome),
      'reason': n.isEmpty ? null : n,
      'next_action': newVisitLabel == null
          ? null
          : '$kGosuSiteVisitPrefix$newVisitLabel',
      'author': author,
    });
  }

  /// ⑥견적 확인 · ⑦계약금 확인 통화. 포기(진행 안 함·계약 포기)는 예정일 없이 남긴다.
  Future<void> insertStageCall({
    required GosuSite site,
    required GosuStageCallKind kind,
    required String outcome,
    required String content,
    required String author,
    String? nextCallYmd,
  }) async {
    final sc = kGosuStageCalls[kind]!;
    await _gosu.from('gosu_site_followups').insert({
      'gosu_id': site.gosuId,
      'stage': sc.stage,
      'result': gosuStageCallText(kind, outcome),
      'reason': content.trim(),
      'next_action': nextCallYmd == null ? null : '${sc.stage} 통화',
      'next_action_at': nextCallYmd,
      'author': author,
    });
  }

  /// 접수취소 사유 (취소 건).
  Future<void> insertCancelReason({
    required GosuSite site,
    required String reason,
    required String? note,
    required String author,
  }) async {
    final n = note?.trim() ?? '';
    await _gosu.from('gosu_site_followups').insert({
      'gosu_id': site.gosuId,
      'stage': kGosuSiteCancelStage,
      'result': reason,
      'reason': n.isEmpty ? null : n,
      'author': author,
    });
  }
}
