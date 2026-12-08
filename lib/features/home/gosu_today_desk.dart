import 'dart:async';

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/launcher_utils.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_assignee_picker.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_calendar_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_follow_up_sheet.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_schedule.dart';
import 'package:coad_customer_calls/features/home/home_providers.dart';
import 'package:coad_customer_calls/features/home/home_today_action_list.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 자동문의고수 홈의 숫자·오늘 조치를 한꺼번에 다시 읽는다.
/// 상세·목록에서 돌아오는 모든 길에서 부른다 (길마다 일부만 갱신하면 숫자가 서로 어긋난다).
void invalidateGosuHome(WidgetRef ref) {
  ref.invalidate(gosuTodayDeskProvider);
  ref.invalidate(gosuHomeCountsProvider);
  ref.invalidate(gosuSiteEventsProvider);
  ref.invalidate(gosuSiteCountsProvider);
  ref.invalidate(gosuSiteReceivedCountProvider);
  ref.invalidate(gosuSiteUpdatedCountProvider);
  ref.invalidate(gosuSiteOpenCountProvider);
}

// autoDispose: 홈을 떠났다 오면 다시 읽어, 자정을 넘겨도 어제 범위가 남지 않는다.
final gosuTodayDeskProvider = FutureProvider.autoDispose<List<GosuSalesCall>>((
  ref,
) async {
  final today = todayYmdSeoul();
  final repo = ref.read(gosuSalesCallsRepositoryProvider);
  final scheduled = await repo.fetchScheduledForCalendar(
    fromYmd: addDaysToYmd(today, -14),
    toYmdInclusive: today,
  );
  scheduled.sort((a, b) {
    return a.followCalendarDateKey.compareTo(b.followCalendarDateKey);
  });
  return scheduled.where(isGosuCalendarScheduled).toList();
});

const _sitePrefix = 'site:';

/// 오늘 조치에 올릴 홈페이지 문의 일정: 오늘 방문·실측·설치·임시시공·통화 + 지난 통화 예정(아직 기록 없음).
List<GosuSiteEvent> gosuTodaySiteEvents(
  List<GosuSiteEvent> events,
  String today,
) {
  final todays = events.where((e) => e.ymd == today);
  final lateCalls = events.where(
    (e) => e.kind == GosuSiteEventKind.call && e.ymd.compareTo(today) < 0,
  );
  return [...todays, ...lateCalls];
}

String _siteReason(GosuSiteEvent e, String today) {
  if (e.ymd != today) return '지난 ${e.kind.label} ${e.ymd.substring(5)}';
  return '오늘 ${e.kind.label}${e.time == null ? '' : ' ${e.time}'}';
}

/// 오늘 조치에 누구 건을 보일지.
enum GosuTodayScope { mine, all }

/// 고른 적이 있으면 그대로. 처음이면 내 담당 건이 있을 때만 「내 담당」으로 연다
/// (담당 건이 없는 관리자 등은 빈 목록 대신 전체를 본다).
GosuTodayScope resolveGosuTodayScope({
  required GosuTodayScope? saved,
  required int mineCount,
}) => saved ?? (mineCount > 0 ? GosuTodayScope.mine : GosuTodayScope.all);

const _scopePrefKey = 'gosu_today_scope';

class GosuTodayDeskHost extends ConsumerStatefulWidget {
  const GosuTodayDeskHost({super.key});

  @override
  ConsumerState<GosuTodayDeskHost> createState() => _GosuTodayDeskHostState();
}

class _GosuTodayDeskHostState extends ConsumerState<GosuTodayDeskHost> {
  /// 사용자가 고른 범위 (없으면 null — [resolveGosuTodayScope] 가 정한다)
  GosuTodayScope? _saved;

  @override
  void initState() {
    super.initState();
    unawaited(_loadScope());
  }

  Future<void> _loadScope() async {
    final v = (await SharedPreferences.getInstance()).getString(_scopePrefKey);
    final s = GosuTodayScope.values.where((e) => e.name == v).firstOrNull;
    if (mounted && s != null) setState(() => _saved = s);
  }

