import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/models/general_schedule.dart';

/// 본사일반·대구지사 일정의 외주시공 (COAD_home `scheduleOutsource.ts` 와 같은 규칙).
/// 외주 일정은 팀 칸(slot)을 차지하지 않는다: slot 행 없이 start~end_date 로만 따로 보인다.

/// DB 에 넣을 외주 컬럼 (외주가 아니면 업체·비용을 비운다)
Map<String, dynamic> outsourceColumns({
  required bool outsourced,
  String team = '',
  int? cost,
}) {
  final t = team.trim();
  return {
    'outsourced': outsourced,
    'outsource_team': outsourced
        ? (t.length > 60 ? t.substring(0, 60) : t)
        : '',
    'outsource_cost': outsourced && cost != null && cost > 0 ? cost : null,
  };
}

/// 'YYYY-MM-DD' 기간의 날짜들 (최대 120일, 종료일이 앞서면 시작일 하루)
List<String> outsourceDatesBetween(String start, String end) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(start)) return const [];
  final s = start.substring(0, 10);
  final e = RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(end)
      ? end.substring(0, 10)
      : s;
  final out = <String>[];
  var cur = s;
  while (cur.compareTo(e) <= 0 && out.length < 120) {
    out.add(cur);
    cur = addDaysToYmd(cur, 1);
  }
  return out.isEmpty ? [s] : out;
}

/// 외주 일정을 날짜별로 모은다 (같은 날은 현장 이름 순)
Map<String, List<GeneralScheduleRecord>> buildOutsourcedByDate(
  List<GeneralScheduleRecord> rows,
) {
  final map = <String, List<GeneralScheduleRecord>>{};
  for (final r in rows) {
    if (!r.outsourced) continue;
    for (final d in outsourceDatesBetween(r.start, r.endDate)) {
      (map[d] ??= []).add(r);
    }
  }
  for (final list in map.values) {
    list.sort((a, b) => a.site.compareTo(b.site));
  }
  return map;
}
