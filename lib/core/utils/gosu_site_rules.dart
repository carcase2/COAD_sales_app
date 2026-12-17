// 고수 홈페이지 문의(gosu_sites) 규칙. coad-gosu-followup `lib/stages.ts`·`lib/region.ts` 와 같게 유지한다.
//
// 흐름: 접수중 → (고수에 방문날짜 입력) 접수완료 / 통화 후 취소 → 접수취소(고수 값 "취소")
// 앱은 접수중 건의 1차·2차… 통화 기록과 접수취소 사유만 남긴다. 고수 사이트에는 쓰지 않는다.

import 'package:coad_customer_calls/models/gosu_site.dart';

const String kGosuSiteReceiving = '접수중';
const String kGosuSiteAccepted = '접수완료';
const String kGosuSiteCanceled = '취소';
const String kGosuSiteCancelStage = '접수취소';

const List<String> kGosuSiteCallResults = [
  '방문일 확정',
  '재통화 약속',
  '취소',
  '부재중',
  '문자/카톡 남김',
];
const Set<String> kGosuSiteConnectedResults = {'방문일 확정', '재통화 약속', '취소'};
const String kGosuSiteVisitConfirmed = '방문일 확정';
const String kGosuSiteCallCancel = '취소';
const String kGosuSiteVisitPrefix = '방문 예정 ';

const List<String> kGosuSiteCancelReasons = [
  '가격 부담',
  '타사 계약/비교',
  '단순 문의·정보 수집',
  '연락 두절',
  '일정 안 맞음',
  '설치 불가 현장',
  '고객 사정(보류)',
  '중복 접수',
  '기타',
];

/// 고수 작업자 화면의 이 문의 (로그인돼 있으면 바로 열린다)
String gosuSiteWorkerUrl(String? estimateId) => estimateId == null
    ? 'https://www.coadmaster.com/login?type=worker'
    : 'https://www.coadmaster.com/mypage/onsite-estimates/$estimateId';

String gosuSiteStatusLabel(String s) =>
    s == kGosuSiteCanceled ? '접수취소' : (s.isEmpty ? '-' : s);

/// 팔로업 result 예: "2차 통화 · 부재중"
String gosuSiteCallResultText(int round, String r) => '$round차 통화 · $r';

class GosuSiteCall {
  const GosuSiteCall(this.round, this.outcome, this.connected);
  final int round;
  final String outcome;
  final bool connected;
}

const Map<String, String> _legacy = {
  '연결·방문일 확정': '방문일 확정',
  '연결·재통화 약속': '재통화 약속',
  '연결·고객 검토중': '재통화 약속',
  '연결·취소 의사': '취소',
};

final RegExp _callRe = RegExp(r'^(\d+)차 통화 · (.+)$');

GosuSiteCall? parseGosuSiteCall(String result) {
  final m = _callRe.firstMatch(result);
  if (m == null) return null;
  final raw = m.group(2)!;
  final outcome = _legacy[raw] ?? raw;
  return GosuSiteCall(
    int.parse(m.group(1)!),
    outcome,
    kGosuSiteConnectedResults.contains(outcome) || raw.startsWith('연결'),
  );
}

/// 다음에 기록할 통화 차수 (1부터)
int nextGosuSiteRound(Iterable<GosuSiteFollowup> followups) {
  var max = 0;
  for (final f in followups) {
    final c = parseGosuSiteCall(f.result);
    if (c != null && c.round > max) max = c.round;
  }
  return max + 1;
}

const Duration _h24 = Duration(hours: 24);

// ---- 한국 날짜 ('YYYY-MM-DD') ----

/// 한국 날짜 'YYYY-MM-DD'
String gosuKstDay(DateTime t) {
  final k = t.toUtc().add(const Duration(hours: 9));
  return '${k.year.toString().padLeft(4, '0')}-${k.month.toString().padLeft(2, '0')}-${k.day.toString().padLeft(2, '0')}';
}

DateTime _dayUtc(String day) => DateTime.parse('${day}T00:00:00Z');

String gosuAddDays(String day, int n) => gosuKstDay(
  _dayUtc(day).add(Duration(days: n)).subtract(const Duration(hours: 9)),
);

const String _wd = '일월화수목금토';

/// "11/28(금)" 또는 "11/28(금) 14:00"
String gosuDayLabel(String day, [String? time]) {
  final d = _dayUtc(day);
  final w = _wd[d.weekday % 7];
  return '${d.month}/${d.day}($w)${time != null ? ' $time' : ''}';
}

