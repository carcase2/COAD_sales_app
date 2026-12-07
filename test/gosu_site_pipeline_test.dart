// coad-gosu-followup scripts/test-logic.ts (ver.0.8.0) 와 같은 경우를 Dart 로 확인한다.
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_reminders.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime u(String iso) => DateTime.parse(iso).toUtc();

GosuSite s({
  String status = '접수완료',
  String received = '2026-11-10T00:00:00Z',
  String? since = '2026-11-20T00:00:00Z',
  String? onsite,
  String? lastAt,
  String? lastResult,
  String? lastNext,
  String? lastNextAt,
  String? statusCode,
  String? admin,
  String? depositStatus,
  String? measured,
  String? installed,
  String? worker = '김영업',
  int followups = 0,
}) => GosuSite(
  gosuId: 'g1',
  receivedAt: u(received),
  workerStatus: status,
  statusSince: since == null ? null : u(since),
  onsiteAt: onsite == null ? null : u(onsite),
  lastFollowupAt: lastAt == null ? null : u(lastAt),
  lastResult: lastResult,
  lastNextAction: lastNext,
  lastNextActionAt: lastNextAt,
  statusCode: statusCode,
  adminStatusCode: admin,
  depositStatus: depositStatus,
  measuredAt: measured == null ? null : u(measured),
  installedAt: installed == null ? null : u(installed),
  workerName: worker,
  customerName: '홍길동',
  followupCount: followups,
);

