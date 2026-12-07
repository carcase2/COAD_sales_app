// 홈페이지 문의(고수) 알림 — 내 담당 건만, 이 기기에 로컬로 예약한다.
//
// 날짜 알림 (앞으로 14일):
//   방문      : 전날 18:00 · 당일 2시간 전(시간 없으면 08:30) · 당일 19:00 방문 결과 기록 안내
//   방문 확정(앱)인데 고수 미등록 : 방문 전날 10:00
//   정밀실측  : 전날 18:00 · 당일 2시간 전(시간 없으면 08:30)
//   설치      : 전날 18:00 · 당일 08:00
//   확인 통화 : 다음 통화 예정일 09:30 (접수중 N차 통화 · 견적 확인 · 계약금 확인)
// 중간 점검 : 매일 10:00 · 16:00 — 그 시각 기준 멈춘 건·오늘 할 일 건수 (둘 다 0이면 안 울림)
//
// 앱을 열 때·다시 볼 때·기록을 저장할 때 다시 맞춘다 (고수 동기화로 바뀐 날짜 반영).

import 'package:coad_customer_calls/core/utils/gosu_permissions.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/services/notification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const int _horizonDays = 14;
const int _maxReminders = 40; // iOS 는 앱 전체 예약 64개 제한
const List<int> kGosuCheckHours = [10, 16];

/// 한국 시각 → 기기 벽시계 (앱은 기기가 서울 시간이라고 본다)
DateTime _kstWall(DateTime t) {
  final k = t.toUtc().add(const Duration(hours: 9));
  return DateTime(k.year, k.month, k.day, k.hour, k.minute);
}

DateTime _at(String day, int h, [int m = 0]) => DateTime(
  int.parse(day.substring(0, 4)),
  int.parse(day.substring(5, 7)),
  int.parse(day.substring(8, 10)),
  h,
  m,
);

bool _hasTime(DateTime wall) => wall.hour != 0 || wall.minute != 0;

String _hm(DateTime w) =>
    '${w.hour.toString().padLeft(2, '0')}:${w.minute.toString().padLeft(2, '0')}';

/// 당일 알림: 시간이 있으면 2시간 전(07:00 보다 이르지 않게), 없으면 [fallbackHour]:[fallbackMin]
DateTime _dayOf(DateTime wall, int fallbackHour, [int fallbackMin = 0]) {
  final day = DateTime(wall.year, wall.month, wall.day);
  if (!_hasTime(wall)) {
    return day.add(Duration(hours: fallbackHour, minutes: fallbackMin));
  }
  final before = wall.subtract(const Duration(hours: 2));
  final earliest = day.add(const Duration(hours: 7));
  return before.isBefore(earliest) ? earliest : before;
}

String _who(GosuSite s) =>
    [s.displayName, gosuSiteRegion(s)].where((e) => e != '-').join(' · ');

String _when(DateTime wall) =>
    '${gosuDayLabel('${wall.year.toString().padLeft(4, '0')}-${wall.month.toString().padLeft(2, '0')}-${wall.day.toString().padLeft(2, '0')}')}${_hasTime(wall) ? ' ${_hm(wall)}' : ''}';

