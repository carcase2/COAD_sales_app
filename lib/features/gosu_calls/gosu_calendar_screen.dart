import 'dart:async';

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/utils/launcher_utils.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_assignee_picker.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_list_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_follow_up_sheet.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_schedule.dart';
import 'package:coad_customer_calls/features/home/home_providers.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

const _overdueColor = Color(0xFFDC2626);

/// 자동문의고수 달력 — 영업부 팔로우 달력과 같은 구성
/// (오늘 바로가기 · 담당자 칩 · 주간 보드/월간 달력).
/// 전화 접수 팔로업 + 홈페이지 문의(고수 동기화) 방문·정밀실측·설치·다음 통화.
class GosuCalendarScreen extends ConsumerStatefulWidget {
  const GosuCalendarScreen({
    super.key,
    this.embedded = false,
    this.initialYmd,
    this.initialFormat = CalendarFormat.week,
  });

  /// 홈 달력 탭에 넣을 때 AppBar 없이 본문만.
  final bool embedded;

  /// 처음 보여줄 날짜 (없으면 오늘).
  final String? initialYmd;

  final CalendarFormat initialFormat;

  static const String routeName = 'GosuFollowCalendar';

  @override
  ConsumerState<GosuCalendarScreen> createState() => _GosuCalendarScreenState();
}

class _GosuCalendarScreenState extends ConsumerState<GosuCalendarScreen> {
  static final DateTime _weekEpochMonday = DateTime(2020, 1, 6);

  late CalendarFormat _format;
  late DateTime _focused;
  late DateTime _selected;
  PageController? _weekPageController;
  int _weekPageIndex = 0;

  List<GosuSalesCall> _rows = [];
  List<GosuSalesCall> _overdue = [];

  /// 홈페이지 문의(고수 동기화) 방문·실측·설치·통화 일정.
  List<GosuSiteEvent> _siteEvents = [];
  String? _loadedFrom;
  String? _loadedTo;
  bool _loading = true;
  Object? _error;

  /// 달력은 보이지만 일부를 못 불러왔을 때 위에 띄우는 안내.
  String? _loadNotice;
  int _generation = 0;

  String _assignee = kGosuAllAssignees;

  /// 담당자 칩을 직접 고른 뒤에는 로그인 담당자로 되돌리지 않는다.
  bool _userPickedAssignee = false;