void main() {
  final now = u('2026-11-27T03:00:00Z'); // 11/27(금) 12시 KST

  test('앱에 적은 방문일과 고수 방문일 비교', () {
    final p = parseGosuVisitPlan(
      '방문 예정 11/28(금) 14:00',
      u('2026-11-26T01:00:00Z'),
    )!;
    expect((p.day, p.time), ('2026-11-28', '14:00'));
    final jan = parseGosuVisitPlan('방문 예정 1/5(화)', u('2026-12-20T01:00:00Z'))!;
    expect((jan.day, jan.time), ('2027-01-05', null));
    expect(parseGosuVisitPlan('2차 통화', now), isNull);

    GosuSite v(String status, String onsite, String? next) => s(
      status: status,
      onsite: onsite,
      lastNext: next,
      lastAt: '2026-11-26T01:00:00Z',
    );
    expect(
      gosuVisitMismatch(v('접수완료', '2026-11-28T05:00:00Z', '방문 예정 11/28(금) 14:00')),
      isNull,
    );
    final m = gosuVisitMismatch(
      v('접수완료', '2026-11-29T01:00:00Z', '방문 예정 11/28(금) 14:00'),
    )!;
    expect((m.app, m.gosu), ('11/28(토) 14:00', '11/29(일) 10:00'));
    expect(
      gosuVisitMismatch(v('접수중', '2026-11-29T01:00:00Z', '방문 예정 11/28(금) 14:00')),
      isNull,
    );
    expect(gosuVisitMismatch(v('접수완료', '2026-11-29T01:00:00Z', null)), isNull);
  });

  test('방문 임박인데 고수 미등록이면 바로 지연', () {
    GosuSite r(String? next) => s(
      status: '접수중',
      received: '2026-11-26T00:00:00Z',
      lastAt: '2026-11-27T01:00:00Z',
      lastResult: '1차 통화 · 방문일 확정',
      lastNext: next,
    );
    expect(
      gosuSiteStaleReason(r('방문 예정 11/28(토) 14:00'), now: now),
      startsWith('🚨 내일 방문(11/28(토) 14:00)인데 고수에 방문일 미등록'),
    );
    expect(gosuSiteStaleReason(r('방문 예정 11/27(금)'), now: now), contains('오늘 방문'));
    expect(gosuSiteStaleReason(r('방문 예정 11/26(목)'), now: now), contains('방문일 지남'));
    expect(gosuSiteStaleReason(r('방문 예정 11/30(월)'), now: now), isNull);
    expect(gosuSiteStaleReason(r(null), now: now), isNull);
  });

  test('방문 결과: 방문일부터 기록, 방문함인데 체크시트 없으면 지연', () {
    final base = s(onsite: '2026-11-26T01:00:00Z', statusCode: '1001');
    expect(gosuVisitResultDue(base, now: now), isTrue);
    expect(
      gosuVisitResultDue(s(onsite: '2026-11-28T01:00:00Z'), now: now),
      isFalse,
    );
    expect(gosuRecordKindFor(base, now: now), GosuRecordKind.visit);
    expect(gosuPipelineStale(base, now: now), contains('방문 결과 기록 없음'));

    GosuSite done(String r, [String onsite = '2026-11-26T01:00:00Z']) => s(
      onsite: onsite,
      lastResult: '방문 결과 · $r',
      lastAt: '2026-11-26T09:00:00Z',
    );
    expect(gosuVisitResultFor(done('방문함')), '방문함');
    expect(gosuSubStage(done('방문함')), '방문 결과: 방문함');
    expect(
      gosuPipelineStale(done('방문함'), now: now),
      contains('방문 완료(11/26) · 체크시트 미제출 1일째'),
    );
    expect(
      gosuPipelineStale(done('방문함'), now: u('2026-11-26T10:00:00Z')),
      isNull,
    );
    expect(gosuPipelineStale(done('일정 변경'), now: now), contains('새 날짜로 수정'));
    expect(gosuPipelineStale(done('고객 취소'), now: now), contains('접수취소 처리'));
    expect(gosuPipelineStale(done('못 감'), now: now), contains('새 방문일 잡기'));
    final moved = done('일정 변경', '2026-11-30T01:00:00Z');
    expect(gosuVisitResultFor(moved), isNull);
    expect(gosuPipelineStale(moved, now: now), isNull);
  });

  test('진행 단계 ①~⑪', () {
    final rcv = s(status: '접수중', since: '2026-11-10T00:00:00Z');
    expect(gosuStageFor(rcv)?.key, GosuStageKey.receiving);
    final vs = s(
      status: '접수중',
      lastResult: '1차 통화 · 방문일 확정',
      lastAt: '2026-11-26T01:00:00Z',
    );
    expect(gosuStageFor(vs)?.no, 2);
    expect(gosuStageLabel(vs), '② 방문 확정(앱)');
    expect(gosuSubStage(vs), '고수에 방문일 등록 대기');
    expect(gosuPipelineStale(vs, now: now), contains('방문일 미등록'));
    expect(gosuStageFor(s(status: '접수완료'))?.no, 3);

    final bid = s(status: '실측완료', since: '2026-11-20T00:00:00Z');
    expect(gosuStageFor(bid)?.no, 5);
    expect(gosuStageFor(s(status: '실측완료', statusCode: '3001'))?.no, 6);
    expect(
      gosuStageFor(s(status: '실측완료', statusCode: '3001', admin: '2009'))?.key,
      GosuStageKey.bidfail,
    );
    final quoted = s(status: '실측완료', statusCode: '3001');
    expect(
      gosuPipelineStale(quoted, now: now),
      contains('견적 도착 7일째 · 고객 결정 확인 통화 기록 없음'),
    );
    expect(gosuRecordKindFor(quoted, now: now), GosuRecordKind.quote);
    final review = s(
      status: '실측완료',
      statusCode: '3001',
      lastResult: '견적 확인 · 검토 중',
      lastAt: '2026-11-26T02:00:00Z',
      lastNextAt: '2026-11-29',
    );
    expect(gosuPipelineStale(review, now: now), isNull);
    expect(gosuSubStage(review), '견적 확인: 검토 중');

    final deposit = s(status: '계약완료', since: '2026-11-22T00:00:00Z');
    expect(gosuStageFor(deposit)?.no, 7);
    expect(
      gosuPipelineStale(deposit, now: now),
      contains('계약금 5일째 미입금 · 확인 통화 기록 없음'),
    );
    final promised = s(
      status: '계약완료',
      since: '2026-11-22T00:00:00Z',
      lastResult: '계약금 확인 · 입금 약속',
      lastAt: '2026-11-26T02:00:00Z',
      lastNextAt: '2026-11-28',
    );
    expect(gosuPipelineStale(promised, now: now), isNull);
    expect(gosuStageDetail(promised), '다음 확인 통화 11/28');

    final paid = s(
      status: '계약완료',
      depositStatus: '결제완료',
      since: '2026-11-10T00:00:00Z',
    );
    expect(gosuStageFor(paid)?.no, 8);
    expect(gosuSubStage(paid), '정밀실측 날짜 없음 · 설치일 대기');
    final measured = s(
      status: '계약완료',
      depositStatus: '결제완료',
      since: '2026-11-10T00:00:00Z',
      measured: '2026-11-22T01:00:00Z',
    );
    expect(
      gosuPipelineStale(measured, now: now),
      contains('정밀실측(11/22) 5일 지남 · 설치일 미정'),
    );
    expect(gosuMeasureCell(measured, now: now), '11/22 끝');

    final sched = s(
      status: '계약완료',
      depositStatus: '결제완료',
      statusCode: '6001',
      installed: '2026-12-05T00:00:00Z',
      measured: '2026-12-01T01:00:00Z',
    );
    expect(gosuStageFor(sched)?.no, 9);
    expect(gosuSubStage(sched, now: now), '정밀실측 예정 · 시공 대기');
    expect(gosuStageDetail(sched), '설치 12/5');
    expect(gosuStageFor(s(status: '잔금결제대기'))?.no, 10);
    expect(gosuStageFor(s(status: '설치완료'))?.no, 11);
  });

  group('알림', () {
    // 기기 벽시계(서울) 11/27 12:00
    final wall = DateTime(2026, 11, 27, 12);

    test('방문 전날 18시·당일 2시간 전·당일 19시 결과 기록', () {
      final visit = s(onsite: '2026-11-28T05:00:00Z'); // 11/28 14:00 KST
      final r = buildGosuSiteReminders([visit], now: wall);
      final byKey = {for (final x in r) x.key.split(':').first: x};
      expect(byKey['visit-eve']!.when, DateTime(2026, 11, 27, 18));
      expect(byKey['visit-day']!.when, DateTime(2026, 11, 28, 12));
      expect(byKey['visit-result']!.when, DateTime(2026, 11, 28, 19));
      expect(byKey['visit-eve']!.gosuId, 'g1');
    });

    test('정밀실측·설치·확인 통화 날짜', () {
      final sched = s(
        status: '계약완료',
        depositStatus: '결제완료',
        statusCode: '6001',
        installed: '2026-12-05T00:00:00Z',
        measured: '2026-11-30T15:00:00Z', // 12/1 00:00 KST = 시간 없음 → 당일 08:30
      );
      final promised = s(
        status: '계약완료',
        lastResult: '계약금 확인 · 입금 약속',
        lastAt: '2026-11-26T02:00:00Z',
        lastNextAt: '2026-11-28',
      );
      final keys = {
        for (final x in buildGosuSiteReminders([sched, promised], now: wall))
          x.key.split(':').first: x.when,
      };
      expect(keys['measure-eve'], DateTime(2026, 11, 30, 18));
      expect(keys['measure-day'], DateTime(2026, 12, 1, 8, 30));
      expect(keys['install-eve'], DateTime(2026, 12, 4, 18));
      expect(keys['install-day'], DateTime(2026, 12, 5, 8));
      expect(keys['call'], DateTime(2026, 11, 28, 9, 30));
    });

    test('중간 점검: 멈춘 건 있으면 16시(오늘)·10시·16시(내일)', () {
      final stale = s(status: '계약완료', since: '2026-11-20T00:00:00Z');
      final r = buildGosuSiteReminders([stale], now: wall);
      final checks = r.where((x) => x.key.startsWith('check')).toList();
      expect(checks.map((x) => x.when), [
        DateTime(2026, 11, 27, 16),
        DateTime(2026, 11, 28, 10),
        DateTime(2026, 11, 28, 16),
      ]);
      expect(checks.first.gosuId, isNull);
      expect(checks.first.title, contains('멈춘 건 1'));
    });

    test('할 일 없으면 점검 알림 없음', () {
      final fresh = s(status: '접수완료', since: '2026-11-27T00:00:00Z');
      expect(
        buildGosuSiteReminders([fresh], now: wall).where(
          (x) => x.key.startsWith('check'),
        ),
        isEmpty,
      );
    });
  });
}