  void _setScope(GosuTodayScope s) {
    setState(() => _saved = s);
    unawaited(
      SharedPreferences.getInstance().then(
        (p) => p.setString(_scopePrefKey, s.name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final today = todayYmdSeoul();
    final async = ref.watch(gosuTodayDeskProvider);
    // 홈페이지 문의 일정은 실패·로딩 중이어도 팔로업 목록은 그대로 보이게 빈 목록으로.
    final siteEvents = gosuTodaySiteEvents(
      ref
              .watch(gosuSiteEventsProvider((addDaysToYmd(today, -14), today)))
              .valueOrNull ??
          const [],
      today,
    );
    final siteById = {
      for (final e in siteEvents)
        '$_sitePrefix${e.site.gosuId}|${e.kind.name}|${e.ymd}': e,
    };
    final accent = AppTokens.gosuAccent(Theme.of(context).colorScheme);
    return async.when(
      data: (rows) {
        // 내 담당이 먼저 보이게 — 미리보기 6칸을 남의 건이 차지하지 않도록.
        final login = ref.watch(authControllerProvider)?.name.trim() ?? '';
        bool mine(String? assignee) =>
            login.isNotEmpty && gosuMatchesAssignee(assignee, login);
        // 남의 건에는 담당자 이름을 붙여 누구 건인지 보이게.
        String owner(String? assignee) {
          final a = assignee?.trim() ?? '';
          return a.isEmpty || mine(a) ? '' : ' · $a';
        }

        final siteItems = [
          for (final entry in siteById.entries)
            HomeTodayActionItem(
              id: entry.key,
              title: entry.value.site.displayName,
              reason:
                  _siteReason(entry.value, today) +
                  owner(entry.value.site.workerName),
              actionLabel: '기록',
              alert: entry.value.ymd.compareTo(today) < 0,
              canCall: looksLikePhoneQuery(entry.value.site.displayPhone),
            ),
        ];
        final mineIds = <String>{
          for (final e in siteById.entries)
            if (mine(e.value.site.workerName)) e.key,
          for (final r in rows)
            if (mine(r.assignedTo)) r.id,
        };
        final ordered = [
          // 오늘 일정(방문 등)이 먼저, 지난 통화는 맨 뒤.
          ...siteItems.where((i) => !i.alert),
          for (final row in rows)
            HomeTodayActionItem(
              id: row.id,
              title: row.displayName,
              reason: () {
                final day = row.followCalendarDateKey;
                final what = day.isEmpty || day == today
                    ? '오늘 팔로업'
                    : '지난 팔로업 $day';
                return what + owner(row.assignedTo);
              }(),
              actionLabel: '팔로업',
              alert: row.followCalendarDateKey.compareTo(today) < 0,
              canCall: looksLikePhoneQuery(row.displayPhone),
            ),
          ...siteItems.where((i) => i.alert),
        ];
        final mineItems = ordered.where((i) => mineIds.contains(i.id)).toList();
        final scope = resolveGosuTodayScope(
          saved: _saved,
          mineCount: mineItems.length,
        );
        final onlyMine = scope == GosuTodayScope.mine;
        final items = onlyMine
            ? mineItems
            : [...mineItems, ...ordered.where((i) => !mineIds.contains(i.id))];
        return HomeTodayActionList(
          items: items,
          accent: accent,
          emptyMessage: onlyMine ? '내 담당 오늘 팔로업·일정이 없습니다' : '오늘 팔로업·일정이 없습니다',
          emptyHint: onlyMine && ordered.isNotEmpty
              ? '「전체」를 누르면 다른 담당자 건 ${ordered.length}건을 볼 수 있습니다.'
              : '접수·팔로우가 생기면 여기에 바로 나옵니다.',
          // 로그인 이름이 없으면 「내 담당」을 가릴 수 없어 전환 칸을 숨긴다.
          trailing: login.isEmpty
              ? null
              : _ScopeSwitch(
                  scope: scope,
                  mineCount: mineItems.length,
                  allCount: ordered.length,
                  accent: accent,
                  onChanged: _setScope,
                ),
          // 지난 팔로업은 '금일 팔로우' 칸에 없다 — 달력(지난 팔로업 바로가기)으로 보낸다.
          moreLabel: '달력에서 전체 보기',
          onTapMore: () => unawaited(_openCalendar(context, ref)),
          onTapItem: (item) {
            final site = siteById[item.id];
            if (site != null) {
              unawaited(_openSite(context, ref, site));
              return;
            }
            unawaited(_openDetail(context, ref, item.id));
          },
          onTapAction: (item) {
            final site = siteById[item.id];
            if (site != null) {
              unawaited(_openSite(context, ref, site));
              return;
            }
            unawaited(_follow(context, ref, rows, item.id));
          },
          onTapPhone: (item) {
            final site = siteById[item.id];
            final row = rows.where((e) => e.id == item.id).firstOrNull;
            final phone = site?.site.customerPhone ?? row?.displayPhone ?? '';
            if (phone.trim().isEmpty) return;
            unawaited(LauncherUtils.makePhoneCall(phone));
          },
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(minHeight: 2),
      ),
      error: (_, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          onTap: () => invalidateGosuHome(ref),
          child: Text(
            '오늘 조치를 불러오지 못했습니다 · 눌러서 다시 시도',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      ),
    );
  }
}

/// 「내 담당 5 · 전체 41」 — 오늘 조치 제목 오른쪽.
class _ScopeSwitch extends StatelessWidget {
  const _ScopeSwitch({
    required this.scope,
    required this.mineCount,
    required this.allCount,
    required this.accent,
    required this.onChanged,
  });

  final GosuTodayScope scope;
  final int mineCount;
  final int allCount;
  final Color accent;
  final ValueChanged<GosuTodayScope> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget chip(GosuTodayScope s, String label) {
      final on = s == scope;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: on ? null : () => onChanged(s),
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: on ? accent : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: on ? Colors.white : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          chip(GosuTodayScope.mine, '내 담당 $mineCount'),
          chip(GosuTodayScope.all, '전체 $allCount'),
        ],
      ),
    );
  }
}

Future<void> _openCalendar(BuildContext context, WidgetRef ref) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GosuCalendarScreen()),
  );
  invalidateGosuHome(ref);
}

Future<void> _openSite(
  BuildContext context,
  WidgetRef ref,
  GosuSiteEvent e,
) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => GosuSiteDetailScreen(initial: e.site),
    ),
  );
  invalidateGosuHome(ref);
}

Future<void> _openDetail(BuildContext context, WidgetRef ref, String id) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => GosuCallDetailScreen(id: id)),
  );
  invalidateGosuHome(ref);
}

Future<void> _follow(
  BuildContext context,
  WidgetRef ref,
  List<GosuSalesCall> rows,
  String id,
) async {
  final row = rows.where((e) => e.id == id).firstOrNull;
  if (row == null) return;
  await showGosuFollowUpSheet(context: context, ref: ref, row: row);
  invalidateGosuHome(ref);
}
