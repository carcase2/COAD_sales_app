// 홈페이지 문의(고수 동기화 `gosu_sites`) 일정 — 자동문의고수 달력·홈 금일 화면이 같이 쓴다.
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/data/gosu_sites_repository.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 홈페이지 문의(고수 동기화 `gosu_sites`) 일정 종류.
enum GosuSiteEventKind {
  visit('방문', Color(0xFFEA580C)),
  measure('실측', Color(0xFF7C3AED)),
  install('설치', Color(0xFF2563EB)),
  tentative('임시시공', Color(0xFF64748B)),
  call('통화', Color(0xFF0D9488));

  const GosuSiteEventKind(this.label, this.color);
  final String label;
  final Color color;
}

/// 홈페이지 문의 한 건의 하루 일정 (방문·정밀실측·설치·다음 통화).
class GosuSiteEvent {
  const GosuSiteEvent(this.kind, this.site, this.ymd, this.time);
  final GosuSiteEventKind kind;
  final GosuSite site;
  final String ymd;

  /// 'HH:mm' (시간이 없으면 null)
  final String? time;
}

String? _kstTime(DateTime t) {
  final k = t.toUtc().add(const Duration(hours: 9));
  if (k.hour == 0 && k.minute == 0) return null;
  return '${k.hour.toString().padLeft(2, '0')}:${k.minute.toString().padLeft(2, '0')}';
}

/// 계약 이후 단계 — 설치·정밀실측은 이 단계 건만 (실측완료 등에 남은 예전 설치일은 재견적 건).
const _afterContract = {'계약완료', '잔금결제대기', '설치완료'};

/// 고수 동기화 결과 → 달력 일정. coad-gosu-followup 웹 달력(`app/calendar/page.tsx`)과 같은 규칙.
/// - 방문: 고수 방문예정일 (접수중은 고객 희망일일 수 있어 뺌) + 접수중 건에 앱에서 '방문 예정 …' 으로 적은 날
/// - 설치·실측: 계약 이후 단계만. 고수 설치일이 없으면 영업 임시 시공일
/// - 통화: 다음 통화 예정일 — 지금 단계에서 적은 것만 ([gosuNextCallPending]).
///   접수중에 적은 예정일이 계약 뒤에도 「지난 통화」로 남던 것을 막는다 (웹 달력과 다른 점).
/// 취소 건은 모두 뺀다.
List<GosuSiteEvent> buildGosuSiteEvents({
  required List<GosuSite> visits,
  required List<GosuSite> receiving,
  required List<GosuSite> measures,
  required List<GosuSite> installs,
  required List<GosuSite> tentatives,
  required List<GosuSite> nextCalls,
  required String fromYmd,
  required String toYmdInclusive,
}) {
  final out = <GosuSiteEvent>[];
  final seen = <String>{};
  bool inRange(String d) =>
      d.compareTo(fromYmd) >= 0 && d.compareTo(toYmdInclusive) <= 0;
  void add(GosuSiteEventKind k, GosuSite s, String ymd, String? time) {
    if (s.workerStatus == kGosuSiteCanceled || !inRange(ymd)) return;
    if (!seen.add('${k.name}|${s.gosuId}|$ymd')) return;
    out.add(GosuSiteEvent(k, s, ymd, time));
  }

  for (final s in visits) {
    final at = s.onsiteAt;
    if (at == null || s.workerStatus == kGosuSiteReceiving) continue;
    add(GosuSiteEventKind.visit, s, gosuKstDay(at), _kstTime(at));
  }
  for (final s in receiving) {
    final plan = parseGosuVisitPlan(s.lastNextAction, s.lastFollowupAt);
    if (plan != null) add(GosuSiteEventKind.visit, s, plan.day, plan.time);
  }
  for (final s in measures) {
    final at = s.measuredAt;
    if (at == null || !_afterContract.contains(s.workerStatus)) continue;
    add(GosuSiteEventKind.measure, s, gosuKstDay(at), _kstTime(at));
  }
  for (final s in installs) {
    final at = s.installedAt;
    if (at == null || !_afterContract.contains(s.workerStatus)) continue;
    add(GosuSiteEventKind.install, s, gosuKstDay(at), _kstTime(at));
  }
  for (final s in tentatives) {
    final raw = s.lastTentativeInstallAt ?? '';
    if (s.installedAt != null || raw.length < 10) continue;
    add(GosuSiteEventKind.tentative, s, raw.substring(0, 10), null);
  }
  for (final s in nextCalls) {
    final raw = s.lastNextActionAt ?? '';
    if (raw.length < 10 || !gosuNextCallPending(s)) continue;
    add(GosuSiteEventKind.call, s, raw.substring(0, 10), null);
  }
  out.sort((a, b) {
    final d = a.ymd.compareTo(b.ymd);
    if (d != 0) return d;
    return (a.time ?? '99').compareTo(b.time ?? '99');
  });
  return out;
}

/// [fromYmd, toYmdInclusive] 홈페이지 문의 일정. 한 종류가 실패해도 나머지는 보이게 각각 빈 목록으로 받는다.
/// 빠진 종류가 있으면 [onPartialFailure] 로 알린다 (화면에서 '일부 못 불러옴' 안내용).
Future<List<GosuSiteEvent>> loadGosuSiteEvents(
  GosuSitesRepository repo,
  String fromYmd,
  String toYmdInclusive, {
  void Function()? onPartialFailure,
}) async {
  var failures = 0;
  Object? firstError;
  Future<List<GosuSite>> safe(Future<List<GosuSite>> f) =>
      f.catchError((Object e) {
        debugPrint('홈페이지 문의 일정 일부 불러오기 실패 $e');
        failures++;
        firstError ??= e;
        return <GosuSite>[];
      });
  final from = fromYmd;
  final to = toYmdInclusive;
  final r = await Future.wait([
    safe(repo.fetchDateBetween('onsite_at', from, to)),
    safe(repo.fetchReceiving()),
    safe(repo.fetchDateBetween('measured_at', from, to)),
    safe(repo.fetchDateBetween('installed_at', from, to)),
    safe(repo.fetchYmdBetween('last_tentative_install_at', from, to)),
    safe(repo.fetchYmdBetween('last_next_action_at', from, to)),
  ]);
  // 전부 실패하면 「일정 없음」으로 보이지 않게 오류로 알린다.
  if (failures == r.length) throw firstError!;
  if (failures > 0) onPartialFailure?.call();
  return buildGosuSiteEvents(
    visits: r[0],
    receiving: r[1],
    measures: r[2],
    installs: r[3],
    tentatives: r[4],
    nextCalls: r[5],
    fromYmd: from,
    toYmdInclusive: to,
  );
}

/// 홈 자동문의고수 페이지용 — 기간 (fromYmd, toYmdInclusive) 홈페이지 문의 일정.
final gosuSiteEventsProvider = FutureProvider.autoDispose
    .family<List<GosuSiteEvent>, (String, String)>((ref, range) {
      return loadGosuSiteEvents(
        ref.read(gosuSitesRepositoryProvider),
        range.$1,
        range.$2,
      );
    });
