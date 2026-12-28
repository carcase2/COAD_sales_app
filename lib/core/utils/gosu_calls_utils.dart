import 'package:coad_customer_calls/core/constants/gosu_appsheet.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';

int gosuCallStageOf(GosuSalesCall row) => row.callStage;

/// 팔로업이 한 번이라도 시작됐는지.
/// 예정일은 접수하면서도 적으므로(1차 팔로업 예정일) 시작 여부로 보지 않는다 (인트라넷과 같음).
bool isGosuFollowUpStarted(GosuSalesCall row) {
  if (gosuCallStageOf(row) >= 1) return true;
  if ((row.followUpContent ?? '').trim().isNotEmpty) return true;
  if (row.callHistory.isNotEmpty) return true;
  if (row.source == 'appsheet') return true;
  return false;
}

bool isGosuOpen(GosuSalesCall row) =>
    gosuProgressOf(row.followUp) == kGosuProgressOpen;

bool isGosuClosed(GosuSalesCall row) =>
    gosuProgressOf(row.followUp) == kGosuProgressClosed;

String gosuProgressOf(String? followUp) =>
    followUp == kGosuProgressClosed ? kGosuProgressClosed : kGosuProgressOpen;

String gosuWorkflowStatusLabel(GosuSalesCall row) {
  if (isGosuClosed(row)) return kGosuProgressClosed;
  if (!isGosuFollowUpStarted(row)) return kGosuStatusReceived;
  return kGosuProgressOpen;
}

/// 1차 이상 팔로업 후 아직 종료 전 — 기존진행중.
bool isGosuActiveFollowUp(GosuSalesCall row) =>
    isGosuOpen(row) && isGosuFollowUpStarted(row);

/// 접수만 되고 1차 팔로업 전 — 목록 필터 '접수'.
bool isGosuAwaitingFirstFollowUp(GosuSalesCall row) =>
    isGosuOpen(row) && !isGosuFollowUpStarted(row);

/// 종료 전 전체 — 홈 카드 '팔로업중'.
bool isGosuFollowUpOpen(GosuSalesCall row) => isGosuOpen(row);

int getNextGosuFollowUpStage(int historyLength, int? currentStage) {
  final stage = currentStage ?? 0;
  if (historyLength > 0) return historyLength + 1;
  return stage > 0 ? stage + 1 : 1;
}

String gosuStageLabel(int stage) {
  if (stage <= 0) return '미팔로업';
  return '$stage차 팔로업';
}

bool isGosuCalendarScheduled(GosuSalesCall row) {
  if ((row.nextScheduledDate ?? '').trim().isEmpty) return false;
  if (isGosuClosed(row)) return false;
  return true;
}

bool isGosuFollowDueInRange(
  GosuSalesCall row, {
  required String fromYmd,
  required String toYmdInclusive,
}) {
  if (!isGosuCalendarScheduled(row)) return false;
  final raw = (row.nextScheduledDate ?? '').trim();
  final ymd = raw.length >= 10 ? raw.substring(0, 10) : raw;
  if (ymd.isEmpty) return false;
  return ymd.compareTo(fromYmd) >= 0 && ymd.compareTo(toYmdInclusive) <= 0;
}

/// 팔로업 예정일이 오늘 기준 어디에 있는지.
enum GosuFollowDue { overdue, today, upcoming, none }

/// 종료 건·예정일 없는 건은 [GosuFollowDue.none].
GosuFollowDue gosuFollowDueOf(GosuSalesCall row, String todayYmd) {
  if (!isGosuCalendarScheduled(row)) return GosuFollowDue.none;
  final c = row.followCalendarDateKey.compareTo(todayYmd);
  if (c < 0) return GosuFollowDue.overdue;
  if (c == 0) return GosuFollowDue.today;
  return GosuFollowDue.upcoming;
}