/// 'YYYY-MM-DD' → 'm/d'
String gosuMdDay(String day) =>
    '${int.parse(day.substring(5, 7))}/${int.parse(day.substring(8, 10))}';

/// 시각 → 한국 기준 'm/d'
String gosuMd(DateTime t) => gosuMdDay(gosuKstDay(t));

// ---- 방문 예정 (앱 기록) · 고수 방문일 비교 ----

class GosuVisitPlan {
  const GosuVisitPlan(this.day, this.time);
  final String day;
  final String? time;
}

final RegExp _visitPlanRe = RegExp(
  r'^(\d{1,2})/(\d{1,2})\([^)]*\)(?:\s+(\d{2}:\d{2}))?',
);

/// 앱 기록 '방문 예정 11/28(금) 14:00' → 날짜·시간. [writtenAt](기록 시각)으로 연도를 정한다.
GosuVisitPlan? parseGosuVisitPlan(String? text, DateTime? writtenAt) {
  if (text == null || !text.startsWith(kGosuSiteVisitPrefix)) return null;
  final m = _visitPlanRe.firstMatch(
    text.substring(kGosuSiteVisitPrefix.length),
  );
  if (m == null) return null;
  final base = gosuKstDay(writtenAt ?? DateTime.now());
  var y = int.parse(base.substring(0, 4));
  final month = int.parse(m.group(1)!);
  if (month < int.parse(base.substring(5, 7)) - 6) y++; // 12월에 적은 1월 방문
  return GosuVisitPlan(
    '$y-${m.group(1)!.padLeft(2, '0')}-${m.group(2)!.padLeft(2, '0')}',
    m.group(3),
  );
}

class GosuVisitMismatch {
  const GosuVisitMismatch(this.app, this.gosu);
  final String app;
  final String gosu;
}

/// 앱에 적은 방문일과 고수에 등록된 방문일(onsite_at)의 날짜가 다르면 둘을 돌려준다.
/// 고수에 방문일이 들어간 건(접수완료 이후)만 비교한다. 접수중의 onsite_at 은 고객 희망일일 수 있어서 뺀다.
/// [nextAction]·[writtenAt] 은 '방문 예정 …' 을 적은 마지막 기록 (없으면 보드의 마지막 기록).
GosuVisitMismatch? gosuVisitMismatch(
  GosuSite s, {
  String? nextAction,
  DateTime? writtenAt,
}) {
  final onsite = s.onsiteAt;
  if (onsite == null ||
      s.workerStatus == kGosuSiteReceiving ||
      s.workerStatus == kGosuSiteCanceled) {
    return null;
  }
  final plan = parseGosuVisitPlan(
    nextAction ?? s.lastNextAction,
    writtenAt ?? s.lastFollowupAt,
  );
  if (plan == null) return null;
  final gDay = gosuKstDay(onsite);
  if (plan.day == gDay) return null;
  final k = onsite.toUtc().add(const Duration(hours: 9));
  final gTime =
      '${k.hour.toString().padLeft(2, '0')}:${k.minute.toString().padLeft(2, '0')}';
  return GosuVisitMismatch(
    gosuDayLabel(plan.day, plan.time),
    gosuDayLabel(gDay, gTime == '00:00' ? null : gTime),
  );
}

// ---- 방문 결과 (고수 접수완료·체크시트 미제출 건, 방문일 당일부터) ----

const String kGosuVisitStage = '방문결과'; // 팔로업 기록의 stage 값
const String kGosuVisitDone = '방문함';
const String kGosuVisitRescheduled = '일정 변경';
const String kGosuVisitCustomerCancel = '고객 취소';
const String kGosuVisitMissed = '못 감';
const List<String> kGosuVisitResults = [
  kGosuVisitDone,
  kGosuVisitRescheduled,
  kGosuVisitCustomerCancel,
  kGosuVisitMissed,
];

/// 메모가 꼭 필요한 방문 결과
const Set<String> kGosuVisitNeedsReason = {
  kGosuVisitCustomerCancel,
  kGosuVisitMissed,
};

/// 팔로업 result 예: "방문 결과 · 방문함"
String gosuVisitResultText(String r) => '방문 결과 · $r';

final RegExp _visitResultRe = RegExp(r'^방문 결과 · (.+)$');

/// 고수 방문일 당일 이후에 기록한 방문 결과만 그 방문의 결과로 본다 (방문일이 바뀌면 다시 묻는다).
String? gosuVisitResultFor(GosuSite s) {
  final m = _visitResultRe.firstMatch(s.lastResult ?? '');
  final at = s.lastFollowupAt;
  if (m == null || at == null || s.onsiteAt == null) return null;
  return gosuKstDay(at).compareTo(gosuKstDay(s.onsiteAt!)) >= 0
      ? m.group(1)
      : null;
}

