import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/utils/schedule_branch.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_providers.dart';
import 'package:coad_customer_calls/models/general_schedule.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

/// 본사일반·대구지사 일정 알림 한 건 (`schedule_notification_log`).
class ScheduleNotificationLogEntry {
  const ScheduleNotificationLogEntry({
    required this.id,
    required this.action,
    required this.title,
    required this.createdAtUtc,
    this.site,
    this.body,
    this.actorName,
    this.startYmd,
    this.endYmd,
    this.changes = const [],
  });

  final String id;
  final String action;
  final String title;
  final DateTime createdAtUtc;
  final String? site;
  final String? body;
  final String? actorName;
  final String? startYmd;
  final String? endYmd;

  /// 수정 때 바뀐 항목 — `현장: A → B` 형태.
  final List<String> changes;

  static String? _text(Object? v) {
    final s = (v ?? '').toString().trim();
    return s.isEmpty ? null : s;
  }

  factory ScheduleNotificationLogEntry.fromJson(Map<String, dynamic> json) {
    return ScheduleNotificationLogEntry(
      id: json['id'].toString(),
      action: _text(json['action']) ?? '',
      title: _text(json['title']) ?? '일정 알림',
      createdAtUtc:
          parseSupabaseTimestampUtc(json['created_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      site: _text(json['site']),
      body: _text(json['body']),
      actorName: _text(json['actor_name']),
      startYmd: _text(json['start_date']),
      endYmd: _text(json['end_date']),
      changes: [
        if (json['changes'] is List)
          for (final c in json['changes'] as List)
            if (_text(c) != null) _text(c)!,
      ],
    );
  }

  /// 서울 기준 날짜 `yyyy-MM-dd` — 날짜별 묶음용.
  String get seoulYmd => ymdSeoulFromDateTime(createdAtUtc);

  /// 서울 기준 `HH:mm`.
  String get seoulTime => DateFormat(
    'HH:mm',
  ).format(createdAtUtc.toUtc().add(const Duration(hours: 9)));
}

/// 등록·수정·삭제 표시 이름.
String scheduleNotificationActionLabel(String action) => switch (action) {
  'created' => '등록',
  'updated' => '수정',
  'deleted' => '삭제',
  _ => '알림',
};

/// 목록 날짜 머리말 — `오늘`, `어제`, 그 외 `12월 7일 (월)`.
String scheduleNotificationDayLabel(String ymd, {String? todayYmd}) {
  final today = todayYmd ?? todayYmdSeoul();
  if (ymd == today) return '오늘';
  if (ymd == addDaysToYmd(today, -1)) return '어제';
  return formatYmdFlowLabelKo(ymd);
}

/// 최근 순 목록을 서울 날짜별로 묶는다 (입력 순서 유지).
List<(String ymd, List<ScheduleNotificationLogEntry> items)>
groupScheduleNotificationsByDay(List<ScheduleNotificationLogEntry> entries) {
  final groups = <(String, List<ScheduleNotificationLogEntry>)>[];
  for (final e in entries) {
    final ymd = e.seoulYmd;
    if (groups.isNotEmpty && groups.last.$1 == ymd) {
      groups.last.$2.add(e);
    } else {
      groups.add((ymd, [e]));
    }
  }
  return groups;
}

String _periodLabel(String start, String end) => end.isEmpty || end == start
    ? formatYmdFlowLabelKo(start)
    : formatMonthDayRangeKo(start, end);

String _modelsLabel(List<ScheduleModelEntry> models, String? modelName) {
  final named = models.where((m) => m.name.trim().isNotEmpty).toList();
  if (named.isEmpty) return (modelName ?? '').trim();
  return named
      .map(
        (m) =>
            m.quantity > 1 ? '${m.name.trim()} ×${m.quantity}' : m.name.trim(),
      )
      .join(', ');
}

String _outsourceLabel(GeneralScheduleRecord r) {
  if (!r.outsourced) return '자체 시공';
  final team = r.outsourceTeam.trim();
  final cost = r.outsourceCost;
  return [
    team.isEmpty ? '외주' : '외주 $team',
    if (cost != null) '${NumberFormat('#,###').format(cost)}원',
  ].join(' ');
}

/// 일정 수정 전·후를 비교해 바뀐 항목만 `항목: 전 → 후` 로 돌려준다.
/// 알림 내역에 「누가 무엇을 바꿨는지」 남기는 용도.
List<String> describeScheduleChanges(
  GeneralScheduleRecord before,
  GeneralScheduleRecord after,
) {
  final out = <String>[];
  void add(String label, String a, String b) {
    final from = a.trim().isEmpty ? '없음' : a.trim();
    final to = b.trim().isEmpty ? '없음' : b.trim();
    if (from != to) out.add('$label: $from → $to');
  }

  add('현장', before.site, after.site);
  add(
    '기간',
    _periodLabel(before.start, before.endDate),
    _periodLabel(after.start, after.endDate),
  );
  add('문 종류', before.doorTypes.join(', '), after.doorTypes.join(', '));
  add(
    '모델',
    _modelsLabel(before.models, before.modelName),
    _modelsLabel(after.models, after.modelName),
  );
  add('시공', _outsourceLabel(before), _outsourceLabel(after));
  if (!before.outsourced && !after.outsourced) {
    add('투입 칸', '${before.slots.length}칸', '${after.slots.length}칸');
  }
  return out;
}

/// 최근 알림 내역 (지사별).
final scheduleNotificationLogProvider = FutureProvider.autoDispose
    .family<List<ScheduleNotificationLogEntry>, ScheduleBranch>((
      ref,
      branch,
    ) async {
      final repo = ref.watch(scheduleRepositoryProvider(branch));
      return repo.fetchNotificationLog();
    });

/// 일정 탭 → 「알림 내역」 화면.
class ScheduleNotificationHistoryScreen extends ConsumerWidget {
  const ScheduleNotificationHistoryScreen({super.key, required this.branch});

  final ScheduleBranch branch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(scheduleNotificationLogProvider(branch));
    Future<void> refresh() =>
        ref.refresh(scheduleNotificationLogProvider(branch).future);

    return Scaffold(
      appBar: AppBar(title: Text('${branch.title} 알림 내역')),
      body: async.when(
        loading: () => const AppLoading(message: '알림 내역을 불러오는 중…'),
        error: (e, _) => AppErrorState(
          message: '알림 내역을 불러오지 못했습니다.\n${koreanErrorMessage(e)}',
          onRetry: () =>
              ref.invalidate(scheduleNotificationLogProvider(branch)),
        ),
        data: (entries) {
          if (entries.isEmpty) {
            return RefreshIndicator(
              onRefresh: refresh,
              child: ListView(
                children: const [
                  SizedBox(height: 120),
                  AppEmpty(
                    icon: Icons.notifications_none_rounded,
                    message: '아직 알림 내역이 없습니다.',
                    detail: '일정이 등록·수정·삭제되면 여기에 쌓입니다.',
                  ),
                ],
              ),
            );
          }
          final groups = groupScheduleNotificationsByDay(entries);
          return RefreshIndicator(
            onRefresh: refresh,
            child: CustomScrollView(
              slivers: [
                for (final (ymd, items) in groups) ...[
                  SliverToBoxAdapter(
                    child: _DayHeader(
                      label: scheduleNotificationDayLabel(ymd),
                      count: items.length,
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverList.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) =>
                          _NotificationTile(entry: items[i]),
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 32)),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Text(
        '$label  $count건',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _NotificationTile extends StatefulWidget {
  const _NotificationTile({required this.entry});

  final ScheduleNotificationLogEntry entry;

  @override
  State<_NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends State<_NotificationTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final e = widget.entry;
    final tone = switch (e.action) {
      'created' => AppTokens.success(scheme),
      'deleted' => scheme.error,
      _ => AppTokens.info(scheme),
    };
    final body = e.body ?? '';
    final bodyLines = body.split('\n').length;
    final canExpand = bodyLines > 2 || body.length > 80;
    final site = e.site ?? '현장 미입력';

    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canExpand ? () => setState(() => _expanded = !_expanded) : null,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: tone),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tone.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              scheduleNotificationActionLabel(e.action),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: tone,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              site,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            e.seoulTime,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (e.actorName != null || e.startYmd != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (e.actorName != null) e.actorName!,
                            if (e.startYmd != null)
                              e.endYmd != null && e.endYmd != e.startYmd
                                  ? formatMonthDayRangeKo(
                                      e.startYmd!,
                                      e.endYmd!,
                                    )
                                  : formatYmdFlowLabelKo(e.startYmd!),
                          ].join(' · '),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (e.changes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        for (final c in e.changes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              c,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.35,
                                fontWeight: FontWeight.w700,
                                color: tone,
                              ),
                            ),
                          ),
                      ],
                      if (body.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        AnimatedSize(
                          duration: AppTokens.normal,
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: Text(
                            body,
                            maxLines: _expanded ? null : 2,
                            overflow: _expanded
                                ? TextOverflow.visible
                                : TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: scheme.onSurface.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                        if (canExpand)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              _expanded ? '접기' : '전체 보기',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