  /// 기본 담당자는 첫 로드에서 한 번만 정한다 — 주·월을 넘길 때마다 필터가 바뀌지 않게.
  bool _defaultAssigneeDecided = false;

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat == CalendarFormat.month
        ? CalendarFormat.month
        : CalendarFormat.week;
    _focused = _parse(widget.initialYmd ?? todayYmdSeoul());
    _selected = _focused;
    if (_format == CalendarFormat.week) _initWeekPageController();
    _load(force: true);
  }

  @override
  void dispose() {
    _weekPageController?.dispose();
    super.dispose();
  }

  // ---- 날짜 ----

  DateTime _parse(String ymd) {
    final d = DateTime.tryParse(ymd.length >= 10 ? ymd.substring(0, 10) : ymd);
    final base = d ?? DateTime.now();
    return DateTime(base.year, base.month, base.day);
  }

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String get _focusedYmd => _ymd(_focused);

  String _weekdayKo(int weekday) =>
      const ['월', '화', '수', '목', '금', '토', '일'][(weekday - 1).clamp(0, 6)];

  int _weekPageIndexFromMonday(String monYmd) =>
      (_parse(monYmd).difference(_weekEpochMonday).inHours / 24).round() ~/ 7;

  String _mondayFromWeekPageIndex(int index) =>
      addDaysToYmd(_ymd(_weekEpochMonday), index * 7);

  void _initWeekPageController() {
    _weekPageIndex = _weekPageIndexFromMonday(
      seoulWeekRangeContaining(_focusedYmd).$1,
    );
    _weekPageController?.dispose();
    _weekPageController = PageController(initialPage: _weekPageIndex);
  }

  /// 보이는 구간 앞뒤 1주까지 — 주 넘김·월 달력의 앞뒤 달 칸에 건수가 비지 않게.
  (String, String) _visibleRange() {
    final base = _format == CalendarFormat.month
        ? seoulMonthRangeContaining(_focusedYmd)
        : seoulWeekRangeContaining(_focusedYmd);
    return (addDaysToYmd(base.$1, -7), addDaysToYmd(base.$2, 7));
  }

  // ---- 데이터 ----

  Future<void> _load({bool force = false}) async {
    final range = _visibleRange();
    final covered =
        _loadedFrom != null &&
        _loadedTo != null &&
        _loadedFrom!.compareTo(range.$1) <= 0 &&
        _loadedTo!.compareTo(range.$2) >= 0;
    if (!force && covered) {
      // 이미 가진 구간으로 돌아왔다 — 아직 오고 있는 다른 구간 응답이 화면을 덮지 않게 버린다.
      _generation++;
      return;
    }

    final gen = ++_generation;
    var sitePartial = false;
    if (_rows.isEmpty && _loadedFrom == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final repo = ref.read(gosuSalesCallsRepositoryProvider);
      final siteEventsFuture = _loadSiteEvents(
        range.$1,
        range.$2,
        onPartialFailure: () => sitePartial = true,
      );
      final results = await Future.wait([
        repo.fetchScheduledForCalendar(
          fromYmd: range.$1,
          toYmdInclusive: range.$2,
        ),
        repo.fetchOverdueFollowUps(),
      ]);
      final siteEvents = await siteEventsFuture;
      if (!mounted || gen != _generation) return;
      setState(() {
        _rows = results[0];
        _overdue = results[1];
        _siteEvents = siteEvents;
        _loadedFrom = range.$1;
        _loadedTo = range.$2;
        _loading = false;
        _error = null;
        _loadNotice = sitePartial ? '홈페이지 문의 일정 일부를 불러오지 못했습니다.' : null;
        _applyDefaultAssignee();
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
        // 이미 보이던 달력이 있으면 그대로 두고 안내만 띄운다.
        if (_loadedFrom != null) _loadNotice = '이 기간 일정을 불러오지 못했습니다.';
      });
    }
  }

  /// 홈페이지 문의 일정. 실패해도 팔로업 달력은 그대로 보이게 직전 목록.
  Future<List<GosuSiteEvent>> _loadSiteEvents(
    String from,
    String to, {
    required void Function() onPartialFailure,
  }) async {
    try {
      return await loadGosuSiteEvents(
        ref.read(gosuSitesRepositoryProvider),
        from,
        to,
        onPartialFailure: onPartialFailure,
      );
    } catch (e) {
      debugPrint('gosu calendar: 홈페이지 문의 일정 불러오기 실패 $e');
      onPartialFailure();
      return _siteEvents;
    }
  }

  Future<void> _refresh() async {
    await _load(force: true);
    if (!mounted) return;
    ref.invalidate(gosuHomeCountsProvider);
  }

  /// 로그인한 사람 이름으로 된 예정 건이 있으면 그 사람부터 보여준다.
  void _applyDefaultAssignee() {
    if (_userPickedAssignee || _defaultAssigneeDecided) return;
    _defaultAssigneeDecided = true;
    final login = ref.read(authControllerProvider)?.name;
    _assignee = gosuDefaultAssignee(login, _assigneeCounts);
  }

  Map<String, int> get _assigneeCounts => gosuAssigneeCounts([
    ...[..._rows, ..._overdueOutsideRows].map((r) => r.assignedTo),
    ..._siteEvents.map((e) => e.site.workerName),
  ]);

  /// 지난 건 중 지금 불러온 구간(_rows)에 없는 것만 — 담당자 건수 중복 방지.
  Iterable<GosuSalesCall> get _overdueOutsideRows {
    final ids = {for (final r in _rows) r.id};
    return _overdue.where((r) => !ids.contains(r.id));
  }

  bool _matches(GosuSalesCall r) =>
      gosuMatchesAssignee(r.assignedTo, _assignee);

  List<GosuSalesCall> _forDay(String ymd) => _rows
      .where((r) => r.followCalendarDateKey == ymd && _matches(r))
      .toList();

  int get _overdueCount => _overdue.where(_matches).length;

  List<GosuSiteEvent> _sitesForDay(String ymd) => _siteEvents
      .where(
        (e) =>
            e.ymd == ymd && gosuMatchesAssignee(e.site.workerName, _assignee),
      )
      .toList();

  /// 하루 일정 수 — 전화 팔로업 + 홈페이지 문의.
  int _dayTotal(String ymd) => _forDay(ymd).length + _sitesForDay(ymd).length;

  // ---- 이동 ----

  void _setFormat(CalendarFormat format) {
    HapticFeedback.selectionClick();
    final today = _parse(todayYmdSeoul());
    final controller = _weekPageController;
    final stayWeek =
        format == CalendarFormat.week &&
        _format == CalendarFormat.week &&
        controller != null &&
        controller.hasClients;
    // 같은 형식 = '이번주/이번달' → 오늘로. 주간↔월간 전환은 보던 날짜를 그대로 둔다.
    // 고른 날짜가 보던 주·달 안에 있으면 그 날짜, 아니면 보던 주·달의 기준일.
    var anchor = today;
    if (format != _format) {
      final selectedVisible = _format == CalendarFormat.week
          ? seoulWeekRangeContaining(_ymd(_selected)).$1 ==
                seoulWeekRangeContaining(_focusedYmd).$1
          : _selected.year == _focused.year &&
                _selected.month == _focused.month;
      anchor = selectedVisible ? _selected : _focused;
    }
    setState(() {
      _format = format;
      _focused = anchor;
      _selected = anchor;
    });
    if (stayWeek) {
      // '이번주': 붙어 있는 PageView 는 컨트롤러를 갈아 끼워도 페이지가 안 바뀐다 — 직접 옮긴다.
      _weekPageIndex = _weekPageIndexFromMonday(
        seoulWeekRangeContaining(_focusedYmd).$1,
      );
      controller.jumpToPage(_weekPageIndex);
    } else if (format == CalendarFormat.week) {
      _initWeekPageController();
    } else {
      _weekPageController?.dispose();
      _weekPageController = null;
    }
    _load();
  }

  void _shiftWeek(int dir) {
    final controller = _weekPageController;
    if (controller == null || !controller.hasClients) return;
    HapticFeedback.selectionClick();
    controller.animateToPage(
      _weekPageIndex + dir,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openList({
    required String title,
    String? fromYmd,
    String? toYmdInclusive,
  }) async {
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GosuCallListScreen(
          mode: GosuListMode.followRange,
          title: title,
          fromYmd: fromYmd,
          toYmdInclusive: toYmdInclusive,
          initialAssignee: _assignee,
        ),
      ),
    );
    if (mounted) unawaited(_refresh());
  }

  /// 일정이 있으면 항상 하루 시트, 없으면 안내만 (빈 목록 화면으로 보내지 않는다).
  Future<void> _openDay(String ymd) async {
    if (_dayTotal(ymd) == 0) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('이 날짜에 일정이 없습니다'),
            duration: Duration(milliseconds: 1500),
          ),
        );
      return;
    }
    await _openDaySheet(ymd);
  }

  Future<void> _openFollowDay(String ymd) {
    final today = todayYmdSeoul();
    return _openList(
      title: ymd == today ? '오늘 팔로업' : '${formatYmdFlowLabelKo(ymd)} 팔로업',
      fromYmd: ymd,
      toYmdInclusive: ymd,
    );
  }

  Future<void> _openOverdue() => _openList(
    title: '지난 팔로업',
    toYmdInclusive: addDaysToYmd(todayYmdSeoul(), -1),
  );

  Future<void> _openSite(GosuSite site) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GosuSiteDetailScreen(initial: site),
      ),
    );
    if (mounted) unawaited(_refresh());
  }

  /// 하루 일정 — 팔로업 + 홈페이지 문의(방문·실측·설치·통화).
  Future<void> _openDaySheet(String ymd) async {
    HapticFeedback.lightImpact();
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final follows = _forDay(ymd);
        final sites = _sitesForDay(ymd);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.75,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(
                  '${formatYmdFlowLabelKo(ymd)} 일정',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 10),
                if (follows.isNotEmpty) ...[
                  Row(
                    children: [
                      Expanded(
                        child: _sheetHeader(
                          '전화 접수 팔로업 ${follows.length}건',
                          accent,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          _openFollowDay(ymd);
                        },
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('목록으로 보기'),
                      ),
                    ],
                  ),
                  for (final r in follows) ...[
                    _dayTile(
                      scheme,
                      accent,
                      r,
                      onOpen: () {
                        Navigator.of(sheetContext).pop();
                        _openDetail(r);
                      },
                      // 시트 목록은 열 때 한 번 만든 것 — 저장하면 닫고 달력을 새로 불러온다.
                      onFollowUp: () => _followUp(r, daySheet: sheetContext),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
                if (sites.isNotEmpty) ...[
                  _sheetHeader(
                    '홈페이지 문의 ${sites.length}건',
                    AppTokens.gosuAccent(scheme),
                  ),
                  for (final e in sites) ...[
                    _siteTile(
                      scheme,
                      e,
                      onOpen: () {
                        Navigator.of(sheetContext).pop();
                        _openSite(e.site);
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sheetHeader(String text, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 6, top: 4),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: color),
    ),
  );

  Widget _siteTile(
    ColorScheme scheme,
    GosuSiteEvent e, {
    required VoidCallback onOpen,
  }) {
    final s = e.site;
    final sub = [
      gosuSiteRegion(s),
      if (s.productLabel != '-') s.productLabel,
      '담당 ${s.workerName ?? kGosuNoAssignee}',
    ].join(' · ');
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
          child: Row(
            children: [
              // '임시시공' 도 한 줄 — 최소 폭만 두고, 큰 글씨에서는 줄여서 맞춘다.
              Container(
                constraints: const BoxConstraints(minWidth: 40, maxWidth: 64),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: e.kind.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    e.kind.label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: e.kind.color,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${e.time == null ? '' : '${e.time} · '}${s.displayName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (normalizePhoneDigits(s.customerPhone ?? '').length >= 8)
                IconButton(
                  tooltip: '전화',
                  onPressed: () => LauncherUtils.makePhoneCall(s.displayPhone),
                  icon: const Icon(Icons.call_rounded),
                ),
              Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openDetail(GosuSalesCall row) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GosuCallDetailScreen(id: row.id, initial: row),
      ),
    );
    if (mounted) unawaited(_refresh());
  }

  /// [daySheet] 하루 시트 안에서 열었으면 저장 뒤 그 시트를 닫는다 (옛 목록이 남지 않게).
  Future<void> _followUp(GosuSalesCall row, {BuildContext? daySheet}) async {
    final saved = await showGosuFollowUpSheet(
      context: context,
      ref: ref,
      row: row,
    );
    if (saved == null) return;
    if (daySheet != null && daySheet.mounted) Navigator.of(daySheet).pop();
    if (mounted) unawaited(_refresh());
  }

  // ---- 빌드 ----

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final body = _loading
        ? const AppLoading(message: '예정 일정을 불러오는 중…')
        : _error != null && _loadedFrom == null
        ? AppErrorState(message: koreanErrorMessage(_error!), onRetry: _refresh)
        : _buildBody(scheme, accent);
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: const Text('자동문의고수 달력'),
        backgroundColor: accent,
        foregroundColor: Colors.white,
        titleTextStyle: Theme.of(
          context,
        ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
        actions: [
          IconButton(
            tooltip: '새로고침',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(top: false, child: body),
    );
  }

  Widget _buildBody(ColorScheme scheme, Color accent) {
    final counts = _assigneeCounts;
    final login = ref.watch(authControllerProvider)?.name.trim() ?? '';
    final assignees = gosuSortedAssignees(counts, login);
    // 고른 담당자가 이 기간에 0건이어도 칩은 남긴다 — 안 보이는 필터가 걸린 채 빈 달력이 되지 않게.
    if (!assignees.contains(_assignee)) {
      assignees.insert(assignees.isEmpty ? 0 : 1, _assignee);
    }
    // 큰 글씨에서도 칩 글자가 잘리지 않게 (배율 1.0 에서는 36 그대로).
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final individuals = assignees
        .where((a) => a != kGosuAllAssignees && a != kGosuNoAssignee)
        .toList();
    final colorCache = <String, Color>{};
    Color colorFor(String a) => hubAssigneeColor(
      scheme,
      a,
      cache: colorCache,
      orderedAssignees: individuals,
    );
    final today = todayYmdSeoul();
    final overdue = _overdueCount;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loadNotice != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _refresh,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '$_loadNotice 눌러서 다시 시도',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: scheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: _shortcut(
                  icon: Icons.today_rounded,
                  label: '오늘 일정',
                  count: _dayTotal(today),
                  color: accent,
                  onTap: () => _openDay(today),
                ),
              ),
              if (overdue > 0) ...[
                const SizedBox(width: 6),
                Expanded(
                  child: _shortcut(
                    icon: Icons.warning_amber_rounded,
                    label: '지난 팔로업',
                    count: overdue,
                    color: _overdueColor,
                    onTap: _openOverdue,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36 * textScale,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: assignees.length,
              itemBuilder: (context, i) => _assigneeChip(
                scheme,
                assignee: assignees[i],
                count: counts[assignees[i]] ?? 0,
                color: colorFor(assignees[i]),
              ),
            ),
          ),
          const SizedBox(height: 4),
          _buildToolbar(scheme),
          const SizedBox(height: 4),
          _buildLegend(scheme),
          const SizedBox(height: 4),
          Expanded(
            child: _format == CalendarFormat.week
                ? _buildWeekPager(scheme, accent, colorFor)
                : _buildMonth(scheme, accent),
          ),
        ],
      ),
    );
  }

  Widget _shortcut({
    required IconData icon,
    required String label,
    required int count,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 4),
              // 좁은 폰·큰 글씨에서도 '오늘 일정 N건'이 잘리거나
              // Row overflow 가 나지 않게, 넘치면 통째로 줄여서 맞춘다.
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '$count건',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }

  Widget _assigneeChip(
    ColorScheme scheme, {
    required String assignee,
    required int count,
    required Color color,
  }) {
    final selected = _assignee == assignee;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            _assignee = assignee;
            _userPickedAssignee = true;
          });
        },
        child: Container(
          constraints: const BoxConstraints(maxWidth: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.16) : scheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.5)
                  : scheme.outlineVariant.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  assignee,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 색 안내 한 줄 — 홈페이지 문의 종류 색 + 이름 칩 뜻.
  Widget _buildLegend(ColorScheme scheme) {
    final style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: scheme.onSurfaceVariant,
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          for (final k in GosuSiteEventKind.values) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: k.color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 3),
            Text(k.label, style: style),
            const SizedBox(width: 8),
          ],
          Text(
            _format == CalendarFormat.week
                ? '· 이름 칩 = 전화 팔로업 담당자'
                : '· 숫자 = 그날 일정 수',
            style: style,
          ),
        ],
      ),
    );
  }

  /// 주 이동 + 주간/월간 + 이번주/이번달.
  Widget _buildToolbar(ColorScheme scheme) {
    final isWeek = _format == CalendarFormat.week;
    final shortcutColor = isWeek ? Colors.teal : Colors.indigo;
    final week = seoulWeekRangeContaining(_focusedYmd);
    final isThisWeek = week.$1 == seoulWeekRangeContaining(todayYmdSeoul()).$1;
    final rangeLabel = formatWeekRangeFlowLabel(week.$1, week.$2);

    Widget navBtn(IconData icon, VoidCallback onTap) => IconButton(
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      style: IconButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        minimumSize: const Size(30, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );

    Widget chip(String label, Color color, bool selected, VoidCallback onTap) {
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? scheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.4)
                  : scheme.outlineVariant.withValues(alpha: 0.25),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: selected ? color : scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return Container(
      // 큰 글씨에서는 늘어나게 — 고정 높이면 칩 글자가 잘린다.
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          if (isWeek) ...[
            navBtn(Icons.chevron_left_rounded, () => _shiftWeek(-1)),
            // 좁은 폰에서 '금주 12/7~12/13' 이 잘리지 않게 넘치면 줄여서 맞춘다.
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  isThisWeek ? '금주 $rangeLabel' : rangeLabel,
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            navBtn(Icons.chevron_right_rounded, () => _shiftWeek(1)),
          ] else
            const Spacer(),
          chip('주간', Colors.teal, isWeek, () {
            if (!isWeek) _setFormat(CalendarFormat.week);
          }),
          const SizedBox(width: 4),
          chip('월간', Colors.indigo, !isWeek, () {
            if (isWeek) _setFormat(CalendarFormat.month);
          }),
          const SizedBox(width: 4),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _setFormat(_format),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: shortcutColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: shortcutColor.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                isWeek ? '이번주' : '이번달',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: shortcutColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- 주간 ----

  Widget _buildWeekPager(
    ColorScheme scheme,
    Color accent,
    Color Function(String) colorFor,
  ) {
    _weekPageController ??= PageController(initialPage: _weekPageIndex);
    return PageView.builder(
      controller: _weekPageController,
      onPageChanged: (index) {
        if (!mounted || index == _weekPageIndex) return;
        HapticFeedback.selectionClick();
        setState(() {
          _weekPageIndex = index;
          _focused = _parse(_mondayFromWeekPageIndex(index));
          _selected = _focused;
        });
        _load();
      },
      itemBuilder: (context, index) {
        final keys = weekYmdKeysContaining(_mondayFromWeekPageIndex(index));
        final today = todayYmdSeoul();
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            children: [
              for (var i = 0; i < keys.length; i++)
                Expanded(
                  child: _buildWeekDayRow(
                    scheme: scheme,
                    accent: accent,
                    ymd: keys[i],
                    today: today,
                    colorFor: colorFor,
                    showBottomBorder: i < keys.length - 1,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWeekDayRow({
    required ColorScheme scheme,
    required Color accent,
    required String ymd,
    required String today,
    required Color Function(String) colorFor,
    required bool showBottomBorder,
  }) {
    final day = _parse(ymd);
    final rows = _forDay(ymd);
    final sites = _sitesForDay(ymd);
    final isToday = ymd == today;
    final isPast = ymd.compareTo(today) < 0;
    // 건수 = 전화 팔로업 + 홈페이지 문의. '지연' 은 지난 전화 팔로업만.
    final total = rows.length + sites.length;
    final late = isPast && rows.isNotEmpty;
    final countColor = late ? _overdueColor : accent;
    final countLabel = total == 0
        ? null
        : !late
        ? '$total건'
        : sites.isEmpty
        ? '지연 ${rows.length}건'
        : '지연 ${rows.length} · 총 $total건';

    var weekdayColor = scheme.onSurfaceVariant;
    if (day.weekday == DateTime.saturday) weekdayColor = Colors.blueAccent;
    if (day.weekday == DateTime.sunday) weekdayColor = Colors.redAccent;

    // 전체 보기 = 담당자별 건수, 한 명만 볼 때 = 고객 이름.
    final chips = <(String, Color)>[];
    if (_assignee == kGosuAllAssignees) {
      final counts = gosuAssigneeCounts(rows.map((r) => r.assignedTo))
        ..remove(kGosuAllAssignees);
      final sorted = counts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      for (final e in sorted) {
        chips.add(('${e.key} ${e.value}', colorFor(e.key)));
      }
    } else {
      for (final r in rows) {
        chips.add((
          r.displayName,
          isPast ? _overdueColor : colorFor(_assignee),
        ));
      }
    }
    // 홈페이지 문의 일정: 전체 = 종류별 건수, 한 명 = '방문 고객명'.
    if (_assignee == kGosuAllAssignees) {
      for (final k in GosuSiteEventKind.values) {
        final n = sites.where((e) => e.kind == k).length;
        if (n > 0) chips.add(('${k.label} $n', k.color));
      }
    } else {
      for (final e in sites) {
        chips.add(('${e.kind.label} ${e.site.displayName}', e.kind.color));
      }
    }

    return Material(
      color: isToday ? accent.withValues(alpha: 0.10) : Colors.transparent,
      child: InkWell(
        onTap: () => _openDay(ymd),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: isToday ? accent : Colors.transparent,
                width: 4,
              ),
              bottom: showBottomBorder
                  ? BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.22),
                    )
                  : BorderSide.none,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Container(
                width: 84,
                padding: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  border: Border(
                    right: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                // 주간 행 높이가 낮아(≈36px) '오늘' 배지를 날짜 위에 쌓으면
                // 세로 overflow 가 난다 → 날짜 옆에 나란히, 넘치면 함께 축소.
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isToday)
                        Container(
                          margin: const EdgeInsets.only(right: 3),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            '오늘',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              height: 1.1,
                            ),
                          ),
                        ),
                      Text(
                        '${day.month}/${day.day}(${_weekdayKo(day.weekday)})',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: isToday ? accent : weekdayColor,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (countLabel != null)
                Container(
                  constraints: const BoxConstraints(maxWidth: 100),
                  padding: const EdgeInsets.only(right: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      countLabel,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: countColor,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: chips.isEmpty
                    ? Text(
                        '일정 없음',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      )
                    : _weekChips(chips),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _weekChipStyle = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w800,
    height: 1.1,
  );

  /// 주간 행 칩 — 들어가는 만큼만 보이고 나머지는 '+N'.
  /// (가로 스크롤은 잘린 표시가 없고 주 넘김 스와이프를 가로챈다.)
  Widget _weekChips(List<(String, Color)> chips) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final base = DefaultTextStyle.of(context).style.merge(_weekChipStyle);
        final scaler = MediaQuery.textScalerOf(context);
        // 글자 폭 + 안쪽 여백 14 + 테두리 2 + 오른쪽 간격 4 (+ 어림 오차 2).
        double widthOf(String label) {
          final painter = TextPainter(
            text: TextSpan(text: label, style: base),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final w = painter.width;
          painter.dispose();
          return w + 22;
        }

        var shown = 0;
        var used = 0.0;
        for (var i = 0; i < chips.length; i++) {
          final rest = chips.length - i - 1;
          final need =
              widthOf(chips[i].$1) + (rest > 0 ? widthOf('+$rest') : 0);
          if (used + need > constraints.maxWidth) break;
          used += widthOf(chips[i].$1);
          shown++;
        }
        // 첫 칩도 안 들어가면 하나는 말줄임으로라도 보여 준다.
        if (shown == 0) shown = 1;
        final hidden = chips.length - shown;

        Widget chip(String label, Color color, {required bool ellipsis}) {
          return Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: color.withValues(alpha: 0.28)),
            ),
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: ellipsis ? TextOverflow.ellipsis : TextOverflow.clip,
              style: _weekChipStyle.copyWith(color: color),
            ),
          );
        }

        final muted = Theme.of(context).colorScheme.onSurfaceVariant;
        // 폭 어림이 빗나가도 RenderFlex overflow 가 나지 않게 이름 칩은 Flexible.
        return Row(
          children: [
            for (final c in chips.take(shown))
              Flexible(child: chip(c.$1, c.$2, ellipsis: true)),
            if (hidden > 0) chip('+$hidden', muted, ellipsis: false),
          ],
        );
      },
    );
  }

  // ---- 월간 ----

  Widget _dayCell(
    ColorScheme scheme,
    Color accent,
    DateTime day,
    bool outside,
  ) {
    final isToday = _ymd(day) == todayYmdSeoul();
    final isSelected = isSameDay(day, _selected);
    var color = scheme.onSurface;
    if (day.weekday == DateTime.saturday) color = Colors.blueAccent;
    if (day.weekday == DateTime.sunday) color = Colors.redAccent;
    if (outside) color = color.withValues(alpha: 0.4);
    return Center(
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isToday ? accent : null,
          border: isSelected && !isToday
              ? Border.all(color: accent, width: 1.6)
              : null,
        ),
        child: Text(
          '${day.day}',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: isToday || isSelected
                ? FontWeight.w900
                : FontWeight.w600,
            color: isToday ? Colors.white : color,
          ),
        ),
      ),
    );
  }

  Widget _buildMonth(ColorScheme scheme, Color accent) {
    final today = todayYmdSeoul();
    final selectedYmd = _ymd(_selected);
    final selectedRows = _forDay(selectedYmd);
    final selectedSites = _sitesForDay(selectedYmd);
    final total = selectedRows.length + selectedSites.length;
    return Column(
      children: [
        Container(
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.3),
            ),
          ),
          padding: const EdgeInsets.all(4),
          child: TableCalendar<GosuSalesCall>(
            firstDay: DateTime(2020, 1, 1),
            lastDay: DateTime(2035, 12, 31),
            focusedDay: _focused,
            calendarFormat: CalendarFormat.month,
            availableCalendarFormats: const {CalendarFormat.month: '월간'},
            startingDayOfWeek: StartingDayOfWeek.monday,
            locale: 'ko_KR',
            daysOfWeekHeight: 22,
            rowHeight: 38,
            availableGestures: AvailableGestures.horizontalSwipe,
            selectedDayPredicate: (d) => isSameDay(d, _selected),
            headerStyle: HeaderStyle(
              formatButtonVisible: false,
              titleCentered: true,
              headerPadding: const EdgeInsets.symmetric(vertical: 4),
              titleTextStyle: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: scheme.onSurface,
              ),
            ),
            calendarBuilders: CalendarBuilders<GosuSalesCall>(
              dowBuilder: (context, day) {
                var color = scheme.onSurfaceVariant;
                if (day.weekday == DateTime.saturday) color = Colors.blueAccent;
                if (day.weekday == DateTime.sunday) color = Colors.redAccent;
                return Center(
                  child: Text(
                    _weekdayKo(day.weekday),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                );
              },
              defaultBuilder: (_, day, _) =>
                  _dayCell(scheme, accent, day, false),
              outsideBuilder: (_, day, _) =>
                  _dayCell(scheme, accent, day, true),
              todayBuilder: (_, day, _) => _dayCell(scheme, accent, day, false),
              selectedBuilder: (_, day, _) =>
                  _dayCell(scheme, accent, day, false),
              markerBuilder: (context, date, _) {
                final ymd = _ymd(date);
                final phoneCount = _forDay(ymd).length;
                final daySites = _sitesForDay(ymd);
                // 숫자 = 전화 팔로업 + 홈페이지 문의.
                final count = phoneCount + daySites.length;
                final siteKinds = daySites.map((e) => e.kind).toSet();
                final dots = siteKinds.isEmpty
                    ? null
                    : Positioned(
                        left: 3,
                        bottom: 3,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final k in GosuSiteEventKind.values)
                              if (siteKinds.contains(k))
                                Container(
                                  width: 5,
                                  height: 5,
                                  margin: const EdgeInsets.only(right: 1),
                                  decoration: BoxDecoration(
                                    color: k.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                          ],
                        ),
                      );
                if (count <= 0) return dots;
                // 빨강(지연)은 지난 전화 팔로업이 있을 때만.
                final past = ymd.compareTo(today) < 0 && phoneCount > 0;
                final badge = Positioned(
                  right: 2,
                  bottom: 1,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 15),
                    height: 15,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: past ? _overdueColor : accent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        height: 1,
                      ),
                    ),
                  ),
                );
                if (dots == null) return badge;
                return Positioned.fill(child: Stack(children: [dots, badge]));
              },
            ),
            onDaySelected: (selected, focused) {
              HapticFeedback.selectionClick();
              setState(() {
                _selected = selected;
                _focused = focused;
              });
            },
            onPageChanged: (focused) {
              setState(() => _focused = focused);
              _load();
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${formatYmdFlowLabelKo(selectedYmd)} · $total건',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              if (selectedRows.isNotEmpty)
                TextButton(
                  onPressed: () => _openFollowDay(selectedYmd),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('목록으로 보기'),
                ),
            ],
          ),
        ),
        Expanded(
          child: total == 0
              ? const AppEmpty(message: '이 날짜에 예정된 일정이 없습니다.')
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: total,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => i < selectedRows.length
                      ? _dayTile(scheme, accent, selectedRows[i])
                      : _siteTile(
                          scheme,
                          selectedSites[i - selectedRows.length],
                          onOpen: () => _openSite(
                            selectedSites[i - selectedRows.length].site,
                          ),
                        ),
                ),
        ),
      ],
    );
  }

  Widget _dayTile(
    ColorScheme scheme,
    Color accent,
    GosuSalesCall row, {
    VoidCallback? onOpen,
    VoidCallback? onFollowUp,
  }) {
    final phone = row.displayPhone;
    final canCall = normalizePhoneDigits(phone).length >= 8;
    final assignees = formatGosuAssignees(parseGosuAssignees(row.assignedTo));
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onOpen ?? () => _openDetail(row),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (phone.isNotEmpty) phone,
                        if (assignees.isNotEmpty) assignees,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    GosuFollowDueLine(row: row),
                  ],
                ),
              ),
              if (canCall)
                IconButton(
                  tooltip: '전화',
                  onPressed: () => LauncherUtils.makePhoneCall(phone),
                  icon: const Icon(Icons.call_rounded),
                ),
              FilledButton.tonal(
                onPressed: onFollowUp ?? () => _followUp(row),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('팔로업'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