/// 예정일 - 오늘 (일). 지났으면 음수, 예정일이 없거나 날짜가 아니면 null.
int? gosuFollowDueDiffDays(GosuSalesCall row, String todayYmd) {
  if (!isGosuCalendarScheduled(row)) return null;
  final due = DateTime.tryParse(row.followCalendarDateKey);
  final today = DateTime.tryParse(todayYmd);
  if (due == null || today == null) return null;
  return DateTime.utc(
    due.year,
    due.month,
    due.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
}

/// 목록·달력 배지 문구 — `3일 지남` / `오늘` / `내일` / `D-5`.
String gosuFollowDueLabel(GosuSalesCall row, String todayYmd) {
  if (isGosuClosed(row)) return '';
  final diff = gosuFollowDueDiffDays(row, todayYmd);
  if (diff == null) return '예정일 없음';
  if (diff < 0) return '${-diff}일 지남';
  if (diff == 0) return '오늘';
  if (diff == 1) return '내일';
  return 'D-$diff';
}

/// 예정일 빠른 순(지난 건 → 오늘 → 예정), 예정일 없는 건은 맨 뒤.
int compareGosuFollowDue(GosuSalesCall a, GosuSalesCall b) {
  final ak = isGosuCalendarScheduled(a) ? a.followCalendarDateKey : '';
  final bk = isGosuCalendarScheduled(b) ? b.followCalendarDateKey : '';
  if (ak.isEmpty && bk.isEmpty) return 0;
  if (ak.isEmpty) return 1;
  if (bk.isEmpty) return -1;
  return ak.compareTo(bk);
}

/// [compareGosuFollowDue] 순으로 정렬하되 같은 예정일끼리는 원래 순서를 유지.
List<GosuSalesCall> sortGosuByFollowDue(Iterable<GosuSalesCall> rows) {
  final indexed = rows.indexed.toList()
    ..sort((a, b) {
      final c = compareGosuFollowDue(a.$2, b.$2);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final e in indexed) e.$2];
}

/// 고수 접수 담당자 칩. 인트라넷과 같이 자동문의고수 부서 + 이미 지정된 이름.
List<String> gosuAssigneeChoices({
  required Iterable<String> departmentNames,
  String? assignedTo,
}) {
  final names = <String>{};
  for (final raw in departmentNames) {
    final n = raw.trim();
    if (n.isNotEmpty) names.add(n);
  }
  for (final n in parseGosuAssignees(assignedTo)) {
    names.add(n);
  }
  final list = names.toList()..sort((a, b) => a.compareTo(b));
  return list;
}

/// `홍길동, 김철수` / `홍길동/김철수` 등 여러 담당자 표기.
List<String> parseGosuAssignees(String? value) {
  if (value == null) return const [];
  final seen = <String>{};
  final names = <String>[];
  for (final part in value.split(RegExp(r'[,/·、，]'))) {
    final name = part.trim();
    if (name.isEmpty || seen.contains(name)) continue;
    seen.add(name);
    names.add(name);
  }
  return names;
}

String formatGosuAssignees(Iterable<String> names) =>
    parseGosuAssignees(names.join(', ')).join(', ');

String toggleGosuAssignee(
  String? current,
  String name, {
  bool required = false,
}) {
  final target = name.trim();
  if (target.isEmpty) return (current ?? '').trim();
  final list = parseGosuAssignees(current);
  final next = list.contains(target)
      ? list.where((item) => item != target).toList()
      : [...list, target];
  if (required && next.isEmpty) return formatGosuAssignees(list);
  return formatGosuAssignees(next);
}

String? validateGosuAssignees(String? value) {
  if (parseGosuAssignees(value).isEmpty) {
    return '담당자는 1명 이상 선택해야 합니다.';
  }
  return null;
}

/// 접수 등록 때 1차 팔로업 예정일 확인. 간단 문의(접수와 동시에 종료)는 날짜를 보지 않는다.
String? validateGosuFirstFollowUpDate({
  required String? date,
  required bool closeImmediately,
  required String todayYmd,
}) {
  if (closeImmediately) return null;
  final ymd = (date ?? '').trim();
  if (ymd.isEmpty) return '1차 팔로업 예정일을 입력해주세요.';
  if (ymd.compareTo(todayYmd) < 0) {
    return '1차 팔로업 예정일이 지난 날짜입니다. 오늘 이후로 다시 고르세요.';
  }
  return null;
}

String? validateGosuFollowUpForm({
  required String consultationContent,
  required String nextScheduledDate,
  required String followResult,

  /// 주면 진행중일 때 이보다 앞선 예정일을 막는다 (지난 날짜가 그대로 다시 저장되면 계속 '지연').
  String? todayYmd,
}) {
  if (consultationContent.trim().isEmpty) return '팔로업 내용을 입력하세요.';
  if (followResult == kGosuProgressOpen) {
    final next = nextScheduledDate.trim();
    if (next.isEmpty) return '진행중이면 다음 팔로업 예정일을 입력하세요.';
    if (todayYmd != null && next.compareTo(todayYmd) < 0) {
      return '다음 팔로업 예정일이 지난 날짜입니다. 오늘 이후로 다시 고르세요.';
    }
  }
  return null;
}
