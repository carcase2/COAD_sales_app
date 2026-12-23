import 'dart:async';

import 'package:coad_customer_calls/core/constants/app_meta.dart';
import 'package:coad_customer_calls/core/constants/gosu_appsheet.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/utils/launcher_utils.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/core/widgets/search_highlight_text.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_calendar_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_create_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_choice_chip.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_assignee_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum GosuWorkflowFilter { all, received, inProgress, closed, openFollow }

/// 다음 페이지 요청 결과. stale = 그 사이 새로고침돼 버린 응답, busy = 다른 요청이 진행 중.
enum _MoreResult { ok, failed, stale, busy }

class GosuCallListScreen extends ConsumerStatefulWidget {
  const GosuCallListScreen({
    super.key,
    required this.mode,
    this.title,
    this.fromYmd,
    this.toYmdInclusive,
    this.assigneeStart = GosuAssigneeStart.all,
    this.initialAssignee,
  });

  /// 달력에서 고른 담당자를 그대로 이어받는다 ('전체'·null 이면 전체).
  final String? initialAssignee;

  final GosuListMode mode;
  final GosuAssigneeStart assigneeStart;
  final String? title;
  final String? fromYmd;
  final String? toYmdInclusive;

  @override
  ConsumerState<GosuCallListScreen> createState() => _GosuCallListScreenState();
}

class _GosuCallListScreenState extends ConsumerState<GosuCallListScreen> {
  final _searchCtrl = TextEditingController();
  final _listController = ScrollController();
  List<GosuSalesCall> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  Object? _error;
  String _query = '';
  int _offset = 0;
  int _generation = 0;

  /// 새로고침(조용한 갱신 포함) 진행 중 — 이때 다음 페이지를 받으면 첫 페이지가 중복으로 붙는다.
  bool _reloading = false;

  /// 검색어가 있으면 아직 안 받은 뒤 페이지까지 이어서 불러온다 (검색은 받은 건만 대상이라).
  bool _searchingMore = false;
  bool _searchCapHit = false;
  static const int _searchMaxPages = 20;
  late GosuWorkflowFilter _workflowFilter;

  /// 예정일 필터 (팔로업중·기존진행중). null = 전체.
  GosuFollowDue? _dueFilter;

  /// null = 전체.
  String? _assignee;
  bool _assigneeResolved = false;

  bool get _useAssignee =>
      widget.assigneeStart != GosuAssigneeStart.all ||
      widget.initialAssignee != null;

  Map<String, int> get _assigneeCounts =>
      gosuAssigneeCounts(_items.map((r) => r.assignedTo));

  Future<void> _pickAssignee({bool force = true}) async {
    final counts = _assigneeCounts;
    final login = ref.read(authControllerProvider)?.name;
    if (!force) {
      final mine = gosuDefaultAssignee(login, counts);
      if (mine != kGosuAllAssignees) {
        setState(() => _assignee = mine);
        return;
      }
    }
    final picked = await showGosuAssigneeSheet(
      context,
      title: '$_title 담당자 선택',
      counts: counts,
      loginName: login,
      current: _assignee,
    );
    if (!mounted || picked == null) return;
    setState(() => _assignee = picked == kGosuAllAssignees ? null : picked);
  }

