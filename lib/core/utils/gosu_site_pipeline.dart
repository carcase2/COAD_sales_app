// 홈페이지 문의(고수) 진행 단계 ①~⑪ · 세부 단계 · 멈춘 건.
// coad-gosu-followup `lib/pipeline.ts` (ver.0.8.0) 와 같게 유지한다.
//
// ②방문 확정은 고수 상태가 아니라 이 앱의 통화 기록으로 나눈다 (고수는 아직 접수중).
// 고수 실측완료는 관리자 입찰 코드로 ⑤입찰진행중·⑥견적 도착·입찰실패로 나눈다.
// ⑦계약금대기·⑧계약완료는 계약금 입금 여부로, ⑧계약완료·⑨설치 대기는 설치일이 잡혔는지로 나눈다.

import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';

enum GosuStageKey {
  receiving,
  visitset,
  accepted,
  checksheet,
  bidding,
  quoted,
  contractwait,
  contracted,
  installwait,
  balance,
  installed,
  bidfail,
  canceled,
}

class GosuStage {
  const GosuStage(
    this.key,
    this.no,
    this.label,
    this.statuses,
    this.desc, {
    this.closed = false,
  });

  final GosuStageKey key;

  /// 진행 순서 ①~⑪ (입찰실패·취소는 0: 흐름 밖 결과)
  final int no;
  final String label;
  final List<String> statuses;
  final String desc;
  final bool closed;

  /// "③ 접수완료(고수)"
  String get numbered => no == 0 ? label : '${gosuStageNo(no)} $label';
}

const List<String> _no = [
  '',
  '①',
  '②',
  '③',
  '④',
  '⑤',
  '⑥',
  '⑦',
  '⑧',
  '⑨',
  '⑩',
  '⑪',
];
String gosuStageNo(int n) => n >= 0 && n < _no.length ? _no[n] : '';

const List<GosuStage> kGosuStages = [
  GosuStage(GosuStageKey.receiving, 1, '접수중', [
    '접수중',
  ], '고객 신청 · 통화해서 방문일을 잡아야 하는 건'),
  GosuStage(
    GosuStageKey.visitset,
    2,
    '방문 확정(앱)',
    [],
    "이 앱에 '방문일 확정' 기록 · 고수에 방문일 등록 전",
  ),
  GosuStage(GosuStageKey.accepted, 3, '접수완료(고수)', [
    '접수완료',
  ], "방문 확정을 고수에 등록함 (고수 상태 '접수완료') · 방문 전"),
  GosuStage(GosuStageKey.checksheet, 4, '체크시트 미제출', [
    '체크시트 미제출',
  ], '방문일 지남 · 체크시트를 아직 안 올림'),
  GosuStage(
    GosuStageKey.bidding,
    5,
    '입찰진행중',
    [],
    '체크시트 제출(고수 실측완료) · 업체 입찰 중 · 견적 아직 없음',
  ),
  GosuStage(
    GosuStageKey.quoted,
    6,
    '견적 도착',
    [],
    '견적이 들어옴 · 고객 선택 대기 (고수 실측완료)',
  ),
  GosuStage(GosuStageKey.contractwait, 7, '계약금대기', [
    '계약대기',
  ], '견적 선택 · 계약금 입금 전'),
  GosuStage(GosuStageKey.contracted, 8, '계약완료', [
    '계약완료',
  ], '계약금 입금됨 · 설치일 아직 없음'),
  GosuStage(
    GosuStageKey.installwait,
    9,
    '설치 대기',
    [],
    '설치일 잡힘 · 시공 기다림 (고수 계약완료 · 시공 준비)',
  ),
  GosuStage(GosuStageKey.balance, 10, '설치완료·잔금 대기', [
    '잔금결제대기',
    '잔금결제 대기',
  ], "설치 끝 · 잔금 미결제 (고수 '잔금결제대기')"),
  GosuStage(
    GosuStageKey.installed,
    11,
    '완료(잔금까지)',
    ['설치완료'],
    "설치·잔금까지 끝난 건 (고수 '설치완료')",
    closed: true,
  ),
  GosuStage(
    GosuStageKey.bidfail,
    0,
    '입찰실패',
    [],
    '입찰 마감 · 견적 없음 또는 고객 미선택 (고수 실측완료)',
  ),
  GosuStage(
    GosuStageKey.canceled,
    0,
    '취소',
    ['취소'],
    '어느 단계에서든 · 방문 전·체크시트 전·체크시트 후·계약 후',
    closed: true,
  ),
];

