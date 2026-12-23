import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_permissions.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/data/gosu_sites_repository.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_combined_reception_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_list_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_schedule.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_visit_calendar_screen.dart';
import 'package:coad_customer_calls/features/customer_support/customer_support_widgets.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_calendar_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_assignee_picker.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_list_screen.dart';
import 'package:coad_customer_calls/features/home/gosu_today_desk.dart';
import 'package:coad_customer_calls/features/home/home_providers.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class GosuHubScreen extends ConsumerWidget {
  const GosuHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider);
    if (user == null || !canAccessGosuCalls(user)) {
      return Scaffold(
        appBar: AppBar(title: const Text('자동문의고수')),
        body: const AppEmpty(
          icon: Icons.lock_outline_rounded,
          message: '자동문의고수 메뉴 접근 권한이 없습니다.',
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('자동문의고수')),
      body: const GosuHomePanel(embedded: false),
    );
  }
}

class GosuHomePanel extends ConsumerWidget {
  const GosuHomePanel({
    super.key,
    required this.embedded,
    this.periodKey,
    this.receptionLabel = '금일 접수',
    this.updatedLabel = '금일 업데이트',
    this.followLabel = '금일 팔로우',
  });

  final bool embedded;
  final HubPeriodKey? periodKey;
  final String receptionLabel;
  final String updatedLabel;
  final String followLabel;

  HubPeriodKey get _key =>
      periodKey ?? (period: HubPeriod.day, anchorYmd: todayYmdSeoul());

  Future<void> _openList(
    BuildContext context,
    WidgetRef ref, {
    required GosuListMode mode,
    required String title,
    String? fromYmd,
    String? toYmdInclusive,
    GosuAssigneeStart assigneeStart = GosuAssigneeStart.all,
  }) {
    return Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => GosuCallListScreen(
              mode: mode,
              title: title,
              fromYmd: fromYmd,
              toYmdInclusive: toYmdInclusive,
              assigneeStart: assigneeStart,
            ),
          ),
        )
        .then((_) => invalidateGosuHome(ref));
  }

  /// 전화 접수 + 홈페이지 문의를 한 목록으로 (출처·상태·세부 필터).
  Future<void> _openCombined(
    BuildContext context,
    WidgetRef ref, {
    required GosuCombinedKind kind,
    required String title,
    required GosuAssigneeStart start,
    (String, String)? range,
  }) {
    return Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => GosuCombinedReceptionScreen(
              kind: kind,
              title: title,
              fromYmd: range?.$1,
              toYmdInclusive: range?.$2,
              assigneeStart: start,
            ),
          ),
        )
        .then((_) => invalidateGosuHome(ref));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts =
        ref.watch(gosuHomeCountsProvider(_key)).valueOrNull ??
        GosuHomeCounts.empty;
    final range = switch (_key.period) {
      HubPeriod.day => (_key.anchorYmd, _key.anchorYmd),
      HubPeriod.week => seoulWeekRangeContaining(_key.anchorYmd),
      HubPeriod.month => seoulMonthRangeContaining(_key.anchorYmd),
    };
    // 금일 접수 = 전화 접수(gosu_sales_calls) + 홈페이지 문의(gosu_sites)
    final siteCount =
        ref.watch(gosuSiteReceivedCountProvider(range)).valueOrNull ?? 0;
    // 금일 팔로우 = 전화 접수 팔로업 + 홈페이지 문의 일정(방문·실측·설치·임시시공·통화)
    // (목록과 같게 일정이 여러 개여도 한 건으로 센다)
    final siteEvents =
        ref.watch(gosuSiteEventsProvider(range)).valueOrNull ?? const [];
    final siteEventCount = siteEvents.map((e) => e.site.gosuId).toSet().length;
    // 금일 업데이트·팔로업중도 홈페이지 문의를 합산
    final siteUpdated =
        ref.watch(gosuSiteUpdatedCountProvider(range)).valueOrNull ?? 0;
    final siteOpen = ref.watch(gosuSiteOpenCountProvider).valueOrNull ?? 0;

    bool failed(AsyncValue<Object?> v) => v.hasError && !v.hasValue;
    final countsFailed =
        failed(ref.watch(gosuHomeCountsProvider(_key))) ||
        failed(ref.watch(gosuSiteReceivedCountProvider(range))) ||
        failed(ref.watch(gosuSiteEventsProvider(range))) ||
        failed(ref.watch(gosuSiteUpdatedCountProvider(range))) ||
        failed(ref.watch(gosuSiteOpenCountProvider)) ||
        failed(ref.watch(gosuSiteCountsProvider));

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 조회 실패가 0건으로 보이지 않게 — 실패했을 때만 나온다.
        if (countsFailed)
          TextButton.icon(
            onPressed: () => invalidateGosuHome(ref),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('건수를 불러오지 못했습니다 · 다시 시도'),
          ),
        Row(
          children: [
            Expanded(
              child: SupportHubTile(
                title: receptionLabel,
                subtitle: '전화 ${counts.periodReception} · 홈페이지 $siteCount',
                icon: Icons.today_rounded,
                count: counts.periodReception + siteCount,
                onTap: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.reception,
                  title: receptionLabel,
                  range: range,
                  start: GosuAssigneeStart.mine,
                ),
                onLongPress: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.reception,
                  title: receptionLabel,
                  range: range,
                  start: GosuAssigneeStart.pick,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SupportHubTile(
                title: updatedLabel,
                subtitle: '전화 ${counts.periodUpdated} · 홈페이지 $siteUpdated',
                icon: Icons.update_rounded,
                count: counts.periodUpdated + siteUpdated,
                onTap: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.updated,
                  title: updatedLabel,
                  range: range,
                  start: GosuAssigneeStart.mine,
                ),
                onLongPress: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.updated,
                  title: updatedLabel,
                  range: range,
                  start: GosuAssigneeStart.pick,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SupportHubTile(
                title: '팔로업중',
                subtitle: '전화 ${counts.awaitingFollowUp} · 홈페이지 $siteOpen',
                icon: Icons.phone_callback_rounded,
                count: counts.awaitingFollowUp + siteOpen,
                alert: counts.awaitingFollowUp + siteOpen > 0,
                onTap: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.awaiting,
                  title: '팔로업중',
                  start: GosuAssigneeStart.mine,
                ),
                onLongPress: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.awaiting,
                  title: '팔로업중',
                  start: GosuAssigneeStart.pick,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SupportHubTile(
                title: followLabel,
                subtitle: '전화 ${counts.periodFollow} · 홈페이지 $siteEventCount',
                icon: Icons.event_available_rounded,
                count: counts.periodFollow + siteEventCount,
                alert: counts.periodFollow + siteEventCount > 0,
                onTap: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.follow,
                  title: followLabel,
                  range: range,
                  start: GosuAssigneeStart.mine,
                ),
                onLongPress: () => _openCombined(
                  context,
                  ref,
                  kind: GosuCombinedKind.follow,
                  title: followLabel,
                  range: range,
                  start: GosuAssigneeStart.pick,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const GosuSiteHomeSection(),
        if (_key.period == HubPeriod.day) ...[
          const SizedBox(height: 12),
          const GosuTodayDeskHost(),
        ],
        const SizedBox(height: 12),
        SupportSectionCard(
          title: '전화 접수 전체',
          subtitle:
              '팔로업중 ${counts.awaitingFollowUp} · 종료 ${counts.closedCount}',
          icon: Icons.list_alt_rounded,
          badge: '${counts.allCount}',
          onTap: () => _openList(
            context,
            ref,
            mode: GosuListMode.all,
            title: '전화 접수 전체',
          ),
        ),
        const SizedBox(height: 8),
        SupportSectionCard(
          title: '기존진행중',
          subtitle: '전화 접수 · 1차 이후 미종료 ${counts.activeFollowUp}건',
          icon: Icons.timelapse_rounded,
          onTap: () => _openList(
            context,
            ref,
            mode: GosuListMode.activeFollowUp,
            title: '기존진행중',
          ),
        ),
        const SizedBox(height: 8),
        SupportSectionCard(
          title: '일정 달력',
          subtitle: '전화 팔로업 예정 ${counts.scheduled}건 · 홈페이지 문의 일정',
          icon: Icons.calendar_month_rounded,
          onTap: () => Navigator.of(context)
              .push(
                MaterialPageRoute<void>(
                  builder: (_) => const GosuCalendarScreen(),
                ),
              )
              .then((_) => invalidateGosuHome(ref)),
        ),
      ],
    );

    if (embedded) return body;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [body],
    );
  }
}

