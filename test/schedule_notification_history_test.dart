import 'package:coad_customer_calls/core/utils/schedule_branch.dart';
import 'package:coad_customer_calls/features/general_schedule/schedule_notification_history.dart';
import 'package:coad_customer_calls/models/general_schedule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ko_KR'));

  ScheduleNotificationLogEntry entry(String id, String createdAtUtc) =>
      ScheduleNotificationLogEntry.fromJson({
        'id': id,
        'action': 'created',
        'title': '[본사일반] 일정 등록 · $id',
        'site': id,
        'created_at': createdAtUtc,
      });

  test('서버 행을 읽어 서울 날짜·시각으로 보여준다', () {
    final e = ScheduleNotificationLogEntry.fromJson({
      'id': 'a1',
      'action': 'updated',
      'title': '[본사일반] 일정 수정 · 항만창고',
      'site': ' 항만창고 ',
      'body': '현장: 항만창고\n입력: 김영업 · 12/9',
      'actor_name': '김영업',
      'start_date': '2026-12-10',
      'end_date': '',
      'created_at': '2026-12-08T16:05:00+00:00',
    });
    expect(e.site, '항만창고');
    expect(e.endYmd, isNull);
    // UTC 12/8 16:05 → 서울 12/9 01:05
    expect(e.seoulYmd, '2026-12-09');
    expect(e.seoulTime, '01:05');
    expect(scheduleNotificationActionLabel(e.action), '수정');
  });

  test('등록·수정·삭제 외 동작은 「알림」', () {
    expect(scheduleNotificationActionLabel('created'), '등록');
    expect(scheduleNotificationActionLabel('deleted'), '삭제');
    expect(scheduleNotificationActionLabel('moved'), '알림');
  });

  test('최근 순 목록을 서울 날짜별로 묶는다', () {
    final groups = groupScheduleNotificationsByDay([
      entry('c', '2026-12-09T03:00:00Z'),
      entry('b', '2026-12-08T20:00:00Z'), // 서울 12/9 05:00
      entry('a', '2026-12-08T01:00:00Z'),
    ]);
    expect(groups.map((g) => g.$1).toList(), ['2026-12-09', '2026-12-08']);
    expect(groups.first.$2.map((e) => e.id).toList(), ['c', 'b']);
  });

  test('날짜 머리말은 오늘·어제·그 외 날짜', () {
    const today = '2026-12-09';
    expect(scheduleNotificationDayLabel(today, todayYmd: today), '오늘');
    expect(scheduleNotificationDayLabel('2026-12-08', todayYmd: today), '어제');
    expect(
      scheduleNotificationDayLabel('2026-12-07', todayYmd: today),
      '12월 7일 (월)',
    );
  });

  test('지사별 기록 키', () {
    expect(ScheduleBranch.headOffice.notificationLogBranch, 'general');
    expect(ScheduleBranch.daegu.notificationLogBranch, 'daegu');
  });

  test('수정 전·후에서 바뀐 항목만 「전 → 후」로 남긴다', () {
    const before = GeneralScheduleRecord(
      id: 's1',
      site: '항만창고',
      start: '2026-12-09',
      endDate: '2026-12-09',
      doorTypes: ['OH'],
      models: [ScheduleModelEntry(name: 'C-100', quantity: 1)],
      slots: [(date: '2026-12-09', slot: 1)],
    );
    const after = GeneralScheduleRecord(
      id: 's1',
      site: '항만창고',
      start: '2026-12-10',
      endDate: '2026-12-11',
      doorTypes: ['OH'],
      models: [ScheduleModelEntry(name: 'C-100', quantity: 2)],
      slots: [(date: '2026-12-10', slot: 1), (date: '2026-12-11', slot: 1)],
    );
    expect(describeScheduleChanges(before, after), [
      '기간: 12월 9일 (수) → 12월 10일 - 12월 11일',
      '모델: C-100 → C-100 ×2',
      '투입 칸: 1칸 → 2칸',
    ]);
    expect(describeScheduleChanges(before, before), isEmpty);
  });

  test('외주 전환은 시공 항목으로, 칸 수는 비교하지 않는다', () {
    const before = GeneralScheduleRecord(
      id: 's1',
      site: 'A',
      start: '2026-12-09',
      endDate: '2026-12-09',
      slots: [(date: '2026-12-09', slot: 1)],
    );
    const after = GeneralScheduleRecord(
      id: 's1',
      site: 'B',
      start: '2026-12-09',
      endDate: '2026-12-09',
      outsourced: true,
      outsourceTeam: '한빛',
      outsourceCost: 350000,
    );
    expect(describeScheduleChanges(before, after), [
      '현장: A → B',
      '시공: 자체 시공 → 외주 한빛 350,000원',
    ]);
  });

  test('서버 기록의 변경 항목을 읽는다', () {
    final e = ScheduleNotificationLogEntry.fromJson({
      'id': 'x',
      'action': 'updated',
      'title': 't',
      'changes': ['현장: A → B', '', null],
      'created_at': '2026-12-09T00:00:00Z',
    });
    expect(e.changes, ['현장: A → B']);
  });
}
