import 'package:coad_customer_calls/features/general_schedule/general_schedule_outsource.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_slot_logic.dart';
import 'package:coad_customer_calls/models/general_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

GeneralScheduleRecord rec(Map<String, dynamic> j) =>
    GeneralScheduleRecord.fromJson(j);

void main() {
  test('외주가 아니면 업체·비용을 비운다', () {
    expect(outsourceColumns(outsourced: false, team: '대선1', cost: 100), {
      'outsourced': false,
      'outsource_team': '',
      'outsource_cost': null,
    });
    expect(outsourceColumns(outsourced: true, team: ' 대선1 ', cost: 0), {
      'outsourced': true,
      'outsource_team': '대선1',
      'outsource_cost': null,
    });
  });

  test('기간의 날짜 (월 넘김, 종료일이 앞서면 하루)', () {
    expect(outsourceDatesBetween('2026-11-30', '2026-12-02'), [
      '2026-11-30',
      '2026-12-01',
      '2026-12-02',
    ]);
    expect(outsourceDatesBetween('2026-12-04', '2026-12-01'), ['2026-12-04']);
  });

  test('외주 일정은 팀 칸에 들어가지 않고 날짜별로 따로 모인다', () {
    final rows = [
      rec({
        'id': 'a',
        'site': '본사현장',
        'start': '2026-12-04',
        'end_date': '2026-12-04',
        'slots': [
          {'date': '2026-12-04', 'slot': 0},
        ],
      }),
      rec({
        'id': 'b',
        'site': '외주현장',
        'start': '2026-12-04',
        'end_date': '2026-12-05',
        'outsourced': true,
        'outsource_team': '대선1',
        'outsource_cost': 1500000,
      }),
    ];
    final grid = buildGeneralScheduleGrid(rows);
    expect(occupiedSlotCount(grid, '2026-12-04'), 1);
    final out = buildOutsourcedByDate(rows);
    expect(out.keys.toList()..sort(), ['2026-12-04', '2026-12-05']);
    expect(out['2026-12-05']!.single.outsourceLabel, '외주·대선1');
    expect(out['2026-12-05']!.single.outsourceCost, 1500000);
  });
}