/// [sites](내 담당 건)로 알림 목록을 만든다. [now] 는 기기 벽시계.
@visibleForTesting
List<GosuSiteReminder> buildGosuSiteReminders(
  List<GosuSite> sites, {
  required DateTime now,
}) {
  final out = <GosuSiteReminder>[];
  final limit = now.add(const Duration(days: _horizonDays));

  void add(String key, GosuSite s, String title, String body, DateTime when) {
    if (!when.isAfter(now) || when.isAfter(limit)) return;
    out.add(
      GosuSiteReminder(
        key: '$key:${s.gosuId}',
        title: title,
        body: body,
        when: when,
        gosuId: s.gosuId,
      ),
    );
  }

  for (final s in sites) {
    final stage = gosuStageFor(s);
    if (stage == null || stage.closed) continue;
    final key = stage.key;

    // 방문 (고수 방문일)
    if ((key == GosuStageKey.accepted || key == GosuStageKey.checksheet) &&
        s.onsiteAt != null) {
      final w = _kstWall(s.onsiteAt!);
      final day = DateTime(w.year, w.month, w.day);
      add(
        'visit-eve',
        s,
        '내일 방문 · ${s.displayName}',
        '${_when(w)} · ${_who(s)} · ${s.productLabel}',
        day.subtract(const Duration(hours: 6)), // 전날 18:00
      );
      add(
        'visit-day',
        s,
        '오늘 방문 · ${s.displayName}',
        '${_when(w)} · ${s.displayPhone} · ${s.address ?? gosuSiteRegion(s)}',
        _dayOf(w, 8, 30),
      );
      if (gosuVisitResultFor(s) == null) {
        add(
          'visit-result',
          s,
          '방문 결과 기록 · ${s.displayName}',
          '오늘 방문한 결과(방문함·일정 변경·고객 취소·못 감)를 앱에 남겨 주세요',
          day.add(const Duration(hours: 19)),
        );
      }
    }

    // ② 방문 확정(앱)인데 고수에 방문일 미등록 → 방문 전날 10:00
    if (key == GosuStageKey.visitset) {
      final plan = parseGosuVisitPlan(s.lastNextAction, s.lastFollowupAt);
      if (plan != null) {
        add(
          'visit-register',
          s,
          '🚨 고수에 방문일 등록 · ${s.displayName}',
          '${gosuDayLabel(plan.day, plan.time)} 방문인데 고수에 아직 방문일이 없습니다',
          _at(gosuAddDays(plan.day, -1), 10),
        );
      }
    }

    // 정밀실측 (계약 후)
    if ((key == GosuStageKey.contracted || key == GosuStageKey.installwait) &&
        s.measuredAt != null) {
      final w = _kstWall(s.measuredAt!);
      final day = DateTime(w.year, w.month, w.day);
      add(
        'measure-eve',
        s,
        '내일 정밀실측 · ${s.displayName}',
        '${_when(w)} · ${_who(s)} · ${s.productLabel}',
        day.subtract(const Duration(hours: 6)),
      );
      add(
        'measure-day',
        s,
        '오늘 정밀실측 · ${s.displayName}',
        '${_when(w)} · ${s.displayPhone} · ${s.address ?? gosuSiteRegion(s)}',
        _dayOf(w, 8, 30),
      );
    }

    // 설치
    if (key == GosuStageKey.installwait && s.installedAt != null) {
      final w = _kstWall(s.installedAt!);
      final day = DateTime(w.year, w.month, w.day);
      add(
        'install-eve',
        s,
        '내일 설치 · ${s.displayName}',
        '${_when(w)} · ${_who(s)} · ${s.productLabel}',
        day.subtract(const Duration(hours: 6)),
      );
      add(
        'install-day',
        s,
        '오늘 설치 · ${s.displayName}',
        '${_when(w)} · ${s.displayPhone} · ${s.address ?? gosuSiteRegion(s)}',
        day.add(const Duration(hours: 8)),
      );
    }

    // 다음 확인 통화 예정일
    final next = s.lastNextActionAt;
    if (next != null && next.length >= 10) {
      String? what;
      if (key == GosuStageKey.receiving) {
        final c = s.lastResult == null ? null : parseGosuSiteCall(s.lastResult!);
        if (c != null && c.outcome != kGosuSiteCallCancel) {
          what = '${c.round + 1}차 통화';
        }
      } else if (key == GosuStageKey.quoted &&
          gosuStageCallFor(GosuStageCallKind.quote, s) != null) {
        what = '견적 확인 통화';
      } else if (key == GosuStageKey.contractwait &&
          gosuStageCallFor(GosuStageCallKind.deposit, s) != null) {
        what = '계약금 확인 통화';
      }
      if (what != null) {
        add(
          'call',
          s,
          '오늘 $what · ${s.displayName}',
          '${s.displayPhone} · ${gosuStageLabel(s)}${s.lastReason != null ? ' · 지난 통화: ${s.lastReason}' : ''}',
          _at(next.substring(0, 10), 9, 30),
        );
      }
    }
  }

  out.sort((a, b) => a.when.compareTo(b.when));
  final dated = out.take(_maxReminders - kGosuCheckHours.length * 2).toList();

  // 중간 점검: 오늘·내일의 10시·16시 중 아직 안 지난 것 (그 시각 기준으로 계산)
  final checks = <GosuSiteReminder>[];
  for (var d = 0; d < 2; d++) {
    for (final h in kGosuCheckHours) {
      final when = DateTime(now.year, now.month, now.day + d, h);
      if (!when.isAfter(now)) continue;
      final r = gosuCheckSummary(sites, when);
      if (r == null) continue;
      checks.add(
        GosuSiteReminder(
          key: 'check:${when.day}-$h',
          title: r.$1,
          body: r.$2,
          when: when,
        ),
      );
    }
  }
  return [...dated, ...checks];
}

/// 점검 알림 제목·본문. 멈춘 건·오늘 할 일이 둘 다 없으면 null.
(String, String)? gosuCheckSummary(List<GosuSite> sites, DateTime wallAt) {
  final at = DateTime.utc(
    wallAt.year,
    wallAt.month,
    wallAt.day,
    wallAt.hour,
    wallAt.minute,
  ).subtract(const Duration(hours: 9));
  final today = gosuKstDay(at);
  final stale = <GosuSite>[];
  var todo = 0;
  for (final s in sites) {
    if (gosuPipelineStale(s, now: at) != null) stale.add(s);
    final dates = [s.onsiteAt, s.measuredAt, s.installedAt];
    if (dates.any((d) => d != null && gosuKstDay(d) == today) ||
        (s.lastNextActionAt ?? '').startsWith(today)) {
      todo++;
    }
  }
  if (stale.isEmpty && todo == 0) return null;
  final head = [
    if (stale.isNotEmpty) '멈춘 건 ${stale.length}',
    if (todo > 0) '오늘 일정 $todo',
  ].join(' · ');
  final names = stale.take(3).map((s) => s.displayName).join(', ');
  return (
    '홈페이지 문의 점검 · $head',
    stale.isEmpty
        ? '오늘 방문·실측·설치·확인 통화를 확인해 주세요'
        : '$names${stale.length > 3 ? ' 외 ${stale.length - 3}건' : ''} — 눌러서 진행 목록 확인',
  );
}

/// 로그인·재개·기록 저장·설정 변경 후 고수 알림을 다시 맞춘다.
Future<void> refreshGosuSiteReminders(WidgetRef ref) async {
  try {
    final user = ref.read(authControllerProvider);
    final name = (user?.name ?? '').trim();
    final enabled =
        ref
            .read(appDependenciesProvider)
            .prefs
            .getBool(NotificationService.prefKeyNotifyGosuSite) ??
        true;
    if (user == null || !canAccessGosuCalls(user) || name.isEmpty || !enabled) {
      await NotificationService.cancelGosuSiteReminders();
      return;
    }
    final sites = await ref
        .read(gosuSitesRepositoryProvider)
        .fetchOpenForWorker(name);
    final now = DateTime.now();
    await NotificationService.syncGosuSiteReminders(
      buildGosuSiteReminders(sites, now: now),
    );
  } catch (e) {
    debugPrint('[gosu-site] reminder refresh failed: $e');
  }
}