/// 방문 결과를 적을 때가 됐나: 고수에 방문일이 있고(접수완료·체크시트 미제출) 그날이 오늘이거나 지났으면.
bool gosuVisitResultDue(GosuSite s, {DateTime? now}) =>
    (s.workerStatus == kGosuSiteAccepted ||
        s.workerStatus == kGosuSiteChecksheet) &&
    s.onsiteAt != null &&
    gosuKstDay(s.onsiteAt!).compareTo(gosuKstDay(now ?? DateTime.now())) <= 0;

const String kGosuSiteChecksheet = '체크시트 미제출';

// ---- ⑤입찰진행중 · 입찰실패 · ⑥견적 도착 · ⑦계약금대기 확인 통화 ----

enum GosuStageCallKind { quote, deposit, bid, rebid }

class GosuStageCall {
  const GosuStageCall({
    required this.stage,
    required this.results,
    required this.connected,
    required this.giveup,
    required this.placeholder,
  });

  /// 팔로업 기록의 stage 값 (result 앞에도 붙는다)
  final String stage;
  final List<String> results;
  final Set<String> connected;

  /// 진행 안 함·계약 포기 — 고수에서 접수취소하면 끝이라 다음 통화 예정일이 필요 없다
  final String giveup;
  final String placeholder;
}

const Map<GosuStageCallKind, GosuStageCall> kGosuStageCalls = {
  GosuStageCallKind.quote: GosuStageCall(
    stage: '견적 확인',
    results: ['검토 중', '재통화 약속', '부재중', '문자/카톡 남김', '진행 안 함'],
    connected: {'검토 중', '재통화 약속', '진행 안 함'},
    giveup: '진행 안 함',
    placeholder:
        '예: 두 업체 견적 비교 중, 주말에 결정 / 가격 조정 원함 / 2번 걸었는데 안 받음 / 이번엔 안 하기로 함',
  ),
  GosuStageCallKind.deposit: GosuStageCall(
    stage: '계약금 확인',
    results: ['입금 약속', '재통화 약속', '부재중', '문자/카톡 남김', '계약 포기'],
    connected: {'입금 약속', '재통화 약속', '계약 포기'},
    giveup: '계약 포기',
    placeholder:
        '예: 금요일에 계약금 넣겠다고 함 / 가족과 상의 후 연락 준다고 함 / 2번 걸었는데 안 받음 / 다른 업체로 하기로 함',
  ),
  // 웹 coad-gosu-followup 과 같은 글자로 저장한다 (stage · result).
  GosuStageCallKind.bid: GosuStageCall(
    stage: '입찰 안내',
    results: ['안내 완료', '재통화 약속', '부재중', '문자/카톡 남김', '진행 안 함'],
    connected: {'안내 완료', '재통화 약속', '진행 안 함'},
    giveup: '진행 안 함',
    placeholder:
        '예: 업체 견적 들어오는 중이라고 안내함 / 견적 오면 다시 연락 달라고 함 / 2번 걸었는데 안 받음 / 이번엔 안 하기로 함',
  ),
  GosuStageCallKind.rebid: GosuStageCall(
    stage: '입찰실패 재연락',
    results: ['재입찰 원함', '재통화 약속', '부재중', '문자/카톡 남김', '진행 안 함'],
    connected: {'재입찰 원함', '재통화 약속', '진행 안 함'},
    giveup: '진행 안 함',
    placeholder:
        '예: 견적이 없어 다시 올려 달라고 함 / 가격 때문에 미선택, 재견적 원함 / 2번 걸었는데 안 받음 / 다른 곳에서 하기로 함',
  ),
};

/// 팔로업 result 예: "계약금 확인 · 입금 약속"
String gosuStageCallText(GosuStageCallKind k, String r) =>
    '${kGosuStageCalls[k]!.stage} · $r';

String? parseGosuStageCall(GosuStageCallKind k, String? result) {
  final pre = '${kGosuStageCalls[k]!.stage} · ';
  return result != null && result.startsWith(pre)
      ? result.substring(pre.length)
      : null;
}