  void _resolveAssigneeOnce() {
    if (!_useAssignee || _assigneeResolved) return;
    if (widget.initialAssignee != null) {
      _assigneeResolved = true;
      return;
    }
    _assigneeResolved = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pickAssignee(force: widget.assigneeStart == GosuAssigneeStart.pick);
    });
  }

  bool get _isAllCatalog => widget.mode == GosuListMode.all;

  bool get _hasWorkflowFilters => switch (widget.mode) {
    GosuListMode.todayReception ||
    GosuListMode.dateRange ||
    GosuListMode.todayUpdated ||
    GosuListMode.updatedRange ||
    GosuListMode.awaitingFollowUp ||
    GosuListMode.activeFollowUp ||
    GosuListMode.all => true,
    _ => false,
  };

  bool get _showInProgressFilter => switch (widget.mode) {
    GosuListMode.todayReception ||
    GosuListMode.dateRange ||
    GosuListMode.todayUpdated ||
    GosuListMode.updatedRange ||
    GosuListMode.awaitingFollowUp ||
    GosuListMode.activeFollowUp => true,
    _ => false,
  };

  /// 종료 전 건만 모이는 목록 — 예정일(지연·오늘·예정·없음)로 한 번 더 거른다.
  bool get _showDueFilters => switch (widget.mode) {
    GosuListMode.awaitingFollowUp || GosuListMode.activeFollowUp => true,
    _ => false,
  };

  bool get _showClosedFilter => switch (widget.mode) {
    GosuListMode.todayReception ||
    GosuListMode.dateRange ||
    GosuListMode.todayUpdated ||
    GosuListMode.updatedRange => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _workflowFilter = switch (widget.mode) {
      GosuListMode.activeFollowUp => GosuWorkflowFilter.inProgress,
      GosuListMode.awaitingFollowUp ||
      GosuListMode.all => GosuWorkflowFilter.all,
      _ when _hasWorkflowFilters => GosuWorkflowFilter.received,
      _ => GosuWorkflowFilter.all,
    };
    final initialAssignee = widget.initialAssignee?.trim() ?? '';
    if (initialAssignee.isNotEmpty && initialAssignee != kGosuAllAssignees) {
      _assignee = initialAssignee;
    }
    _listController.addListener(_onScroll);
    _reload();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _listController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading) return;
    if (!_listController.hasClients) return;
    final pos = _listController.position;
    if (pos.pixels > pos.maxScrollExtent - 240) {
      unawaited(_loadMore());
    }
  }

  /// [silent] — 상세에서 돌아왔을 때처럼 목록을 비우지 않고 조용히 갱신.
  Future<void> _reload({bool silent = false}) async {
    final gen = ++_generation;
    setState(() {
      _loading = !silent;
      _reloading = true;
      _error = null;
      _offset = 0;
    });
    try {
      final page = await ref
          .read(gosuSalesCallsRepositoryProvider)
          .fetchCallsPage(
            mode: widget.mode,
            fromYmd: widget.fromYmd,
            toYmdInclusive: widget.toYmdInclusive,
            // 담당자로 거르면 한 페이지만으론 건수가 틀어지므로 넉넉히.
            limit: _useAssignee ? 1000 : null,
          );
      if (!mounted || gen != _generation) return;
      setState(() {
        _items = page.items;
        _hasMore = page.hasMore;
        _offset = page.items.length;
        _loading = false;
        _reloading = false;
        _searchCapHit = false;
      });
      _resolveAssigneeOnce();
      _kickSearchLoad();
    } catch (e) {
      if (!mounted || gen != _generation) return;
      if (silent) {
        // 조용한 갱신 실패 — 기존 목록을 그대로 두고 이어 받을 위치만 되돌린다.
        setState(() {
          _reloading = false;
          _offset = _items.length;
        });
        _kickSearchLoad();
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
        _reloading = false;
      });
    }
  }

  Future<_MoreResult> _loadMore() async {
    if (_loadingMore || _reloading || !_hasMore) return _MoreResult.busy;
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await ref
          .read(gosuSalesCallsRepositoryProvider)
          .fetchCallsPage(
            mode: widget.mode,
            fromYmd: widget.fromYmd,
            toYmdInclusive: widget.toYmdInclusive,
            offset: _offset,
            limit: _useAssignee ? 1000 : null,
          );
      if (!mounted) return _MoreResult.stale;
      // 받는 사이 새로고침이 시작됐으면 옛 위치의 페이지라 버린다.
      if (gen != _generation) {
        setState(() => _loadingMore = false);
        return _MoreResult.stale;
      }
      setState(() {
        _items = [..._items, ...page.items];
        // 빈 페이지가 오면 더 받을 게 없다고 본다 (같은 요청 반복 방지).
        _hasMore = page.hasMore && page.items.isNotEmpty;
        _offset += page.items.length;
        _loadingMore = false;
      });
      _kickSearchLoad();
      return _MoreResult.ok;
    } catch (e) {
      if (!mounted) return _MoreResult.stale;
      setState(() => _loadingMore = false);
      if (gen != _generation) return _MoreResult.stale;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('목록을 더 불러오지 못했습니다. ${koreanErrorMessage(e)}')),
        );
      return _MoreResult.failed;
    }
  }

  void _onQueryChanged(String value) {
    setState(() {
      _query = value;
      _searchCapHit = false;
    });
    _kickSearchLoad();
  }

  void _kickSearchLoad() {
    if (_searchingMore || _query.trim().isEmpty || !_hasMore) return;
    unawaited(_searchLoadLoop());
  }

  /// 검색어가 있는 동안 남은 페이지를 차례로 받는다. 검색어가 바뀌면 횟수를 다시 세고,
  /// 지워지거나 화면이 닫히면 멈춘다.
  Future<void> _searchLoadLoop() async {
    setState(() => _searchingMore = true);
    var query = _query.trim();
    var pages = 0;
    var capHit = false;
    try {
      while (mounted && _hasMore) {
        final now = _query.trim();
        if (now.isEmpty) break;
        if (now != query) {
          query = now;
          pages = 0;
        }
        if (pages >= _searchMaxPages) {
          capHit = true;
          break;
        }
        final result = await _loadMore();
        // stale: 새로고침과 겹쳤다 — 끝났으면 이어 받고, 아직이면 busy 로 빠진 뒤 새로고침이 다시 시작시킨다.
        if (result == _MoreResult.stale) continue;
        if (result != _MoreResult.ok) break;
        pages++;
      }
    } finally {
      if (mounted) {
        setState(() {
          _searchingMore = false;
          _searchCapHit = capHit;
        });
      }
    }
  }

  String get _title {
    if (widget.title != null) return widget.title!;
    return switch (widget.mode) {
      GosuListMode.todayReception || GosuListMode.dateRange => '자동문의고수 접수',
      GosuListMode.todayUpdated || GosuListMode.updatedRange => '금일 업데이트',
      GosuListMode.awaitingFollowUp => '팔로업중',
      GosuListMode.activeFollowUp => '기존진행중',
      GosuListMode.closed => '종료',
      GosuListMode.scheduled || GosuListMode.followRange => '팔로업 예정',
      GosuListMode.all => '전체',
    };
  }

  List<GosuSalesCall> get _assigneeRows => _assignee == null
      ? _items
      : _items
            .where((r) => gosuMatchesAssignee(r.assignedTo, _assignee))
            .toList();

  List<GosuSalesCall> get _filtered {
    final due = _showDueFilters ? _dueFilter : null;
    if (due == null) return _searched;
    final today = todayYmdSeoul();
    return _searched.where((r) => gosuFollowDueOf(r, today) == due).toList();
  }

  /// 담당자·검색어까지만 적용 (예정일 필터 전).
  List<GosuSalesCall> get _searched {
    final q = _query.trim().toLowerCase();
    final base = _assigneeRows;
    if (q.isEmpty) return base;
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return base.where((row) {
      final hay =
          '${row.displayName} ${row.displayPhone} ${row.inquiryContent ?? ''} ${row.displayRegion} ${row.assignedTo ?? ''} ${row.productCategoryName ?? ''} ${row.inquiryKind ?? ''} ${row.inquiryMethodName ?? ''}'
              .toLowerCase();
      if (hay.contains(q)) return true;
      if (digits.length >= 4 &&
          row.displayPhone.replaceAll(RegExp(r'\D'), '').contains(digits)) {
        return true;
      }
      return false;
    }).toList();
  }

  List<GosuSalesCall> get _receivedRows =>
      _filtered.where(isGosuAwaitingFirstFollowUp).toList();
  List<GosuSalesCall> get _activeRows =>
      _filtered.where(isGosuActiveFollowUp).toList();
  List<GosuSalesCall> get _closedRows => _filtered.where(isGosuClosed).toList();
  List<GosuSalesCall> get _openFollowRows =>
      _filtered.where(isGosuFollowUpOpen).toList();

  List<GosuSalesCall> get _shownRows => switch (_workflowFilter) {
    GosuWorkflowFilter.all => _filtered,
    GosuWorkflowFilter.received => _receivedRows,
    GosuWorkflowFilter.inProgress => _activeRows,
    GosuWorkflowFilter.closed => _closedRows,
    GosuWorkflowFilter.openFollow => _openFollowRows,
  };

  bool get _splitView =>
      _hasWorkflowFilters && _workflowFilter == GosuWorkflowFilter.all;

  Future<void> _openDetail(GosuSalesCall row) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => GosuCallDetailScreen(id: row.id, initial: row),
      ),
    );
    if (!mounted) return;
    // 상세에서 팔로업을 저장해도 pop 결과는 null 이라 항상 갱신한다.
    // 삭제하고 돌아오면 true — 바로 빼고, 목록·스크롤은 둔 채 갱신한다.
    if (changed == true) {
      setState(() => _items = _items.where((r) => r.id != row.id).toList());
    }
    await _reload(silent: true);
  }

  void _openCalendar() {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(builder: (_) => const GosuCalendarScreen()),
        )
        .then((_) {
          if (mounted) _reload(silent: true);
        });
  }

  Future<void> _openCreate() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: kGosuCallCreateRouteName),
        builder: (_) => const GosuCallCreateScreen(),
      ),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final rows = _shownRows;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          IconButton(
            tooltip: '팔로업 달력',
            onPressed: _openCalendar,
            icon: const Icon(Icons.calendar_month_rounded),
          ),
          IconButton(
            tooltip: '새로고침',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreate,
        backgroundColor: accent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_ic_call_rounded),
        label: const Text('새 접수'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: _onQueryChanged,
              decoration: InputDecoration(
                hintText: '고객명, 전화, 문의내용',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _searchCtrl.clear();
                          _onQueryChanged('');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          if (!_loading && _error == null && _query.trim().isNotEmpty)
            if (_searchingMore)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '더 찾는 중…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (_searchCapHit && _hasMore)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '일부만 검색했습니다',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() => _searchCapHit = false);
                        _kickSearchLoad();
                      },
                      child: const Text('계속 찾기'),
                    ),
                  ],
                ),
              ),
          if (_useAssignee && !_loading && _error == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: GosuAssigneeChip(
                assignee: _assignee ?? kGosuAllAssignees,
                count: _assigneeRows.length,
                onTap: _pickAssignee,
              ),
            ),
          if (_hasWorkflowFilters) _buildWorkflowFilters(scheme),
          if (_showDueFilters && !_loading && _error == null)
            _buildDueFilters(scheme),
          Expanded(
            child: _loading
                ? const AppLoading(message: '자동문의고수 목록을 불러오는 중…')
                : _error != null
                ? AppErrorState(
                    message: koreanErrorMessage(_error!),
                    onRetry: _reload,
                  )
                : _filtered.isEmpty && _searchingMore && _searched.isEmpty
                // 뒤 페이지를 아직 찾는 중인데 '결과 없음'으로 보이지 않게.
                ? const AppLoading(message: '더 찾는 중…')
                : _filtered.isEmpty
                ? AppEmpty(
                    icon: Icons.phone_disabled_outlined,
                    message: _items.isEmpty
                        ? '등록된 자동문의고수 접수 건이 없습니다.'
                        : _dueFilter != null && _searched.isNotEmpty
                        ? '해당 예정일 건이 없습니다.'
                        : _query.trim().isEmpty && _assignee != null
                        ? '$_assignee 담당 건이 없습니다.'
                        : '검색 결과가 없습니다.',
                  )
                : rows.isEmpty && !_splitView
                ? AppEmpty(
                    icon: Icons.filter_alt_off_outlined,
                    message: '해당 상태 건이 없습니다.',
                  )
                : RefreshIndicator(
                    onRefresh: _reload,
                    child: _splitView
                        ? _buildSplitList()
                        : _buildFlatList(rows),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkflowFilters(ColorScheme scheme) {
    final chips = <(GosuWorkflowFilter, String, int, Color)>[
      (GosuWorkflowFilter.all, '전체', _filtered.length, scheme.primary),
    ];
    if (_isAllCatalog) {
      chips.add((
        GosuWorkflowFilter.openFollow,
        '팔로업중',
        _openFollowRows.length,
        const Color(0xFF7C3AED),
      ));
      chips.add((
        GosuWorkflowFilter.closed,
        '종료',
        _closedRows.length,
        scheme.onSurfaceVariant,
      ));
    } else {
      chips.add((
        GosuWorkflowFilter.received,
        '접수',
        _receivedRows.length,
        const Color(0xFF0284C7),
      ));
      if (_showInProgressFilter) {
        chips.add((
          GosuWorkflowFilter.inProgress,
          '진행중',
          _activeRows.length,
          const Color(0xFFD97706),
        ));
      }
      if (_showClosedFilter) {
        chips.add((
          GosuWorkflowFilter.closed,
          '종료',
          _closedRows.length,
          scheme.onSurfaceVariant,
        ));
      }
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          for (final chip in chips) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                label: Text('${chip.$2} ${chip.$3}'),
                selected: _workflowFilter == chip.$1,
                showCheckmark: false,
                selectedColor: chip.$4,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 12.5,
                  color: _workflowFilter == chip.$1
                      ? Colors.white
                      : scheme.onSurface,
                ),
                onSelected: (_) => setState(() => _workflowFilter = chip.$1),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDueFilters(ColorScheme scheme) {
    final today = todayYmdSeoul();
    final counts = <GosuFollowDue, int>{};
    for (final r in _searched) {
      final d = gosuFollowDueOf(r, today);
      counts[d] = (counts[d] ?? 0) + 1;
    }
    const chips = <(GosuFollowDue, String, Color)>[
      (GosuFollowDue.overdue, '지연', Color(0xFFDC2626)),
      (GosuFollowDue.today, '오늘', Color(0xFFD97706)),
      (GosuFollowDue.upcoming, '예정', Color(0xFF0284C7)),
      (GosuFollowDue.none, '예정일 없음', Color(0xFF64748B)),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          for (final chip in chips)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                label: Text('${chip.$2} ${counts[chip.$1] ?? 0}'),
                selected: _dueFilter == chip.$1,
                showCheckmark: false,
                selectedColor: chip.$3,
                side: BorderSide(color: chip.$3.withValues(alpha: 0.5)),
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 12.5,
                  color: _dueFilter == chip.$1 ? Colors.white : chip.$3,
                ),
                onSelected: (on) =>
                    setState(() => _dueFilter = on ? chip.$1 : null),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFlatList(List<GosuSalesCall> rows) {
    return ListView.separated(
      controller: _listController,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
      itemCount: rows.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index >= rows.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return _GosuCallTile(
          row: rows[index],
          query: _query,
          onTap: () => _openDetail(rows[index]),
        );
      },
    );
  }

  Widget _buildSplitList() {
    final sections = <(String, Color, List<GosuSalesCall>)>[
      if (_isAllCatalog) ...[
        ('팔로업중', const Color(0xFF7C3AED), _openFollowRows),
        ('종료', const Color(0xFF475569), _closedRows),
      ] else ...[
        ('접수', const Color(0xFF0369A1), _receivedRows),
        ('진행중', const Color(0xFFB45309), _activeRows),
        if (_showClosedFilter) ('종료', const Color(0xFF475569), _closedRows),
      ],
    ];
    // 구역마다 SliverList 로 화면에 보이는 타일만 만든다 (전체는 1000건을 넘기도 한다).
    return CustomScrollView(
      controller: _listController,
      slivers: [
        for (final section in sections) ...[
          SliverToBoxAdapter(
            child: Container(
              width: double.infinity,
              color: section.$2.withValues(alpha: 0.12),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Text(
                '${section.$1} ${section.$3.length}',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: section.$2,
                ),
              ),
            ),
          ),
          if (section.$3.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Text(
                  '${section.$1} 건이 없습니다.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              sliver: SliverList.separated(
                itemCount: section.$3.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _GosuCallTile(
                  row: section.$3[i],
                  query: _query,
                  onTap: () => _openDetail(section.$3[i]),
                ),
              ),
            ),
        ],
        if (_loadingMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 88)),
      ],
    );
  }
}

