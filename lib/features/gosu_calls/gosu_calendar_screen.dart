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

/// 홈페이지 문의(고수 동기화 `gosu_sites`) 일정 종류.
enum _SiteKind {
  visit('방문', Color(0xFFEA580C)),
  measure('실측', Color(0xFF7C3AED)),
  install('설치', Color(0xFF2563EB)),
  tentative('임시시공', Color(0xFF64748B)),
  call('통화', Color(0xFF0D9488));

  const _SiteKind(this.label, this.color);
  final String label;
  final Color color;
}

/// 홈페이지 문의 한 건의 하루 일정 (방문·정밀실측·설치·다음 통화).
class _SiteEvent {
  const _SiteEvent(this.kind, this.site, this.ymd, this.time);
  final _SiteKind kind;
  final GosuSite site;
  final String ymd;

  /// 'HH:mm' (시간이 없으면 null)
  final String? time;
}

String? _kstTime(DateTime t) {
  final k = t.toUtc().add(const Duration(hours: 9));
  if (k.hour == 0 && k.minute == 0) return null;
  return '${k.hour.toString().padLeft(2, '0')}:${k.minute.toString().padLeft(2, '0')}';
}

/// 계약 이후 단계 — 설치·정밀실측은 이 단계 건만 (실측완료 등에 남은 예전 설치일은 재견적 건).
const _afterContract = {'계약완료', '잔금결제대기', '설치완료'};

