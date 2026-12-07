import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

/// 달력에 올리는 날짜 종류 (고수 값 그대로)
enum GosuDateKind {
  visit('방문', 'onsite_at', '고수에 등록된 방문 예정일'),
  measure('정밀실측', 'measured_at', '계약 후 정밀실측 (고수 계약완료 건)'),
  install('설치', 'installed_at', '설치일 · 지났으면 설치한 날');

  const GosuDateKind(this.label, this.column, this.desc);
  final String label;
  final String column;
  final String desc;

  DateTime? of(GosuSite s) => switch (this) {
    GosuDateKind.visit => s.onsiteAt,
    GosuDateKind.measure => s.measuredAt,
    GosuDateKind.install => s.installedAt,
  };
}

class _Event {
  const _Event(this.kind, this.site, this.at);
  final GosuDateKind kind;
  final GosuSite site;
  final DateTime at;
}

/// 홈페이지 문의(고수) 달력 — 방문 · 정밀실측 · 설치 (고수 날짜 기준).
class GosuSiteVisitCalendarScreen extends ConsumerStatefulWidget {
  const GosuSiteVisitCalendarScreen({super.key});

  @override
  ConsumerState<GosuSiteVisitCalendarScreen> createState() =>
      _GosuSiteVisitCalendarScreenState();
}

class _GosuSiteVisitCalendarScreenState
    extends ConsumerState<GosuSiteVisitCalendarScreen> {
  late DateTime _focused;
  late DateTime _selected;
  List<_Event> _events = [];
  final Set<GosuDateKind> _kinds = GosuDateKind.values.toSet();
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _focused = DateTime.parse(todayYmdSeoul());
    _selected = _focused;
    _load();
  }

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final from = _ymd(DateTime(_focused.year, _focused.month, 1));
      final to = _ymd(DateTime(_focused.year, _focused.month + 1, 0));
      final repo = ref.read(gosuSitesRepositoryProvider);
      final results = await Future.wait([
        for (final k in GosuDateKind.values)
          repo.fetchDateBetween(k.column, from, to),
      ]);
      final events = <_Event>[];
      for (var i = 0; i < GosuDateKind.values.length; i++) {
        final k = GosuDateKind.values[i];
        for (final s in results[i]) {
          // 취소 건의 예정일은 빼고, 이미 끝난 날짜(설치한 날 등)는 그대로 둔다
          if (s.workerStatus == kGosuSiteCanceled) continue;
          final at = k.of(s);
          if (at != null) events.add(_Event(k, s, at));
        }
      }
      events.sort((a, b) => a.at.compareTo(b.at));
      if (!mounted) return;
      setState(() {
        _events = events;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  List<_Event> _forDay(DateTime day) {
    final ymd = _ymd(day);
    return _events
        .where((e) => _kinds.contains(e.kind) && ymdSeoulFromDateTime(e.at) == ymd)
        .toList();
  }

  Color _color(ColorScheme scheme, GosuDateKind k) => switch (k) {
    GosuDateKind.visit => AppTokens.gosuAccent(scheme),
    GosuDateKind.measure => scheme.tertiary,
    GosuDateKind.install => scheme.primary,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final dayRows = _forDay(_selected);

    return Scaffold(
      appBar: AppBar(
        title: const Text('홈페이지 문의 달력'),
        backgroundColor: accent,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 6,
              children: [
                for (final k in GosuDateKind.values)
                  Tooltip(
                    message: k.desc,
                    child: FilterChip(
                      label: Text(k.label),
                      selected: _kinds.contains(k),
                      selectedColor: _color(scheme, k).withValues(alpha: 0.2),
                      onSelected: (v) => setState(() {
                        if (v) {
                          _kinds.add(k);
                        } else if (_kinds.length > 1) {
                          _kinds.remove(k);
                        }
                      }),
                    ),
                  ),
              ],
            ),
          ),
          TableCalendar<_Event>(
            firstDay: DateTime.utc(2020, 1, 1),
            lastDay: DateTime.utc(2035, 12, 31),
            focusedDay: _focused,
            selectedDayPredicate: (d) => isSameDay(d, _selected),
            eventLoader: _forDay,
            locale: 'ko_KR',
            headerStyle: const HeaderStyle(
              formatButtonVisible: false,
              titleCentered: true,
            ),
            calendarStyle: CalendarStyle(
              selectedDecoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
              ),
              todayDecoration: BoxDecoration(
                color: accent.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
            ),
            calendarBuilders: CalendarBuilders<_Event>(
              markerBuilder: (context, day, events) {
                if (events.isEmpty) return null;
                final kinds = events.map((e) => e.kind).toSet();
                return Positioned(
                  bottom: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final k in GosuDateKind.values)
                        if (kinds.contains(k))
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(
                              color: _color(scheme, k),
                              shape: BoxShape.circle,
                            ),
                          ),
                    ],
                  ),
                );
              },
            ),
            onDaySelected: (selected, focused) => setState(() {
              _selected = selected;
              _focused = focused;
            }),
            onPageChanged: (focused) {
              _focused = focused;
              _load();
            },
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${_ymd(_selected)} · ${dayRows.length}건',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const AppLoading(message: '일정을 불러오는 중…')
                : _error != null
                ? AppErrorState(
                    message: koreanErrorMessage(_error!),
                    onRetry: _load,
                  )
                : dayRows.isEmpty
                ? const AppEmpty(message: '이 날짜에 일정이 없습니다.')
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: dayRows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final e = dayRows[i];
                      final s = e.site;
                      final time = formatSeoulMonthDayTime(e.at).split(' ').last;
                      return ListTile(
                        tileColor: scheme.surfaceContainerHighest.withValues(
                          alpha: 0.45,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        leading: CircleAvatar(
                          radius: 22,
                          backgroundColor: _color(
                            scheme,
                            e.kind,
                          ).withValues(alpha: 0.15),
                          child: Text(
                            e.kind.label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: _color(scheme, e.kind),
                            ),
                          ),
                        ),
                        title: Text(
                          '${time == '00:00' ? '' : '$time · '}${s.displayName}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${gosuSiteRegion(s)} · ${s.productLabel}\n담당 ${s.workerName ?? '미배정'} · ${gosuStageLabel(s)}',
                        ),
                        isThreeLine: true,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => GosuSiteDetailScreen(initial: s),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