/// 접수중 건이 늦어진 이유. 없으면 null.
String? gosuSiteStaleReason(GosuSite s, {DateTime? now}) {
  if (s.workerStatus != kGosuSiteReceiving) return null;
  final t = (now ?? DateTime.now()).toUtc();
  final last = s.lastFollowupAt;
  if (last == null) {
    return t.difference(s.receivedAt) > _h24
        ? '접수 후 24시간 넘게 1차 통화 기록 없음'
        : null;
  }
  final call = s.lastResult == null ? null : parseGosuSiteCall(s.lastResult!);
  final since = t.difference(last);

  // 방문일 확정인데 방문이 오늘·내일(또는 지남)이면 하루를 기다리지 않고 바로 지연
  if (call?.outcome == kGosuSiteVisitConfirmed) {
    final plan = parseGosuVisitPlan(s.lastNextAction, last);
    final today = gosuKstDay(t);
    if (plan != null && plan.day.compareTo(gosuAddDays(today, 1)) <= 0) {
      final c = plan.day.compareTo(today);
      final when = c < 0
          ? '방문일 지남'
          : c == 0
          ? '오늘 방문'
          : '내일 방문';
      return '🚨 $when(${gosuDayLabel(plan.day, plan.time)})인데 고수에 방문일 미등록';
    }
  }

  if (call?.outcome == kGosuSiteVisitConfirmed && since > _h24) {
    return '방문일 확정했는데 고수에 주소·방문일 미등록(접수중 그대로)';
  }
  if (call?.outcome == kGosuSiteCallCancel && since > _h24) {
    return '통화에서 취소 — 고수에서 접수취소 처리 필요';
  }
  final next = s.lastNextActionAt;
  if (next != null && next.length >= 10) {
    // 예정일 한국시간 23:59:59 를 넘기면 지연
    final due = DateTime.parse('${next.substring(0, 10)}T23:59:59+09:00');
    if (t.isAfter(due)) {
      return '${call != null ? '${call.round + 1}차 ' : ''}통화 예정일(${next.substring(0, 10)}) 지남';
    }
    return null;
  }
  if (call != null && !call.connected) {
    return since > _h24
        ? '${call.round}차 통화 ${call.outcome} 후 24시간 넘게 재통화 없음'
        : null;
  }
  if (call?.outcome == kGosuSiteCallCancel ||
      call?.outcome == kGosuSiteVisitConfirmed) {
    return null;
  }
  return since > const Duration(hours: 72) ? '3일간 통화 기록 없음' : null;
}

const Map<String, String> _sido = {
  '서울특별시': '서울',
  '부산광역시': '부산',
  '대구광역시': '대구',
  '인천광역시': '인천',
  '광주광역시': '광주',
  '대전광역시': '대전',
  '울산광역시': '울산',
  '세종특별자치시': '세종',
  '경기도': '경기',
  '강원도': '강원',
  '강원특별자치도': '강원',
  '충청북도': '충북',
  '충청남도': '충남',
  '전라북도': '전북',
  '전북특별자치도': '전북',
  '전라남도': '전남',
  '경상북도': '경북',
  '경상남도': '경남',
  '제주도': '제주',
  '제주특별자치도': '제주',
};

/// 목록 표시용 지역 (예: "경기 수원시"). 고수 area 가 대부분 비어 있어 주소 앞부분으로 구한다.
String gosuSiteRegion(GosuSite s) {
  final parts = (s.area ?? s.address ?? '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((e) => e.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '-';
  return [
    _sido[parts[0]] ?? parts[0],
    if (parts.length > 1) parts[1],
  ].join(' ');
}

/// 대응 기준 묶음. 접수중 = 아직 통화로 방문일을 못 잡음(대응 필요),
/// 접수완료 = 고수에 방문일 입력 이후 단계 전부(체크시트·견적·계약 포함), 취소 = 접수취소.
enum GosuSiteBucket { receiving, accepted, canceled }

GosuSiteBucket gosuSiteBucket(GosuSite s) => switch (s.workerStatus) {
  kGosuSiteReceiving => GosuSiteBucket.receiving,
  kGosuSiteCanceled => GosuSiteBucket.canceled,
  _ => GosuSiteBucket.accepted,
};

String gosuSiteBucketLabel(GosuSiteBucket b) => switch (b) {
  GosuSiteBucket.receiving => '접수중',
  GosuSiteBucket.accepted => '접수완료',
  GosuSiteBucket.canceled => '접수취소',
};

/// 접수중 → 접수완료 → 취소 순, 같은 묶음은 최근 접수가 위.
List<GosuSite> sortGosuSitesForResponse(Iterable<GosuSite> sites) {
  final list = sites.toList();
  list.sort((a, b) {
    final c = gosuSiteBucket(a).index.compareTo(gosuSiteBucket(b).index);
    return c != 0 ? c : b.receivedAt.compareTo(a.receivedAt);
  });
  return list;
}
