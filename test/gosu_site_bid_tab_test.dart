// 「입찰」 탭 · ⑤입찰 안내 · 입찰실패 재연락 통화 (웹 coad-gosu-followup 과 같은 규칙)
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime u(String iso) => DateTime.parse(iso).toUtc();

GosuSite site({
  String id = 'g1',
  String status = '실측완료',
  String? statusCode = '2001',
  String? admin = '2000',
  String since = '2026-11-20T00:00:00Z',
  String received = '2026-11-10T00:00:00Z',
  String? lastAt,
  String? lastResult,
  String? lastNextAt,
  int followups = 0,
}) => GosuSite(
  gosuId: id,
  receivedAt: u(received),
  workerStatus: status,
  statusSince: u(since),
  statusCode: statusCode,
  adminStatusCode: admin,
  lastFollowupAt: lastAt == null ? null : u(lastAt),
  lastResult: lastResult,
  lastNextActionAt: lastNextAt,
  followupCount: followups,
  customerName: '홍길동',
);

void main() {
  final now = u('2026-11-27T03:00:00Z'); // 11/27 12시 KST
  final bidding = site();
  final quoted = site(statusCode: '3001');
  final bidfail = site(admin: '2009');

  test('저장 글자는 웹과 같다', () {
    expect(gosuStageCallText(GosuStageCallKind.bid, '안내 완료'), '입찰 안내 · 안내 완료');
    expect(
      gosuStageCallText(GosuStageCallKind.rebid, '재입찰 원함'),
      '입찰실패 재연락 · 재입찰 원함',
    );
    expect(kGosuStageCalls[GosuStageCallKind.bid]!.results, [
      '안내 완료',
      '재통화 약속',
      '부재중',
      '문자/카톡 남김',
      '진행 안 함',
    ]);
    expect(kGosuStageCalls[GosuStageCallKind.rebid]!.giveup, '진행 안 함');
  });

  test('입찰진행중·입찰실패에도 기록란이 나온다', () {
    expect(gosuStageFor(bidding)?.key, GosuStageKey.bidding);
    expect(gosuRecordKindFor(bidding, now: now), GosuRecordKind.bid);
    expect(gosuRecordKindFor(bidfail, now: now), GosuRecordKind.rebid);
    expect(gosuRecordKindFor(quoted, now: now), GosuRecordKind.quote);
  });

  test('「입찰」 탭: ⑤·⑥·최근 30일 입찰실패, 「진행」에서는 빠진다', () {
    expect(gosuInBidTab(bidding, now: now), isTrue);
    expect(gosuInBidTab(quoted, now: now), isTrue);
    expect(gosuInBidTab(bidfail, now: now), isTrue);
    final oldFail = site(admin: '2009', since: '2026-10-01T00:00:00Z');
    expect(gosuInBidTab(oldFail, now: now), isFalse);
    for (final x in [bidding, quoted, bidfail]) {
      expect(gosuInProgressTab(x), isFalse);
    }
    final contractWait = site(
      status: '계약대기',
      statusCode: '4001',
      admin: '3000',
    );
    expect(gosuInProgressTab(contractWait), isTrue);
    expect(gosuInBidTab(contractWait, now: now), isFalse);
  });

  test('입찰 안내 통화: 예정일까지는 기다리고, 지나면 멈춘 건', () {
    final waiting = site(
      lastAt: '2026-11-25T01:00:00Z',
      lastResult: '입찰 안내 · 안내 완료',
      lastNextAt: '2026-11-28',
    );
    expect(gosuPipelineStale(waiting, now: now), isNull);
    expect(gosuSubStage(waiting), '입찰 안내: 안내 완료');
    expect(gosuBidNeedsCheck(waiting, now: now), isFalse);

    final over = site(
      lastAt: '2026-11-21T01:00:00Z',
      lastResult: '입찰 안내 · 재통화 약속',
      lastNextAt: '2026-11-26',
    );
    expect(gosuPipelineStale(over, now: now), contains('입찰 안내 · 확인 통화 예정일'));
    expect(gosuBidNeedsCheck(over, now: now), isTrue);

    final today = site(
      lastAt: '2026-11-25T01:00:00Z',
      lastResult: '입찰 안내 · 부재중',
      lastNextAt: '2026-11-27',
    );
    expect(gosuPipelineStale(today, now: now), isNull);
    expect(gosuBidNeedsCheck(today, now: now), isTrue);

    // 기록이 없으면 지금처럼 날수 기준
    expect(gosuPipelineStale(bidding, now: now), '입찰 7일째 · 견적이 안 들어옴');
  });

  test('입찰실패: 재연락을 남기면 「기록 없음」 경고가 사라진다', () {
    final fresh = site(admin: '2009', received: '2026-11-15T00:00:00Z');
    expect(gosuPipelineStale(fresh, now: now), contains('기록 없음'));
    final called = site(
      admin: '2009',
      received: '2026-11-15T00:00:00Z',
      lastAt: '2026-11-26T01:00:00Z',
      lastResult: '입찰실패 재연락 · 재입찰 원함',
      lastNextAt: '2026-11-30',
      followups: 1,
    );
    expect(gosuPipelineStale(called, now: now), isNull);
    expect(gosuSubStage(called), '입찰실패 재연락: 재입찰 원함');
    final giveup = site(
      admin: '2009',
      lastAt: '2026-11-26T01:00:00Z',
      lastResult: '입찰실패 재연락 · 진행 안 함',
      followups: 1,
    );
    expect(gosuPipelineStale(giveup, now: now), contains('접수취소 처리 필요'));
  });

  test('「입찰」 탭 정렬: 예정일 된 건 먼저, 그다음 오래 머문 건', () {
    final dueLater = site(
      id: 'a',
      lastAt: '2026-11-21T01:00:00Z',
      lastResult: '입찰 안내 · 재통화 약속',
      lastNextAt: '2026-11-27',
    );
    final dueEarlier = site(
      id: 'b',
      lastAt: '2026-11-21T01:00:00Z',
      lastResult: '입찰 안내 · 재통화 약속',
      lastNextAt: '2026-11-25',
    );
    final old = site(id: 'c', since: '2026-11-01T00:00:00Z');
    final young = site(id: 'd', since: '2026-11-25T00:00:00Z');
    final rows = [young, dueLater, old, dueEarlier]
      ..sort((a, b) => gosuCompareBidRows(a, b, now: now));
    expect(rows.map((r) => r.gosuId), ['b', 'a', 'c', 'd']);
    expect(gosuBidAgeNote(old, now: now), '입찰 26일째');
    expect(gosuBidAgeNote(quoted, now: now), '견적 도착 7일째');
  });
}
