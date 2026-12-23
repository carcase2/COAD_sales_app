import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_assignee_picker.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_detail_screen.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_bucket_chips.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_list_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_schedule.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 자동문의고수 목록 종류 — 전화 접수와 홈페이지 문의를 어떤 기준으로 모으나.
enum GosuCombinedKind {
  /// 금일 접수: 기간에 접수된 건.
  reception(GosuListMode.dateRange, '접수'),

  /// 금일 업데이트: 기간에 기록이 남았거나 (홈페이지는) 고수 상태가 바뀐 건.
  updated(GosuListMode.updatedRange, '업데이트'),

  /// 팔로업중: 종료 전 (기간 무관).
  awaiting(GosuListMode.awaitingFollowUp, '팔로업중'),

  /// 금일 팔로우: 기간에 예정이 있는 건 (홈페이지는 방문·실측·설치·임시시공·통화).
  follow(GosuListMode.followRange, '팔로우');

  const GosuCombinedKind(this.phoneMode, this.noun);
  final GosuListMode phoneMode;
  final String noun;
  bool get ranged => this != GosuCombinedKind.awaiting;
}

/// 자동문의고수 합친 목록 — 전화 접수(gosu_sales_calls) + 홈페이지 문의(gosu_sites) 를 한 목록으로.
/// 출처·상태·세부(진행 단계) 필터는 종류와 관계없이 같다.
class GosuCombinedReceptionScreen extends ConsumerStatefulWidget {
  const GosuCombinedReceptionScreen({
    super.key,
    required this.title,
    this.fromYmd,
    this.toYmdInclusive,
    this.kind = GosuCombinedKind.reception,
    this.assigneeStart = GosuAssigneeStart.all,
  });

  final GosuAssigneeStart assigneeStart;
  final String title;
  final GosuCombinedKind kind;

  /// [GosuCombinedKind.awaiting] 이면 쓰지 않는다.
  final String? fromYmd;
  final String? toYmdInclusive;

  @override
  ConsumerState<GosuCombinedReceptionScreen> createState() =>
      _GosuCombinedReceptionScreenState();
}

enum _Source { all, phone, homepage }

/// 상태 칩(접수중·취소)과 같은 뜻이라 세부 줄에서 빼는 단계.
const _sameAsStatus = {GosuStageKey.receiving, GosuStageKey.canceled};

/// 홈페이지 문의 통화 기록 필터 (고수팔로우 웹 '오늘 접수'와 같음).
enum _CallFilter {
  called('통화 기록 있음'),
  noCall('통화 기록 없음');

  const _CallFilter(this.label);
  final String label;

  bool matches(GosuSite s) => switch (this) {
    _CallFilter.called => s.followupCount > 0,
    _CallFilter.noCall =>
      s.workerStatus == kGosuSiteReceiving && s.followupCount == 0,
  };
}

class _Entry {
  _Entry.phone(GosuSalesCall c)
    : phone = c,
      site = null,
      bucket = isGosuClosed(c)
          ? GosuSiteBucket.canceled
          : isGosuAwaitingFirstFollowUp(c)
          ? GosuSiteBucket.receiving
          : GosuSiteBucket.accepted,
      sortKey = '${c.callDate ?? ''} ${c.callTime ?? ''}';
  _Entry.site(GosuSite s)
    : phone = null,
      site = s,
      bucket = gosuSiteBucket(s),
      sortKey = formatSeoulDateTime(s.receivedAt);

  /// 전화: 1차 팔로업 전 = 접수중, 진행중 = 접수완료, 종료 = 취소·종료.
  final GosuSiteBucket bucket;

  final GosuSalesCall? phone;
  final GosuSite? site;

  /// `yyyy-MM-dd HH:mm` (한국 시간) — 최신이 위로.
  final String sortKey;
}

