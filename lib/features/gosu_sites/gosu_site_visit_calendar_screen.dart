import 'dart:async';

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_schedule.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

/// 종류 칩을 길게 눌렀을 때 보이는 설명.
String _kindDesc(GosuSiteEventKind k) => switch (k) {
  GosuSiteEventKind.visit => '고수 방문 예정일 · 접수중 건은 앱에 적은 방문 예정일',
  GosuSiteEventKind.measure => '계약 후 정밀실측일',
  GosuSiteEventKind.install => '계약 후 설치일',
  GosuSiteEventKind.tentative => '고수 설치일이 없을 때 영업 임시 시공일',
  GosuSiteEventKind.call => '다음 통화 예정일',
};

/// 홈페이지 문의(고수) 달력 — 방문 · 실측 · 설치 · 임시시공 · 통화.
/// 일정 규칙·색은 자동문의고수 달력과 같다 ([loadGosuSiteEvents]).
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
  List<GosuSiteEvent> _events = [];
  final Set<GosuSiteEventKind> _kinds = GosuSiteEventKind.values.toSet();
  bool _loading = true;
  bool _loadedOnce = false;
  Object? _error;

  /// 달력은 보이지만 일부·이번 달을 못 불러왔을 때 안내.
  String? _notice;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _focused = DateTime.parse(todayYmdSeoul());
    _selected = _focused;
    _load();
  }

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 'M/d(요일)'
  String _dayLabel(DateTime d) =>
      '${d.month}/${d.day}(${const ['월', '화', '수', '목', '금', '토', '일'][d.weekday - 1]})';

  Future<void> _load() async {
    // 늦게 온 이전 달 응답이 새 달 화면을 덮지 않게.
    final gen = ++_generation;
    // 달을 넘길 때는 기존 목록을 그대로 두고 위에 얇은 진행 표시만.
    setState(() {
      _loading = true;
      _error = null;
    });
    // 달력 칸에 보이는 앞뒤 달 날짜까지 — 앞뒤 1주.
    final from = addDaysToYmd(
      _ymd(DateTime(_focused.year, _focused.month, 1)),
      -7,
    );
    final to = addDaysToYmd(
      _ymd(DateTime(_focused.year, _focused.month + 1, 0)),
      7,
    );
    var partial = false;
    try {
      final events = await loadGosuSiteEvents(
        ref.read(gosuSitesRepositoryProvider),
        from,
        to,
        onPartialFailure: () => partial = true,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _events = events;
        _loading = false;
        _loadedOnce = true;
        _notice = partial ? '일정 일부를 불러오지 못했습니다.' : null;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
        if (_loadedOnce) _notice = '이 기간 일정을 불러오지 못했습니다.';
      });
    }
  }

  List<GosuSiteEvent> _forDay(DateTime day) {
    final ymd = _ymd(day);
    return _events
        .where((e) => _kinds.contains(e.kind) && e.ymd == ymd)
        .toList();
  }

  Future<void> _openSite(GosuSite site) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GosuSiteDetailScreen(initial: site),
      ),
    );
    // 상세에서 일정·상태를 바꿨을 수 있다.
    if (mounted) unawaited(_load());
  }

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
        titleTextStyle: Theme.of(
          context,
        ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 6,
              children: [
                for (final k in GosuSiteEventKind.values)
                  Tooltip(
                    message: _kindDesc(k),
                    child: FilterChip(
                      label: Text(k.label),
                      // 5종이 좁은 폰에서 두 줄을 넘기지 않게 체크 표시 없이 색으로만.
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      avatar: Center(
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: k.color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      selected: _kinds.contains(k),
                      selectedColor: k.color.withValues(alpha: 0.2),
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
          if (_notice != null)
            InkWell(
              onTap: _load,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  '$_notice 눌러서 다시 시도',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: scheme.error,
                  ),
                ),
              ),
            ),
          TableCalendar<GosuSiteEvent>(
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
            calendarBuilders: CalendarBuilders<GosuSiteEvent>(
              markerBuilder: (context, day, events) {
                if (events.isEmpty) return null;
                final kinds = events.map((e) => e.kind).toSet();
                return Positioned(
                  bottom: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final k in GosuSiteEventKind.values)
                        if (kinds.contains(k))
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(
                              color: k.color,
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
          // 달을 넘겨 다시 불러오는 동안 — 목록은 그대로 두고 얇게만 표시.
          _loading && _loadedOnce
              ? const LinearProgressIndicator(minHeight: 2)
              : const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${_dayLabel(_selected)} · ${dayRows.length}건',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ),
          Expanded(
            child: !_loadedOnce && _loading
                ? const AppLoading(message: '일정을 불러오는 중…')
                : !_loadedOnce && _error != null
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
                      return ListTile(
                        tileColor: scheme.surfaceContainerHighest.withValues(
                          alpha: 0.45,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        leading: CircleAvatar(
                          radius: 22,
                          backgroundColor: e.kind.color.withValues(alpha: 0.15),
                          // '임시시공'·큰 글씨에서도 원 밖으로 넘치지 않게 줄여서 맞춘다.
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                e.kind.label,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  color: e.kind.color,
                                ),
                              ),
                            ),
                          ),
                        ),
                        title: Text(
                          '${e.time == null ? '' : '${e.time} · '}${s.displayName}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${gosuSiteRegion(s)} · ${s.productLabel}\n담당 ${s.workerName ?? '미배정'} · ${gosuStageLabel(s)}',
                        ),
                        isThreeLine: true,
                        onTap: () => _openSite(s),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