/// 고수 사이트 홈페이지 문의 (coad-gosu-followup 동기화) — 오늘 접수 · 접수중 · 취소 사유 · 방문 달력.
class GosuSiteHomeSection extends ConsumerWidget {
  const GosuSiteHomeSection({super.key});

  void _push(BuildContext context, WidgetRef ref, Widget screen) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen))
        .then((_) => invalidateGosuHome(ref));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts =
        ref.watch(gosuSiteCountsProvider).valueOrNull ?? GosuSiteCounts.empty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(2, 0, 2, 8),
          child: Text(
            '홈페이지 문의 (고수 사이트)',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: SupportHubTile(
                title: '오늘 접수',
                subtitle: counts.today == 0
                    ? '홈페이지'
                    : '접수중 ${counts.todayReceiving} · 완료 ${counts.todayAccepted}',
                alert: counts.todayReceiving > 0,
                icon: Icons.language_rounded,
                count: counts.today,
                onTap: () => _push(
                  context,
                  ref,
                  const GosuSiteListScreen(initialTab: GosuSiteTab.today),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SupportHubTile(
                title: '접수중',
                subtitle: counts.stale > 0 ? '지연 ${counts.stale}건' : '통화 기록',
                icon: Icons.phone_in_talk_rounded,
                count: counts.receiving,
                alert: counts.stale > 0,
                onTap: () => _push(
                  context,
                  ref,
                  const GosuSiteListScreen(initialTab: GosuSiteTab.receiving),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SupportSectionCard(
          title: '접수취소 사유',
          subtitle: counts.cancelNoReason > 0
              ? '최근 30일 · 사유 미기록 ${counts.cancelNoReason}건'
              : '최근 30일 접수취소',
          icon: Icons.cancel_outlined,
          badge: counts.cancelNoReason > 0 ? '${counts.cancelNoReason}' : null,
          onTap: () => _push(
            context,
            ref,
            const GosuSiteListScreen(initialTab: GosuSiteTab.cancel),
          ),
        ),
        const SizedBox(height: 8),
        SupportSectionCard(
          title: '홈페이지 문의 달력',
          subtitle: '방문·실측·설치·임시시공·통화 예정',
          icon: Icons.event_note_rounded,
          onTap: () => _push(context, ref, const GosuSiteVisitCalendarScreen()),
        ),
      ],
    );
  }
}