GosuStage _byKey(GosuStageKey k) => kGosuStages.firstWhere((s) => s.key == k);

GosuStage? _byStatus(String status) {
  for (final s in kGosuStages) {
    if (s.statuses.contains(status)) return s;
  }
  return null;
}

/// 멈춘 건 기준 (일). 웹 LIMITS 와 같음.
abstract final class GosuLimits {
  static const longPending = 30;
  static const checksheetAfterVisit = 1;
  static const noVisitDate = 3;
  static const bidding = 3;
  static const quoteDecision = 3;
  static const bidFailedRecent = 60;
  static const deposit = 3;
  static const installDate = 7;
  static const afterMeasure = 3;
  static const install = 21;
  static const balance = 7;
}

bool gosuDepositPaid(GosuSite s) =>
    s.depositStatus == '결제완료' ||
    (s.depositStatus == null && s.depositPaidAt != null);

/// 이 앱 마지막 통화가 '방문일 확정'인가 (고수에 방문일을 넣기 전 단계)
bool gosuVisitConfirmed(GosuSite s) =>
    s.lastResult != null &&
    parseGosuSiteCall(s.lastResult!)?.outcome == kGosuSiteVisitConfirmed;

/// 설치일이 잡혔나 (고수 시공 준비 6001 이거나 설치일이 있으면)
bool gosuInstallScheduled(GosuSite s) =>
    s.statusCode == '6001' || s.installedAt != null;

/// 이 건의 단계.
GosuStage? gosuStageFor(GosuSite s) {
  final w = s.workerStatus;
  if (w == kGosuSiteReceiving && gosuVisitConfirmed(s)) {
    return _byKey(GosuStageKey.visitset);
  }
  if (w == '실측완료') {
    // admin 2009 = 입찰 마감·계약 안 됨, status 3001 = 견적 도착
    if (s.adminStatusCode == '2009') return _byKey(GosuStageKey.bidfail);
    return _byKey(
      s.statusCode == '3001' ? GosuStageKey.quoted : GosuStageKey.bidding,
    );
  }
  if (w == '계약대기' || w == '계약완료') {
    if (!gosuDepositPaid(s)) return _byKey(GosuStageKey.contractwait);
    return _byKey(
      gosuInstallScheduled(s)
          ? GosuStageKey.installwait
          : GosuStageKey.contracted,
    );
  }
  return _byStatus(w);
}

/// 목록 칩·제목용: "③ 접수완료(고수)" (단계를 모르면 고수 상태 그대로)
String gosuStageLabel(GosuSite s) =>
    gosuStageFor(s)?.numbered ?? gosuSiteStatusLabel(s.workerStatus);

const Duration _day = Duration(days: 1);

int? _daysSince(DateTime? t, DateTime now) =>
    t == null ? null : now.difference(t).inMilliseconds ~/ _day.inMilliseconds;

/// 이 단계에 머문 날수 (고수에서 상태가 바뀐 뒤 지난 날)
int gosuDaysInStage(GosuSite s, {DateTime? now}) =>
    _daysSince(s.statusSince ?? s.receivedAt, now ?? DateTime.now()) ?? 0;

/// 단계마다 남기는 확인 통화 종류 (⑤입찰 안내 · 입찰실패 재연락 · ⑥견적 확인 · ⑦계약금 확인). 없으면 null.
GosuStageCallKind? gosuStageCallKindFor(GosuStageKey? key) => switch (key) {
  GosuStageKey.bidding => GosuStageCallKind.bid,
  GosuStageKey.bidfail => GosuStageCallKind.rebid,
  GosuStageKey.quoted => GosuStageCallKind.quote,
  GosuStageKey.contractwait => GosuStageCallKind.deposit,
  _ => null,
};

/// 지금 단계에 들어온 뒤 남긴 마지막 기록이 그 단계의 확인 통화면 그 결과 (없으면 null)
String? gosuCurrentStageCall(GosuSite s) {
  final k = gosuStageCallKindFor(gosuStageFor(s)?.key);
  return k == null ? null : gosuStageCallFor(k, s);
}

