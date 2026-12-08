import 'package:coad_customer_calls/features/gosu_sites/gosu_site_schedule.dart';
import 'package:coad_customer_calls/features/home/gosu_today_desk.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:flutter_test/flutter_test.dart';

GosuSite _site(
  String id,
  String status, {
  DateTime? onsite,
  DateTime? measured,
  DateTime? installed,
  String? tentative,
  String? nextAt,
  String? nextAction,
  DateTime? followupAt,
}) => GosuSite(
  gosuId: id,
  receivedAt: DateTime.utc(2026, 12, 1),
  workerStatus: status,
  onsiteAt: onsite,
  measuredAt: measured,
  installedAt: installed,
  lastTentativeInstallAt: tentative,
  lastNextActionAt: nextAt,
  lastNextAction: nextAction,
  lastFollowupAt: followupAt,
);

List<GosuSiteEvent> _build({
  List<GosuSite> visits = const [],
  List<GosuSite> receiving = const [],
  List<GosuSite> measures = const [],
  List<GosuSite> installs = const [],
  List<GosuSite> tentatives = const [],
  List<GosuSite> nextCalls = const [],
}) => buildGosuSiteEvents(
  visits: visits,
  receiving: receiving,
  measures: measures,
  installs: installs,
  tentatives: tentatives,
  nextCalls: nextCalls,
  fromYmd: '2026-12-01',
  toYmdInclusive: '2026-12-31',
);

void main() {
  test('방문: 접수중 고수 방문일·취소 건은 빼고, 한국 날짜·시간으로', () {
    final ev = _build(
      visits: [
        // 2026-12-08 14:00 KST
        _site('a', '접수완료', onsite: DateTime.utc(2026, 12, 8, 5)),
        _site('b', '접수중', onsite: DateTime.utc(2026, 12, 8, 5)),
        _site('c', '취소', onsite: DateTime.utc(2026, 12, 8, 5)),
      ],
    );
    expect(ev, hasLength(1));
    expect(ev.single.site.gosuId, 'a');
    expect(ev.single.kind, GosuSiteEventKind.visit);
    expect(ev.single.ymd, '2026-12-08');
    expect(ev.single.time, '14:00');
  });

  test('앱에만 적은 방문 확정일(접수중)도 방문으로', () {
    final ev = _build(
      receiving: [
        _site(
          'p',
          '접수중',
          nextAction: '방문 예정 12/9(수) 10:00',
          followupAt: DateTime.utc(2026, 12, 7),
        ),
      ],
    );
    expect(ev.single.kind, GosuSiteEventKind.visit);
    expect(ev.single.ymd, '2026-12-09');
    expect(ev.single.time, '10:00');
  });

  test('설치·실측은 계약 이후 단계만, 설치일 없으면 임시 시공일', () {
    final ev = _build(
      installs: [
        _site('i1', '계약완료', installed: DateTime.utc(2026, 12, 10)),
        _site('i2', '실측완료', installed: DateTime.utc(2026, 12, 10)),
      ],
      measures: [_site('m1', '잔금결제대기', measured: DateTime.utc(2026, 12, 11))],
      tentatives: [
        _site('t1', '계약완료', tentative: '2026-12-12'),
        _site(
          't2',
          '계약완료',
          tentative: '2026-12-12',
          installed: DateTime.utc(2026, 12, 20),
        ),
      ],
    );
    expect(ev.map((e) => '${e.kind.name}:${e.site.gosuId}').toList(), [
      'install:i1',
      'measure:m1',
      'tentative:t1',
    ]);
  });

  test('통화: 설치완료는 빼고, 기간 밖은 뺀다', () {
    final ev = _build(
      nextCalls: [
        _site('c1', '접수중', nextAt: '2026-12-08'),
        _site('c2', '설치완료', nextAt: '2026-12-08'),
        _site('c3', '접수중', nextAt: '2027-01-05'),
      ],
    );
    expect(ev.map((e) => e.site.gosuId), ['c1']);
  });

  test('통화: 접수중에 적은 예정일은 다음 단계로 넘어가면 뺀다', () {
    // 한스바이브·배정운 건: 접수중에 「2차 통화 12/3」을 적고 계약까지 끝났는데
    // 홈 오늘 조치에 「지난 통화」로 계속 남았다.
    final ev = _build(
      nextCalls: [
        _site('still', '접수중', nextAt: '2026-12-03'),
        _site('accepted', '접수완료', nextAt: '2026-12-03'),
        _site('contracted', '계약완료', nextAt: '2026-12-03'),
        _site('balance', '잔금결제대기', nextAt: '2026-12-03'),
      ],
    );
    expect(ev.map((e) => e.site.gosuId), ['still']);
  });

  test('오늘 조치: 오늘 일정 전부 + 지난 통화만', () {
    final ev = _build(
      visits: [
        _site('v-old', '접수완료', onsite: DateTime.utc(2026, 12, 3, 5)),
        _site('v-today', '접수완료', onsite: DateTime.utc(2026, 12, 7, 5)),
      ],
      nextCalls: [
        _site('c-old', '접수중', nextAt: '2026-12-03'),
        _site('c-today', '접수중', nextAt: '2026-12-07'),
      ],
    );
    final today = gosuTodaySiteEvents(ev, '2026-12-07');
    expect(today.map((e) => e.site.gosuId).toSet(), {
      'v-today',
      'c-today',
      'c-old',
    });
  });
}
