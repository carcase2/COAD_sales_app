import 'dart:async';

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/launcher_utils.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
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

final gosuTodayDeskProvider = FutureProvider<List<GosuSalesCall>>((ref) async {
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

class GosuTodayDeskHost extends ConsumerWidget {
  const GosuTodayDeskHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
        final siteItems = [
          for (final entry in siteById.entries)
            HomeTodayActionItem(
              id: entry.key,
              title: entry.value.site.displayName,
              reason: _siteReason(entry.value, today),
              actionLabel: '기록',
              alert: entry.value.ymd.compareTo(today) < 0,
              canCall: looksLikePhoneQuery(entry.value.site.displayPhone),
            ),
        ];
        final items = [
          // 오늘 일정(방문 등)이 먼저, 지난 통화는 맨 뒤.
          ...siteItems.where((i) => !i.alert),
          for (final row in rows)
            HomeTodayActionItem(
              id: row.id,
              title: row.displayName,
              reason: () {
                final day = row.followCalendarDateKey;
                if (day.isEmpty || day == today) return '오늘 팔로업';
                return '지난 팔로업 $day';
              }(),
              actionLabel: '팔로업',
              alert: row.followCalendarDateKey.compareTo(today) < 0,
              canCall: looksLikePhoneQuery(row.displayPhone),
            ),
          ...siteItems.where((i) => i.alert),
        ];
        return HomeTodayActionList(
          items: items,
          accent: accent,
          emptyMessage: '오늘 팔로업·일정이 없습니다',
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
      error: (_, _) => const SizedBox.shrink(),
    );
  }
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
  ref.invalidate(gosuSiteEventsProvider);
}

Future<void> _openDetail(BuildContext context, WidgetRef ref, String id) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => GosuCallDetailScreen(id: id)),
  );
  ref.invalidate(gosuTodayDeskProvider);
  ref.invalidate(gosuHomeCountsProvider);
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
  ref.invalidate(gosuTodayDeskProvider);
  ref.invalidate(gosuHomeCountsProvider);
}