/// ⑤·⑥·⑦·입찰실패에 들어온 뒤 남긴 마지막 기록이 그 단계의 확인 통화면 그 결과
String? gosuStageCallFor(GosuStageCallKind k, GosuSite s) {
  final at = s.lastFollowupAt;
  if (at == null) return null;
  if (s.statusSince != null && at.isBefore(s.statusSince!)) return null;
  return parseGosuStageCall(k, s.lastResult);
}

/// 적어 둔 「다음 통화 예정일」이 지금 단계에서도 할 일인가.
/// 접수중일 때 적은 예정일은 고수에서 다음 단계로 넘어가도 그대로 남는다. 계약 이후처럼
/// 통화를 기록할 수 없는 단계에서는 지울 방법이 없어 「지난 통화」로 계속 보였다.
/// 접수중이거나, ⑤입찰진행중·입찰실패·⑥견적 도착·⑦계약금대기에 들어온 뒤 남긴 확인 통화의 예정일만 센다.
bool gosuNextCallPending(GosuSite s) {
  if ((s.lastNextActionAt ?? '').length < 10) return false;
  if (s.workerStatus == kGosuSiteReceiving) return true;
  return gosuCurrentStageCall(s) != null;
}

String? _stageCallLabel(GosuStageCallKind k, GosuSite s) {
  final r = gosuStageCallFor(k, s);
  return r == null ? null : '${kGosuStageCalls[k]!.stage}: $r';
}

/// 정밀실측일까지 남은 날 (한국 날짜 기준, 오늘 0 · 지났으면 음수)
int? gosuMeasureDaysLeft(GosuSite s, {DateTime? now}) {
  final m = s.measuredAt;
  if (m == null) return null;
  final a = DateTime.parse('${gosuKstDay(m)}T00:00:00Z');
  final b = DateTime.parse('${gosuKstDay(now ?? DateTime.now())}T00:00:00Z');
  return a.difference(b).inDays;
}

/// 계약 후 정밀실측이 아직 남았나 — 오늘 하는 정밀실측도 예정으로 센다
bool gosuMeasureAhead(GosuSite s, {DateTime? now}) =>
    (gosuMeasureDaysLeft(s, now: now) ?? -1) >= 0;

/// 정밀실측 칸: "12/7 오늘", "12/14 예정", "12/1 끝"
String? gosuMeasureCell(GosuSite s, {DateTime? now}) {
  final left = gosuMeasureDaysLeft(s, now: now);
  if (left == null) return null;
  return '${gosuMd(s.measuredAt!)} ${left == 0
      ? '오늘'
      : left > 0
      ? '예정'
      : '끝'}';
}

/// 세부 단계 (고수 관리자 입찰관리 기준 이름)
String gosuSubStage(GosuSite s, {DateTime? now}) {
  final c = s.statusCode ?? '';
  final a = s.adminStatusCode ?? '';
  switch (gosuStageFor(s)?.key) {
    case GosuStageKey.receiving:
      return '통화 전·통화 중';
    case GosuStageKey.visitset:
      return '고수에 방문일 등록 대기';
    case GosuStageKey.accepted:
    case GosuStageKey.checksheet:
      final r = gosuVisitResultFor(s);
      if (r != null) return '방문 결과: $r';
      return s.onsiteAt != null ? '방문일 있음' : '방문일 없음';
    case GosuStageKey.bidding:
      return _stageCallLabel(GosuStageCallKind.bid, s) ?? '입찰진행중';
    case GosuStageKey.quoted:
      return _stageCallLabel(GosuStageCallKind.quote, s) ?? '견적 도착 · 고객 선택 대기';
    case GosuStageKey.bidfail:
      return _stageCallLabel(GosuStageCallKind.rebid, s) ??
          (c == '3001' ? '입찰실패 (견적 왔는데 미선택)' : '입찰실패 (견적 없음)');
    case GosuStageKey.contractwait:
      return _stageCallLabel(GosuStageCallKind.deposit, s) ??
          (s.workerStatus == '계약완료' ? '계약금 미입금 (고수엔 계약완료)' : '계약금 대기');
    case GosuStageKey.contracted:
      if (s.measuredAt == null) return '정밀실측 날짜 없음 · 설치일 대기';
      return gosuMeasureAhead(s, now: now)
          ? '정밀실측 예정 · 설치일 대기'
          : '정밀실측 끝 · 설치일 대기';
    case GosuStageKey.installwait:
      return gosuMeasureAhead(s, now: now) ? '정밀실측 예정 · 시공 대기' : '시공 대기';
    case GosuStageKey.balance:
      return '설치 완료 · 잔금 대기';
    case GosuStageKey.installed:
      return '완료(잔금까지)';
    case GosuStageKey.canceled:
      if (s.contractedAt != null) return '계약 후 취소';
      if (s.checkedAt != null || a == '2009') return '체크시트 후 취소 (입찰·견적 단계)';
      return s.onsiteAt != null ? '방문일 잡은 뒤 취소 (체크시트 전)' : '방문 전 취소';
    case null:
      return s.workerStatus;
  }
}