class _GosuCombinedReceptionScreenState
    extends ConsumerState<GosuCombinedReceptionScreen> {
  List<GosuSalesCall> _phone = [];
  List<GosuSite> _sites = [];

  /// 금일 팔로우: 홈페이지 문의마다 그 기간의 일정 ('오늘 방문 14:00 · 12/9 통화').
  Map<String, String> _siteNotes = const {};

  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _searching = false;
  bool _loading = true;
  bool _syncing = false;
  Object? _error;
  _Source _source = _Source.all;
  GosuSiteBucket? _bucket;

  /// 홈페이지 문의 세부 필터 — 고르면 홈페이지 건만 보인다 (전화 접수에는 단계가 없음).
  GosuStageKey? _stage;
  _CallFilter? _call;

  bool get _siteFilterOn => _stage != null || _call != null;

  /// null = 전체. 전화는 assigned_to, 홈페이지는 고수 '담당'.
  String? _assignee;
  bool _assigneeResolved = false;

  bool get _useAssignee => widget.assigneeStart != GosuAssigneeStart.all;

  Map<String, int> get _assigneeCounts => gosuAssigneeCounts([
    ..._phone.map((c) => c.assignedTo),
    ..._sites.map((s) => s.workerName),
  ]);

  /// 글자는 대소문자 없이 모든 칸에서, 숫자(3자리 이상)는 전화번호에서만 찾는다
  /// ('101동'을 찾는데 전화번호 속 101이 걸리지 않게).
  bool _hit(List<String?> fields, {String? phone}) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (fields.any((f) => f != null && f.toLowerCase().contains(q))) {
      return true;
    }
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 3 &&
        (phone ?? '').replaceAll(RegExp(r'\D'), '').contains(digits);
  }

  List<GosuSalesCall> get _phoneShown => _phone
      .where(
        (c) =>
            gosuMatchesAssignee(c.assignedTo, _assignee) &&
            _hit([
              c.displayName,
              c.customerPhone,
              c.displayRegion,
              c.inquiryContent,
              c.assignedTo,
            ], phone: c.customerPhone),
      )
      .toList();
  List<GosuSite> get _sitesShown => _sites
      .where(
        (s) =>
            gosuMatchesAssignee(s.workerName, _assignee) &&
            _hit([
              s.customerName,
              s.customerPhone,
              s.area,
              s.address,
              s.requestText,
              s.workerName,
            ], phone: s.customerPhone),
      )
      .toList();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 홈페이지 문의 — 종류별 조회. 금일 팔로우는 일정이 있는 건과 그 일정 설명.
  Future<(List<GosuSite>, Map<String, String>)> _loadSites() async {
    final repo = ref.read(gosuSitesRepositoryProvider);
    final from = widget.fromYmd ?? todayYmdSeoul();
    final to = widget.toYmdInclusive ?? from;
    switch (widget.kind) {
      case GosuCombinedKind.reception:
        return (
          await repo.fetchReceivedBetween(from, to),
          const <String, String>{},
        );
      case GosuCombinedKind.updated:
        return (
          await repo.fetchUpdatedBetween(from, to),
          const <String, String>{},
        );
      case GosuCombinedKind.awaiting:
        return (await repo.fetchOpen(), const <String, String>{});
      case GosuCombinedKind.follow:
        final events = await loadGosuSiteEvents(
          repo,
          from,
          to,
          onPartialFailure: () {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('일정 일부를 불러오지 못했습니다.')),
            );
          },
        );
        final today = todayYmdSeoul();
        final sites = <String, GosuSite>{};
        final notes = <String, List<String>>{};
        for (final e in events) {
          sites[e.site.gosuId] = e.site;
          // 카드 한 줄에 들어가게 12/9 꼴로.
          final day = e.ymd == today
              ? '오늘'
              : '${int.parse(e.ymd.substring(5, 7))}/${int.parse(e.ymd.substring(8, 10))}';
          notes
              .putIfAbsent(e.site.gosuId, () => [])
              .add('$day ${e.kind.label}${e.time == null ? '' : ' ${e.time}'}');
        }
        return (
          sites.values.toList(),
          {for (final n in notes.entries) n.key: n.value.join(' · ')},
        );
    }
  }

  /// 홈 타일 숫자는 전체 담당자 기준인데 목록은 내 담당으로 열리므로,
  /// 나머지(특히 담당 미배정)가 몇 건인지 알리고 한 번에 넘어가게 한다.
  List<Widget> _otherAssigneeHints(ColorScheme scheme) {
    final me = _assignee;
    if (me == null || me == kGosuNoAssignee) return const [];
    final counts = _assigneeCounts;
    final total = counts[kGosuAllAssignees] ?? 0;
    final unassigned = counts[kGosuNoAssignee] ?? 0;
    final mine = counts[me] ?? 0;
    if (total <= mine) return const [];
    Widget link(String label, Color color, String? to) => InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() => _assignee = to),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: color,
            decoration: TextDecoration.underline,
            decorationColor: color,
          ),
        ),
      ),
    );
    return [
      Wrap(
        spacing: 8,
        children: [
          if (unassigned > 0)
            link('담당 미배정 $unassigned건 보기', scheme.error, kGosuNoAssignee),
          link('전체 $total건 보기', scheme.primary, null),
        ],
      ),
      const SizedBox(height: 2),
    ];
  }

  Future<void> _pickAssignee({bool force = true}) async {
    final counts = _assigneeCounts;
    final login = ref.read(authControllerProvider)?.name;
    // 건이 하나도 없으면 고를 담당자도 없다 — 빈 시트를 자동으로 띄우지 않는다.
    if (!force && (counts[kGosuAllAssignees] ?? 0) == 0) return;
    if (!force) {
      final mine = gosuDefaultAssignee(login, counts);
      if (mine != kGosuAllAssignees) {
        setState(() => _assignee = mine);
        return;
      }
    }
    final picked = await showGosuAssigneeSheet(
      context,
      title: '${widget.title} 담당자 선택',
      counts: counts,
      loginName: login,
      current: _assignee,
    );
    if (!mounted || picked == null) return;
    setState(() => _assignee = picked == kGosuAllAssignees ? null : picked);
  }

  @override
  void initState() {
    super.initState();
    _load();
    _autoSync();
  }

  Future<void> _autoSync() async {
    final repo = ref.read(gosuSitesRepositoryProvider);
    if (!repo.canSync) return;
    setState(() => _syncing = true);
    var synced = false;
    try {
      synced = await repo.syncIfStale();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
    if (mounted && synced) _load(silent: true);
  }

  Future<void> _syncNow() async {
    final repo = ref.read(gosuSitesRepositoryProvider);
    setState(() => _syncing = true);
    final r = await repo.syncNow();
    if (!mounted) return;
    setState(() => _syncing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.ok ? '고수 사이트에서 새로 가져왔습니다.' : r.error ?? '동기화 실패'),
      ),
    );
    if (r.ok) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final sitesFuture = _loadSites();
      final page = await ref
          .read(gosuSalesCallsRepositoryProvider)
          .fetchCallsPage(
            mode: widget.kind.phoneMode,
            fromYmd: widget.kind.ranged ? widget.fromYmd : null,
            toYmdInclusive: widget.kind.ranged ? widget.toYmdInclusive : null,
            // 팔로업중은 홈 타일과 같은 범위(최대 4000건)를 모두 보여준다.
            limit: widget.kind == GosuCombinedKind.awaiting ? 4000 : 1000,
          );
      final (sites, notes) = await sitesFuture;
      if (!mounted) return;
      setState(() {
        _phone = page.items;
        _sites = sites;
        _siteNotes = notes;
        _loading = false;
        _error = null;
      });
      ref.invalidate(gosuSiteCountsProvider);
      if (_useAssignee && !_assigneeResolved) {
        _assigneeResolved = true;
        _pickAssignee(force: widget.assigneeStart == GosuAssigneeStart.pick);
      }
    } catch (e) {
      if (!mounted) return;
      if (silent) {
        // 이미 보이던 목록은 그대로 두고 알리기만 한다.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('새로 불러오지 못했습니다. ${koreanErrorMessage(e)}')),
        );
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  bool get _anyFilterOn =>
      _source != _Source.all || _bucket != null || _siteFilterOn;

  /// 출처 필터만 적용한 전체 (상태 칩 건수용).
  List<_Entry> get _sourced => [
    if (_source != _Source.homepage && !_siteFilterOn)
      ..._phoneShown.map(_Entry.phone),
    if (_source != _Source.phone)
      ..._sitesShown
          .where(
            (s) =>
                (_stage == null || gosuStageFor(s)?.key == _stage) &&
                (_call == null || _call!.matches(s)),
          )
          .map(_Entry.site),
  ];

  /// 접수중 → 접수완료 → 취소·종료, 같은 묶음은 최근 접수가 위.
  List<_Entry> get _entries {
    final list = _sourced
        .where((e) => _bucket == null || e.bucket == _bucket)
        .toList();
    list.sort((a, b) {
      final c = a.bucket.index.compareTo(b.bucket.index);
      return c != 0 ? c : b.sortKey.compareTo(a.sortKey);
    });
    return list;
  }

  String _bucketLabel(GosuSiteBucket b) =>
      b == GosuSiteBucket.canceled && _source != _Source.homepage
      ? '취소·종료'
      : gosuSiteBucketLabel(b);

  Future<void> _open(_Entry e) async {
    final nav = Navigator.of(context);
    if (e.phone != null) {
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              GosuCallDetailScreen(id: e.phone!.id, initial: e.phone),
        ),
      );
    } else {
      await nav.push<bool>(
        MaterialPageRoute(
          builder: (_) => GosuSiteDetailScreen(initial: e.site!),
        ),
      );
    }
    if (mounted) _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final entries = _entries;
    final phone = _phoneShown;
    final sites = _sitesShown;
    final range = !widget.kind.ranged || widget.fromYmd == null
        ? '종료 전'
        : widget.fromYmd == widget.toYmdInclusive
        ? widget.fromYmd!
        : '${widget.fromYmd} ~ ${widget.toYmdInclusive}';

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: accent,
        foregroundColor: Colors.white,
        titleTextStyle: Theme.of(
          context,
        ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
        actions: [
          IconButton(
            tooltip: '검색',
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _searchCtrl.clear();
                _query = '';
              }
            }),
            icon: Icon(
              _searching ? Icons.search_off_rounded : Icons.search_rounded,
            ),
          ),
          IconButton(
            tooltip: '고수에서 새로고침',
            onPressed: _syncing ? null : _syncNow,
            icon: _syncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      body: _loading
          ? AppLoading(message: '${widget.kind.noun} 목록을 불러오는 중…')
          : _error != null
          ? AppErrorState(message: koreanErrorMessage(_error!), onRetry: _load)
          : RefreshIndicator(
              // 목록을 그대로 둔 채 다시 읽는다 (전체 로딩으로 바꾸면 스크롤·검색창이 초기화된다).
              onRefresh: () => _load(silent: true),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 28),
                children: [
                  if (_searching) ...[
                    TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        hintText: '고객명·전화·지역 검색',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_useAssignee) ...[
                    GosuAssigneeChip(
                      assignee: _assignee ?? kGosuAllAssignees,
                      count: phone.length + sites.length,
                      onTap: _pickAssignee,
                    ),
                    const SizedBox(height: 4),
                    ..._otherAssigneeHints(scheme),
                  ],
                  Text(
                    '$range · 전화 ${phone.length} · 홈페이지 ${sites.length}'
                    '${_syncing ? ' · 고수에서 가져오는 중…' : ''}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _filterPanel(scheme, accent, phone, sites),
                  const SizedBox(height: 4),
                  if (entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 48),
                      child: AppEmpty(
                        message: _query.trim().isNotEmpty
                            ? '검색 결과가 없습니다.'
                            : _anyFilterOn
                            ? '고른 조건(출처·상태·세부)에 맞는 건이 없습니다.'
                            : _assignee == null
                            ? '${widget.kind.noun} 건이 없습니다.'
                            : '$_assignee 담당 ${widget.kind.noun} 건이 없습니다.',
                      ),
                    ),
                  for (final (i, e) in entries.indexed) ...[
                    if (i == 0 || entries[i - 1].bucket != e.bucket)
                      GosuBucketHeader(
                        bucket: e.bucket,
                        count: entries
                            .where((x) => x.bucket == e.bucket)
                            .length,
                        labelOf: _bucketLabel,
                      ),
                    if (e.site != null)
                      GosuSiteCard(
                        site: e.site!,
                        showSource: true,
                        scheduleNote: _siteNotes[e.site!.gosuId],
                        onTap: () => _open(e),
                      )
                    else
                      _PhoneCard(call: e.phone!, onTap: () => _open(e)),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
    );
  }

  /// 한 줄짜리 작은 필터 칩 (건수 포함). 0건은 흐리게.
  Widget _pill({
    required ColorScheme scheme,
    required String label,
    required int count,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    final dim = count == 0 && !selected;
    final chip = Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: selected ? color : color.withValues(alpha: dim ? 0.04 : 0.10),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: label),
                  TextSpan(
                    text: ' $count',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ],
              ),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selected
                    ? Colors.white
                    : dim
                    ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                    : color,
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }

  /// 왼쪽 이름표 + 옆으로 넘기는 한 줄.
  Widget _filterRow(ColorScheme scheme, String label, List<Widget> chips) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          SizedBox(
            // 큰 글씨에서 두 글자가 세로로 꺾이지 않게 글자 크기만큼 넓힌다.
            width: MediaQuery.textScalerOf(context).scale(32),
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: chips),
            ),
          ),
        ],
      ),
    );
  }

  /// 출처 · 상태 · 단계를 줄마다 한 줄로. 단계는 홈페이지 건이 보일 때만
  /// (고수팔로우 웹 '오늘 접수'의 통화 기록 없음 · 진행 단계 ①~⑪).
  Widget _filterPanel(
    ColorScheme scheme,
    Color accent,
    List<GosuSalesCall> phone,
    List<GosuSite> sites,
  ) {
    final neutral = scheme.onSurfaceVariant;
    final bucketCounts = gosuBucketCounts(_sourced.map((e) => e.bucket));
    // 세부 = 고른 상태 안의 홈페이지 진행 단계. 상태 칩과 똑같은 ①접수중·취소는 뺀다.
    final inBucket = sites
        .where((s) => _bucket == null || gosuSiteBucket(s) == _bucket)
        .toList();
    final stageCounts = <GosuStageKey, int>{};
    for (final s in inBucket) {
      final k = gosuStageFor(s)?.key;
      if (k == null || _sameAsStatus.contains(k)) continue;
      stageCounts[k] = (stageCounts[k] ?? 0) + 1;
    }
    final noCall = inBucket.where(_CallFilter.noCall.matches).length;
    final showStages =
        _source != _Source.phone &&
        (stageCounts.isNotEmpty || noCall > 0 || _siteFilterOn);

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          _filterRow(scheme, '출처', [
            for (final (src, label, n) in [
              (_Source.all, '전체', phone.length + sites.length),
              (_Source.phone, '전화', phone.length),
              (_Source.homepage, '홈페이지', sites.length),
            ])
              _pill(
                scheme: scheme,
                label: label,
                count: n,
                selected: _source == src,
                color: accent,
                onTap: () => setState(() {
                  _source = src;
                  if (src == _Source.phone) {
                    _stage = null;
                    _call = null;
                  }
                }),
              ),
          ]),
          _filterRow(scheme, '상태', [
            _pill(
              scheme: scheme,
              label: '전체',
              count: bucketCounts.values.fold(0, (a, b) => a + b),
              selected: _bucket == null,
              color: neutral,
              onTap: () => setState(() {
                _bucket = null;
                _stage = null;
                _call = null;
              }),
            ),
            for (final b in GosuSiteBucket.values)
              // 팔로업중 목록에는 종료 건이 없다 — 늘 0인 칩은 숨긴다.
              if (widget.kind != GosuCombinedKind.awaiting ||
                  b != GosuSiteBucket.canceled)
                _pill(
                  scheme: scheme,
                  label: _bucketLabel(b),
                  count: bucketCounts[b] ?? 0,
                  selected: _bucket == b,
                  color: gosuBucketColor(scheme, b),
                  // 상태를 바꾸면 그 상태에 없는 세부 선택은 푼다.
                  onTap: () => setState(() {
                    _bucket = _bucket == b ? null : b;
                    _stage = null;
                    _call = null;
                  }),
                ),
          ]),
          if (showStages)
            _filterRow(scheme, '세부', [
              if (noCall > 0 || _call == _CallFilter.noCall)
                _pill(
                  scheme: scheme,
                  label: '통화 없음',
                  count: noCall,
                  selected: _call == _CallFilter.noCall,
                  color: const Color(0xFFDC2626),
                  tooltip: '접수중인데 통화 기록이 하나도 없는 건',
                  onTap: () => setState(
                    () => _call = _call == _CallFilter.noCall
                        ? null
                        : _CallFilter.noCall,
                  ),
                ),
              for (final st in kGosuStages)
                if ((stageCounts[st.key] ?? 0) > 0 || _stage == st.key)
                  _pill(
                    scheme: scheme,
                    label: st.numbered,
                    count: stageCounts[st.key] ?? 0,
                    selected: _stage == st.key,
                    color: st.key == GosuStageKey.canceled
                        ? scheme.error
                        : scheme.tertiary,
                    tooltip: st.desc,
                    onTap: () => setState(
                      () => _stage = _stage == st.key ? null : st.key,
                    ),
                  ),
            ]),
          if (_siteFilterOn)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '홈페이지 건만 보는 중 (전화 접수 숨김)',
                      style: TextStyle(fontSize: 11.5, color: neutral),
                    ),
                  ),
                  InkWell(
                    onTap: () => setState(() {
                      _stage = null;
                      _call = null;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text(
                        '세부 해제',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PhoneCard extends StatelessWidget {
  const _PhoneCard({required this.call, required this.onTap});

  final GosuSalesCall call;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = gosuWorkflowStatusLabel(call);
    final content = (call.inquiryContent ?? '').replaceAll(RegExp(r'\s+'), ' ');
    // 홈페이지 카드의 일정 줄처럼, 전화 건도 다음 팔로업이 언제인지 보여 준다.
    final dueYmd = isGosuClosed(call) ? '' : call.followCalendarDateKey;
    final diff = dueYmd.isEmpty ? null : dayDiffFromTodayYmd(dueYmd);
    final overdue = diff != null && diff < 0;
    final due = diff == null
        ? null
        : '📅 팔로업 ${int.parse(dueYmd.substring(5, 7))}/${int.parse(dueYmd.substring(8, 10))}'
              '${diff == 0
                  ? ' (오늘)'
                  : overdue
                  ? ' (${-diff}일 지남)'
                  : ''}';
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      call.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    '전화 · $status',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '접수 ${call.callDate ?? ''} ${call.callTime ?? ''} · 담당 ${call.assignedTo ?? '-'}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              if (due != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    due,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: overdue ? scheme.error : scheme.primary,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                '${call.displayPhone.isEmpty ? '-' : call.displayPhone} · ${call.displayRegion}',
                style: const TextStyle(fontSize: 13),
              ),
              if (content.isNotEmpty)
                Text(
                  content,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
