import 'package:coad_customer_calls/core/constants/gosu_appsheet.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/gosu_permissions.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:flutter_test/flutter_test.dart';

GosuSalesCall _call({
  String followUp = kGosuProgressOpen,
  int callStage = 0,
  String followUpContent = '',
  String? nextScheduledDate,
  String source = 'app',
  List<GosuCallHistory> history = const [],
}) {
  return GosuSalesCall(
    id: '1',
    followUp: followUp,
    callStage: callStage,
    followUpContent: followUpContent,
    nextScheduledDate: nextScheduledDate,
    source: source,
    callHistory: history,
  );
}

AppUser _user({
  String role = 'user',
  String? groupName,
  List<String> permissions = const [],
}) => AppUser(
  id: '1',
  name: '테스트',
  role: role,
  permissions: permissions,
  groupName: groupName,
);

void main() {
  test('접수만 된 건도 종료 전이면 팔로업중', () {
    final row = _call();
    expect(isGosuFollowUpOpen(row), isTrue);
    expect(isGosuAwaitingFirstFollowUp(row), isTrue);
    expect(isGosuActiveFollowUp(row), isFalse);
    expect(gosuWorkflowStatusLabel(row), kGosuStatusReceived);
  });

  test('1차 이후 미종료도 팔로업중(종료 전)이다', () {
    final row = _call(callStage: 1);
    expect(isGosuFollowUpOpen(row), isTrue);
    expect(isGosuActiveFollowUp(row), isTrue);
  });

  test('1차 이후 미종료는 기존진행중', () {
    final row = _call(callStage: 1);
    expect(isGosuActiveFollowUp(row), isTrue);
    expect(isGosuAwaitingFirstFollowUp(row), isFalse);
    expect(gosuWorkflowStatusLabel(row), kGosuProgressOpen);
  });

  test('AppSheet 이관·팔로업 내용만 있어도 기존진행중', () {
    expect(isGosuActiveFollowUp(_call(source: 'appsheet')), isTrue);
    expect(isGosuAwaitingFirstFollowUp(_call(source: 'appsheet')), isFalse);
    expect(isGosuActiveFollowUp(_call(followUpContent: '안내함')), isTrue);
  });

  test('접수하면서 1차 예정일을 적어도 접수 상태이고 달력에 보인다', () {
    final row = _call(nextScheduledDate: '2026-12-29');
    expect(isGosuAwaitingFirstFollowUp(row), isTrue);
    expect(isGosuActiveFollowUp(row), isFalse);
    expect(gosuWorkflowStatusLabel(row), kGosuStatusReceived);
    expect(isGosuCalendarScheduled(row), isTrue);
  });

  test('1차 예정일은 필수, 간단 문의는 비워도 된다', () {
    String? check(String? date, {bool close = false}) =>
        validateGosuFirstFollowUpDate(
          date: date,
          closeImmediately: close,
          todayYmd: '2026-12-28',
        );
    expect(check(null), isNotNull);
    expect(check(' '), isNotNull);
    expect(check('2026-12-27'), isNotNull);
    expect(check('2026-12-28'), isNull);
    expect(check('2026-12-29'), isNull);
    expect(check(null, close: true), isNull);
  });

  test('종료 건은 달력에서 제외', () {
    final row = _call(
      followUp: kGosuProgressClosed,
      callStage: 1,
      nextScheduledDate: '2026-08-31',
    );
    expect(isGosuClosed(row), isTrue);
    expect(isGosuFollowUpOpen(row), isFalse);
    expect(isGosuCalendarScheduled(row), isFalse);
  });

  test('금일 팔로우는 예정일이 기간 안이고 미종료일 때만', () {
    expect(
      isGosuFollowDueInRange(
        _call(nextScheduledDate: '2026-09-01'),
        fromYmd: '2026-09-01',
        toYmdInclusive: '2026-09-01',
      ),
      isTrue,
    );
    expect(
      isGosuFollowDueInRange(
        _call(nextScheduledDate: '2026-09-02'),
        fromYmd: '2026-09-01',
        toYmdInclusive: '2026-09-01',
      ),
      isFalse,
    );
    expect(
      isGosuFollowDueInRange(
        _call(followUp: kGosuProgressClosed, nextScheduledDate: '2026-09-01'),
        fromYmd: '2026-09-01',
        toYmdInclusive: '2026-09-01',
      ),
      isFalse,
    );
  });

  test('팔로업 예정일 상태·배지 문구', () {
    const today = '2026-12-02';
    final overdue = _call(nextScheduledDate: '2026-11-29');
    final due = _call(nextScheduledDate: '2026-12-02T00:00:00');
    final tomorrow = _call(nextScheduledDate: '2026-12-03');
    final later = _call(nextScheduledDate: '2027-01-01');
    final none = _call();
    final closed = _call(
      followUp: kGosuProgressClosed,
      nextScheduledDate: '2026-12-02',
    );
    expect(gosuFollowDueOf(overdue, today), GosuFollowDue.overdue);
    expect(gosuFollowDueOf(due, today), GosuFollowDue.today);
    expect(gosuFollowDueOf(tomorrow, today), GosuFollowDue.upcoming);
    expect(gosuFollowDueOf(none, today), GosuFollowDue.none);
    expect(gosuFollowDueOf(closed, today), GosuFollowDue.none);
    expect(gosuFollowDueLabel(overdue, today), '3일 지남');
    expect(gosuFollowDueLabel(due, today), '오늘');
    expect(gosuFollowDueLabel(tomorrow, today), '내일');
    expect(gosuFollowDueLabel(later, today), 'D-30');
    expect(gosuFollowDueLabel(none, today), '예정일 없음');
    expect(gosuFollowDueLabel(closed, today), '');
  });

  test('팔로업중 목록은 예정일 빠른 순, 예정일 없는 건은 뒤', () {
    final rows = [
      _call(),
      _call(nextScheduledDate: '2026-12-10'),
      _call(nextScheduledDate: '2026-11-29'),
      _call(nextScheduledDate: '2026-12-02'),
    ]..sort(compareGosuFollowDue);
    expect(rows.map((r) => r.followCalendarDateKey).toList(), [
      '2026-11-29',
      '2026-12-02',
      '2026-12-10',
      '',
    ]);
  });

  test('담당자 칩은 자동문의고수 부서만 두고 빈 값은 뺀다', () {
    expect(
      gosuAssigneeChoices(departmentNames: const ['정은실', '운영팀', '', '김민주']),
      ['김민주', '운영팀', '정은실'],
    );
    expect(gosuAssigneeChoices(departmentNames: const ['  ']), isEmpty);
  });

  test('이미 지정된 담당자는 부서 목록에 없어도 칩에 남긴다', () {
    expect(
      gosuAssigneeChoices(
        departmentNames: const ['정은실'],
        assignedTo: '정은실, 외부담당',
      ),
      ['외부담당', '정은실'],
    );
  });

  test('문의종류는 알 수 없는 값을 단순문의로 보정한다', () {
    expect(normalizeGosuInquiryKind(null), kGosuInquiryKindDefault);
    expect(normalizeGosuInquiryKind(''), kGosuInquiryKindDefault);
    expect(normalizeGosuInquiryKind('타사AS'), '타사AS');
    expect(normalizeGosuInquiryKind('없는값'), kGosuInquiryKindDefault);
  });

  test('담당자는 여러 명을 파싱·토글하고 1명 이상 필수다', () {
    expect(parseGosuAssignees('홍길동, 김철수'), ['홍길동', '김철수']);
    expect(formatGosuAssignees(const ['홍길동', '김철수', '홍길동']), '홍길동, 김철수');

    final added = toggleGosuAssignee('홍길동', '김철수', required: true);
    expect(added, '홍길동, 김철수');
    expect(toggleGosuAssignee(added, '홍길동', required: true), '김철수');
    expect(toggleGosuAssignee('김철수', '김철수', required: true), '김철수');
    expect(validateGosuAssignees(''), isNotNull);
    expect(validateGosuAssignees('김철수'), isNull);
  });

  test('다음 팔로업 차수', () {
    expect(getNextGosuFollowUpStage(0, 0), 1);
    expect(getNextGosuFollowUpStage(1, 1), 2);
    expect(gosuStageLabel(0), '미팔로업');
    expect(gosuStageLabel(2), '2차 팔로업');
  });

  test('진행중 팔로업은 예정일 필수', () {
    expect(
      validateGosuFollowUpForm(
        consultationContent: '안내',
        nextScheduledDate: '',
        followResult: kGosuProgressOpen,
      ),
      isNotNull,
    );
    expect(
      validateGosuFollowUpForm(
        consultationContent: '안내',
        nextScheduledDate: '2026-09-01',
        followResult: kGosuProgressOpen,
      ),
      isNull,
    );
    expect(
      validateGosuFollowUpForm(
        consultationContent: '종료',
        nextScheduledDate: '',
        followResult: kGosuProgressClosed,
      ),
      isNull,
    );
  });

  test('영업부·고객지원·고수 권한이면 자동문의고수 접근', () {
    expect(canAccessGosuCalls(_user(role: 'admin')), isTrue);
    expect(canAccessGosuCalls(_user(permissions: ['gosu_calls'])), isTrue);
    expect(canAccessGosuCalls(_user(permissions: ['support'])), isTrue);
    expect(canAccessGosuCalls(_user(permissions: ['sales_calls'])), isTrue);
    expect(canAccessGosuCalls(_user(groupName: '자동문의고수')), isTrue);
    expect(canAccessGosuCalls(_user(permissions: ['mail'])), isFalse);
  });

  test('팔로업 검증: 진행중이면 지난 예정일은 막고, 종료면 날짜를 보지 않는다', () {
    expect(
      validateGosuFollowUpForm(
        consultationContent: '통화함',
        nextScheduledDate: '2026-12-01',
        followResult: kGosuProgressOpen,
        todayYmd: '2026-12-07',
      ),
      isNotNull,
    );
    expect(
      validateGosuFollowUpForm(
        consultationContent: '통화함',
        nextScheduledDate: '2026-12-07',
        followResult: kGosuProgressOpen,
        todayYmd: '2026-12-07',
      ),
      isNull,
    );
    expect(
      validateGosuFollowUpForm(
        consultationContent: '통화함',
        nextScheduledDate: '2026-12-01',
        followResult: kGosuProgressClosed,
        todayYmd: '2026-12-07',
      ),
      isNull,
    );
  });
}