/// 목록 한 줄에 붙일 날짜: "설치 12/5", "다음 확인 통화 11/28" (없으면 null)
String? gosuStageDetail(GosuSite s) {
  final key = gosuStageFor(s)?.key;
  final parts = <String>[];
  if ((key == GosuStageKey.contracted || key == GosuStageKey.installwait) &&
      s.installedAt != null) {
    parts.add('설치 ${gosuMd(s.installedAt!)}');
  }
  if (gosuCurrentStageCall(s) != null) {
    final next = s.lastNextActionAt;
    if (next != null && next.length >= 10) {
      parts.add('다음 확인 통화 ${gosuMdDay(next)}');
    }
  }
  return parts.isEmpty ? null : parts.join(' · ');
}

/// ①구간(접수 → 체크시트 전)에서 접수 후 30일이 넘은 건 — '정리 대상'으로 따로 본다
bool gosuIsLongPending(GosuSite s, {DateTime? now}) {
  final k = gosuStageFor(s)?.key;
  final phase1 =
      k == GosuStageKey.receiving ||
      k == GosuStageKey.visitset ||
      k == GosuStageKey.accepted ||
      k == GosuStageKey.checksheet;
  return phase1 &&
      (_daysSince(s.receivedAt, now ?? DateTime.now()) ?? 0) >
          GosuLimits.longPending;
}

/// 확인 통화를 남겼으면 그 예정일까지는 기다리고, 예정일이 지나면 다시 멈춘 건.
/// 기록이 없으면 [_noCall] (날수 기준으로 판단).
const String _noCall = '\u0000';

String? _stageCallStale(
  GosuStageCallKind k,
  GosuSite s,
  DateTime now,
  String what,
) {
  final r = gosuStageCallFor(k, s);
  if (r == null) return _noCall;
  if (r == kGosuStageCalls[k]!.giveup) return '$r · 고수에서 접수취소 처리 필요';
  final next = s.lastNextActionAt;
  if (next != null &&
      next.length >= 10 &&
      gosuKstDay(now).compareTo(next.substring(0, 10)) > 0) {
    return '$what · 확인 통화 예정일(${gosuMdDay(next)}) 지남';
  }
  return null;
}