class _GosuCallTile extends StatelessWidget {
  const _GosuCallTile({
    required this.row,
    required this.query,
    required this.onTap,
  });

  final GosuSalesCall row;
  final String query;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = gosuWorkflowStatusLabel(row);
    final statusColor = switch (status) {
      kGosuProgressClosed => scheme.onSurfaceVariant,
      kGosuStatusReceived => const Color(0xFF0369A1),
      _ => const Color(0xFFB45309),
    };
    final canCall = normalizePhoneDigits(row.displayPhone).length >= 8;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 이름·상태·번호 묶음 옆에 전화 버튼을 둬 타일 높이는 그대로 둔다.
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: SearchHighlightText(
                                text: row.displayName,
                                query: query,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                status,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SearchHighlightText(
                          text: row.displayPhone.isEmpty
                              ? '-'
                              : row.displayPhone,
                          query: query,
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 길게 누르기 대신 눈에 보이는 버튼으로 — 번호가 온전할 때만.
                  if (canCall) ...[
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: '전화',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 40,
                      ),
                      iconSize: 20,
                      onPressed: () =>
                          LauncherUtils.makePhoneCall(row.displayPhone),
                      icon: const Icon(Icons.call_rounded),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  GosuNamedBadge(
                    label: normalizeGosuInquiryKind(row.inquiryKind),
                    colorHex: gosuInquiryKindColorHex(row.inquiryKind),
                  ),
                  if ((row.inquiryMethodName ?? '').trim().isNotEmpty)
                    GosuNamedBadge(
                      label: row.inquiryMethodName!.trim(),
                      colorHex: gosuInquiryMethodColorHex(
                        row.inquiryMethodName,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                [
                  row.displayRegion,
                  if ((row.productCategoryName ?? '').trim().isNotEmpty)
                    row.productCategoryName!.trim(),
                  if ((row.assignedTo ?? '').trim().isNotEmpty)
                    row.assignedTo!.trim(),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              if ((row.inquiryContent ?? '').trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                SearchHighlightText(
                  text: row.inquiryContent!.trim(),
                  query: query,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, height: 1.3),
                ),
              ],
              if (!isGosuClosed(row)) ...[
                const SizedBox(height: 8),
                GosuFollowDueLine(row: row),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// `3일 지남 · 11월 29일 (일) · 2차 팔로업` 한 줄 + 마지막 팔로업 내용.
class GosuFollowDueLine extends StatelessWidget {
  const GosuFollowDueLine({super.key, required this.row, this.showLast = true});

  final GosuSalesCall row;
  final bool showLast;

  static Color colorOf(GosuFollowDue due) => switch (due) {
    GosuFollowDue.overdue => const Color(0xFFDC2626),
    GosuFollowDue.today => const Color(0xFFD97706),
    GosuFollowDue.upcoming => const Color(0xFF0284C7),
    GosuFollowDue.none => const Color(0xFF64748B),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final today = todayYmdSeoul();
    final due = gosuFollowDueOf(row, today);
    final color = colorOf(due);
    final ymd = row.followCalendarDateKey;
    final last = (row.followUpContent ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 좁은 화면·큰 글씨에서 배지가 줄 밖으로 넘치지 않게 폭을 제한하고 말줄임한다.
        LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth.isFinite
                      ? constraints.maxWidth * 0.7
                      : double.infinity,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        due == GosuFollowDue.none
                            ? Icons.event_busy_rounded
                            : Icons.event_rounded,
                        size: 13,
                        color: color,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          gosuFollowDueLabel(row, today),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    if (due != GosuFollowDue.none) formatYmdFlowLabelKo(ymd),
                    gosuStageLabel(row.callStage),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showLast && last.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '↳ $last',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}