/// 고수 동기화 결과 → 달력 일정. coad-gosu-followup 웹 달력(`app/calendar/page.tsx`)과 같은 규칙.
/// - 방문: 고수 방문예정일 (접수중은 고객 희망일일 수 있어 뺌) + 접수중 건에 앱에서 '방문 예정 …' 으로 적은 날
/// - 설치·실측: 계약 이후 단계만. 고수 설치일이 없으면 영업 임시 시공일
/// - 통화: 다음 통화 예정일 (설치완료·취소 제외)
/// 취소 건은 모두 뺀다.
List<_SiteEvent> _siteEventsFrom({
  required List<GosuSite> visits,
  required List<GosuSite> receiving,
  required List<GosuSite> measures,
  required List<GosuSite> installs,
  required List<GosuSite> tentatives,
  required List<GosuSite> nextCalls,
  required String fromYmd,
  required String toYmdInclusive,
}) {
  final out = <_SiteEvent>[];
  final seen = <String>{};
  bool inRange(String d) =>
      d.compareTo(fromYmd) >= 0 && d.compareTo(toYmdInclusive) <= 0;
  void add(_SiteKind k, GosuSite s, String ymd, String? time) {
    if (s.workerStatus == kGosuSiteCanceled || !inRange(ymd)) return;
    if (!seen.add('${k.name}|${s.gosuId}|$ymd')) return;
    out.add(_SiteEvent(k, s, ymd, time));
  }

  for (final s in visits) {
    final at = s.onsiteAt;
    if (at == null || s.workerStatus == kGosuSiteReceiving) continue;
    add(_SiteKind.visit, s, gosuKstDay(at), _kstTime(at));
  }
  for (final s in receiving) {
    final plan = parseGosuVisitPlan(s.lastNextAction, s.lastFollowupAt);
    if (plan != null) add(_SiteKind.visit, s, plan.day, plan.time);
  }
  for (final s in measures) {
    final at = s.measuredAt;
    if (at == null || !_afterContract.contains(s.workerStatus)) continue;
    add(_SiteKind.measure, s, gosuKstDay(at), _kstTime(at));
  }
  for (final s in installs) {
    final at = s.installedAt;
    if (at == null || !_afterContract.contains(s.workerStatus)) continue;
    add(_SiteKind.install, s, gosuKstDay(at), _kstTime(at));
  }
  for (final s in tentatives) {
    final raw = s.lastTentativeInstallAt ?? '';
    if (s.installedAt != null || raw.length < 10) continue;
    add(_SiteKind.tentative, s, raw.substring(0, 10), null);
  }
  for (final s in nextCalls) {
    final raw = s.lastNextActionAt ?? '';
    if (raw.length < 10 || s.workerStatus == '설치완료') continue;
    add(_SiteKind.call, s, raw.substring(0, 10), null);
  }
  out.sort((a, b) {
    final d = a.ymd.compareTo(b.ymd);
    if (d != 0) return d;
    return (a.time ?? '99').compareTo(b.time ?? '99');
  });
  return out;
}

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
  List<_SiteEvent> _siteEvents = [];
  String? _loadedFrom;
  String? _loadedTo;
  bool _loading = true;
  Object? _error;
  int _generation = 0;

  String _assignee = kGosuAllAssignees;

  /// 담당자 칩을 직접 고른 뒤에는 로그인 담당자로 되돌리지 않는다.
  bool _userPickedAssignee = false;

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
    if (!force && covered) return;

    final gen = ++_generation;
    if (_rows.isEmpty && _loadedFrom == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final repo = ref.read(gosuSalesCallsRepositoryProvider);
      final siteEventsFuture = _loadSiteEvents(range.$1, range.$2);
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
        _applyDefaultAssignee();
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// 홈페이지 문의 일정. 실패해도 팔로업 달력은 그대로 보이게 빈 목록.
  Future<List<_SiteEvent>> _loadSiteEvents(String from, String to) async {
    try {
      final repo = ref.read(gosuSitesRepositoryProvider);
      // 한 종류가 실패해도 나머지 일정은 보이게 각각 빈 목록으로 받는다.
      Future<List<GosuSite>> safe(Future<List<GosuSite>> f) =>
          f.catchError((Object e) {
            debugPrint('gosu calendar: 홈페이지 문의 일정 일부 실패 $e');
            return <GosuSite>[];
          });
      final r = await Future.wait([
        safe(repo.fetchDateBetween('onsite_at', from, to)),
        safe(repo.fetchReceiving()),
        safe(repo.fetchDateBetween('measured_at', from, to)),
        safe(repo.fetchDateBetween('installed_at', from, to)),
        safe(repo.fetchYmdBetween('last_tentative_install_at', from, to)),
        safe(repo.fetchYmdBetween('last_next_action_at', from, to)),
      ]);
      return _siteEventsFrom(
        visits: r[0],
        receiving: r[1],
        measures: r[2],
        installs: r[3],
        tentatives: r[4],
        nextCalls: r[5],
        fromYmd: from,
        toYmdInclusive: to,
      );
    } catch (e) {
      debugPrint('gosu calendar: 홈페이지 문의 일정 불러오기 실패 $e');
      return _siteEvents;
    }
  }

  Future<void> _refresh() async {
    await _load(force: true);
    ref.invalidate(gosuHomeCountsProvider);
  }

  /// 로그인한 사람 이름으로 된 예정 건이 있으면 그 사람부터 보여준다.
  void _applyDefaultAssignee() {
    if (_userPickedAssignee) return;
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

  List<_SiteEvent> _sitesForDay(String ymd) => _siteEvents
      .where(
        (e) =>
            e.ymd == ymd && gosuMatchesAssignee(e.site.workerName, _assignee),
      )
      .toList();

  // ---- 이동 ----

  void _setFormat(CalendarFormat format) {
    HapticFeedback.selectionClick();
    final today = _parse(todayYmdSeoul());
    setState(() {
      _format = format;
      _focused = today;
      _selected = today;
    });
    if (format == CalendarFormat.week) {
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

  Future<void> _openDay(String ymd) {
    if (_sitesForDay(ymd).isNotEmpty) return _openDaySheet(ymd);
    return _openFollowDay(ymd);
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
                  _sheetHeader('전화 접수 팔로업 ${follows.length}건', accent),
                  for (final r in follows) ...[
                    _dayTile(
                      scheme,
                      accent,
                      r,
                      onOpen: () {
                        Navigator.of(sheetContext).pop();
                        _openDetail(r);
                      },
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
    _SiteEvent e, {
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
              Container(
                width: 40,
                padding: const EdgeInsets.symmetric(vertical: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: e.kind.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  e.kind.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w900,
                    color: e.kind.color,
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

  Future<void> _followUp(GosuSalesCall row) async {
    final saved = await showGosuFollowUpSheet(
      context: context,
      ref: ref,
      row: row,
    );
    if (saved != null && mounted) unawaited(_refresh());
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
          Row(
            children: [
              Expanded(
                child: _shortcut(
                  icon: Icons.today_rounded,
                  label: '오늘 팔로업',
                  count: _forDay(today).length,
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
            height: 36,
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
              // 좁은 폰·큰 글씨에서도 '오늘 팔로업 N건'이 잘리거나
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
      height: 36,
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
    final countColor = isPast ? _overdueColor : accent;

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
      for (final k in _SiteKind.values) {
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
              if (rows.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    isPast ? '지연 ${rows.length}건' : '${rows.length}건',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      color: countColor,
                    ),
                  ),
                ),
              Expanded(
                child: chips.isEmpty
                    ? Text(
                        '일정 없음',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const ClampingScrollPhysics(),
                        child: Row(
                          children: [
                            for (final chip in chips)
                              Container(
                                margin: const EdgeInsets.only(right: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: chip.$2.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: chip.$2.withValues(alpha: 0.28),
                                  ),
                                ),
                                child: Text(
                                  chip.$1,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: chip.$2,
                                    height: 1.1,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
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
                final count = _forDay(ymd).length;
                final siteKinds = _sitesForDay(ymd).map((e) => e.kind).toSet();
                final dots = siteKinds.isEmpty
                    ? null
                    : Positioned(
                        left: 3,
                        bottom: 3,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final k in _SiteKind.values)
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
                final past = ymd.compareTo(today) < 0;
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
                onPressed: () => _followUp(row),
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