/// 단계별 멈춘 이유 (없으면 null). 접수중·방문 확정은 [gosuSiteStaleReason] 을 쓴다.
String? gosuPipelineStale(GosuSite s, {DateTime? now}) {
  final t = (now ?? DateTime.now()).toUtc();
  final st = gosuStageFor(s);
  if (st == null || st.closed || gosuIsLongPending(s, now: t)) return null;
  final n = gosuDaysInStage(s, now: t);
  switch (st.key) {
    case GosuStageKey.receiving:
    case GosuStageKey.visitset:
      if (s.workerName == null && n >= 1) return '담당자 미배정 $n일째';
      return gosuSiteStaleReason(s, now: t);
    case GosuStageKey.accepted:
    case GosuStageKey.checksheet:
      final onsite = s.onsiteAt;
      if (onsite == null) {
        return n >= GosuLimits.noVisitDate ? '방문일 없이 $n일째' : null;
      }
      // 방문일(한국 날짜) 다음 날부터
      final visitDay = DateTime.parse('${gosuKstDay(onsite)}T00:00:00+09:00');
      final late = t.difference(visitDay).inMilliseconds ~/ _day.inMilliseconds;
      // 고수에는 방문 여부 기록이 없어서, 이 앱에 남긴 방문 결과로 판단한다
      switch (gosuVisitResultFor(s)) {
        case kGosuVisitDone:
          return late >= GosuLimits.checksheetAfterVisit
              ? '방문 완료(${gosuMd(onsite)}) · 체크시트 미제출 $late일째'
              : null;
        case kGosuVisitRescheduled:
          return '방문 일정 변경 · 고수 방문일을 새 날짜로 수정 필요';
        case kGosuVisitCustomerCancel:
          return '방문 중 고객 취소 · 고수에서 접수취소 처리 필요';
        case kGosuVisitMissed:
          return '방문 못 감 · 새 방문일 잡기 필요';
      }
      if (late >= GosuLimits.checksheetAfterVisit) {
        return '방문일(${gosuMd(onsite)}) $late일 지남 · 방문 결과 기록 없음 · 체크시트 미제출';
      }
      return null;
    case GosuStageKey.bidfail:
      final c = _stageCallStale(GosuStageCallKind.rebid, s, t, '입찰실패 재연락');
      if (c != _noCall) return c;
      final age = _daysSince(s.receivedAt, t) ?? 0;
      return age <= GosuLimits.bidFailedRecent && s.followupCount == 0
          ? '입찰실패 — 고객 재연락·취소 사유 기록 없음'
          : null;
    case GosuStageKey.bidding:
      final c = _stageCallStale(GosuStageCallKind.bid, s, t, '입찰 안내');
      if (c != _noCall) return c;
      return n >= GosuLimits.bidding ? '입찰 $n일째 · 견적이 안 들어옴' : null;
    case GosuStageKey.quoted:
      final c = _stageCallStale(GosuStageCallKind.quote, s, t, '고객 결정 대기');
      if (c != _noCall) return c;
      return n >= GosuLimits.quoteDecision
          ? '견적 도착 $n일째 · 고객 결정 확인 통화 기록 없음'
          : null;
    case GosuStageKey.contractwait:
      final c = _stageCallStale(GosuStageCallKind.deposit, s, t, '계약금 미입금');
      if (c != _noCall) return c;
      return n >= GosuLimits.deposit ? '계약금 $n일째 미입금 · 확인 통화 기록 없음' : null;
    case GosuStageKey.contracted:
      // 계약 후 정밀실측: 잡혀 있으면 그날까지 기다리고, 끝난 뒤 설치일이 안 잡히면 멈춘 건
      if (s.measuredAt != null) {
        final after = -(gosuMeasureDaysLeft(s, now: t) ?? 0);
        if (after <= 0) return null;
        return after >= GosuLimits.afterMeasure
            ? '정밀실측(${gosuMd(s.measuredAt!)}) $after일 지남 · 설치일 미정'
            : null;
      }
      return n >= GosuLimits.installDate ? '계약금 받고 $n일째 설치일 미정' : null;
    case GosuStageKey.installwait:
      // 설치일이 지났는데 고수에서 설치 처리(잔금결제대기)로 안 넘어간 건
      final inst = s.installedAt;
      final over = inst == null
          ? -1
          : t.difference(inst).inMilliseconds ~/ _day.inMilliseconds;
      if (over >= 1) return '설치일(${gosuMd(inst!)}) $over일 지남 · 설치 처리 안 됨';
      return n >= GosuLimits.install ? '시공 대기 $n일째' : null;
    case GosuStageKey.balance:
      return n >= GosuLimits.balance ? '잔금 $n일째 미결제' : null;
    case GosuStageKey.installed:
    case GosuStageKey.canceled:
      return null;
  }
}

/// 상세 화면에서 남길 기록 종류.
enum GosuRecordKind { call, cancel, visit, quote, deposit, bid, rebid }

/// 접수중 = 통화, 접수취소 = 취소 사유, 고수 방문일이 됐으면 = 방문 결과,
/// ⑤입찰진행중 = 입찰 안내 통화, 입찰실패 = 재연락 통화,
/// ⑥견적 도착 = 견적 확인 통화, ⑦계약금대기 = 계약금 확인 통화. 그 밖은 null.
GosuRecordKind? gosuRecordKindFor(GosuSite s, {DateTime? now}) {
  if (s.workerStatus == kGosuSiteReceiving) return GosuRecordKind.call;
  if (s.workerStatus == kGosuSiteCanceled) return GosuRecordKind.cancel;
  if (gosuVisitResultDue(s, now: now)) return GosuRecordKind.visit;
  return switch (gosuStageFor(s)?.key) {
    GosuStageKey.bidding => GosuRecordKind.bid,
    GosuStageKey.bidfail => GosuRecordKind.rebid,
    GosuStageKey.quoted => GosuRecordKind.quote,
    GosuStageKey.contractwait => GosuRecordKind.deposit,
    _ => null,
  };
}

/// '진행' 목록에 넣는 단계 (②~⑩ · 입찰실패). 접수중·완료·취소는 다른 탭.
const List<GosuStageKey> kGosuProgressStages = [
  GosuStageKey.visitset,
  GosuStageKey.accepted,
  GosuStageKey.checksheet,
  GosuStageKey.bidding,
  GosuStageKey.quoted,
  GosuStageKey.bidfail,
  GosuStageKey.contractwait,
  GosuStageKey.contracted,
  GosuStageKey.installwait,
  GosuStageKey.balance,
];

/// 「입찰」 탭 단계 (⑤입찰진행중 · ⑥견적 도착 · 입찰실패). [kGosuProgressStages] 에도 들어 있지만
/// 목록에서는 「진행」 탭에서 빼고 「입찰」 탭에 모은다.
const List<GosuStageKey> kGosuBidStages = [
  GosuStageKey.bidding,
  GosuStageKey.quoted,
  GosuStageKey.bidfail,
];

/// 입찰실패는 그 상태가 된 뒤 이 날수 안의 건만 「입찰」 탭에 둔다 (오래된 실패 건은 목록을 묻는다).
const int kGosuBidFailTabDays = 30;

/// 「입찰」 탭에 넣을 건인가
bool gosuInBidTab(GosuSite s, {DateTime? now}) {
  final key = gosuStageFor(s)?.key;
  if (key == null || !kGosuBidStages.contains(key)) return false;
  if (key != GosuStageKey.bidfail) return true;
  return gosuDaysInStage(s, now: now) <= kGosuBidFailTabDays;
}

/// 「진행」 탭에 넣을 건인가 (입찰 단계는 「입찰」 탭으로 뺐다)
bool gosuInProgressTab(GosuSite s) {
  final key = gosuStageFor(s)?.key;
  return key != null &&
      kGosuProgressStages.contains(key) &&
      !kGosuBidStages.contains(key);
}

/// 지금 단계 확인 통화의 다음 예정일(yyyy-MM-dd). 없으면 null.
String? gosuStageNextCallDay(GosuSite s) {
  if (gosuCurrentStageCall(s) == null) return null;
  final next = s.lastNextActionAt;
  return next != null && next.length >= 10 ? next.substring(0, 10) : null;
}

/// 「입찰」 탭에서 확인이 필요한 건: 멈춘 건이거나, 다음 확인 통화 예정일이 오늘이거나 지났으면.
bool gosuBidNeedsCheck(GosuSite s, {DateTime? now}) {
  final t = now ?? DateTime.now();
  if (gosuPipelineStale(s, now: t) != null) return true;
  final day = gosuStageNextCallDay(s);
  return day != null && day.compareTo(gosuKstDay(t)) <= 0;
}

/// 「입찰」 탭 정렬: 예정일이 오늘이거나 지난 건을 먼저(이른 날부터), 그다음 이 단계에 오래 머문 건부터.
int gosuCompareBidRows(GosuSite a, GosuSite b, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final today = gosuKstDay(t);
  String? due(GosuSite s) {
    final d = gosuStageNextCallDay(s);
    return d != null && d.compareTo(today) <= 0 ? d : null;
  }

  final da = due(a), db = due(b);
  if (da != null || db != null) {
    if (da == null) return 1;
    if (db == null) return -1;
    final c = da.compareTo(db);
    if (c != 0) return c;
  }
  return gosuDaysInStage(b, now: t).compareTo(gosuDaysInStage(a, now: t));
}

/// 「입찰」 탭 한 줄 머리말: "입찰 5일째" · "견적 도착 2일째" · "입찰실패 12일째"
String? gosuBidAgeNote(GosuSite s, {DateTime? now}) {
  final n = gosuDaysInStage(s, now: now);
  return switch (gosuStageFor(s)?.key) {
    GosuStageKey.bidding => '입찰 $n일째',
    GosuStageKey.quoted => '견적 도착 $n일째',
    GosuStageKey.bidfail => '입찰실패 $n일째',
    _ => null,
  };
}
