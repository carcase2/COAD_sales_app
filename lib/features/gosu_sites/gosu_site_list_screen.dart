import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_bucket_chips.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_visit_calendar_screen.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum GosuSiteTab { today, receiving, progress, bid, cancel }

/// 고수 사이트 홈페이지 문의 목록. 오늘 접수 · 접수중 · 진행(②~⑩, 입찰 단계 제외) · 입찰(⑤·⑥·최근 입찰실패) · 접수취소.
class GosuSiteListScreen extends ConsumerStatefulWidget {
  const GosuSiteListScreen({
    super.key,
    this.initialTab = GosuSiteTab.receiving,
  });

  final GosuSiteTab initialTab;

  @override
  ConsumerState<GosuSiteListScreen> createState() => _GosuSiteListScreenState();
}

class _GosuSiteListScreenState extends ConsumerState<GosuSiteListScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: GosuSiteTab.values.length,
    vsync: this,
    initialIndex: widget.initialTab.index,
  );

  final Map<GosuSiteTab, List<GosuSite>> _rows = {};
  Set<String> _cancelWithReason = {};
  DateTime? _lastSync;
  bool _loading = true;
  Object? _error;
  bool _staleOnly = false;
  GosuSiteBucket? _todayBucket;
  GosuStageKey? _stage;
  bool _progressStaleOnly = false;
  bool _syncing = false;
  String _query = '';
  // 다시 불러와도 검색어가 칸에 남게 (칸만 비고 필터는 걸려 있던 문제).
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    _sync(onlyIfStale: true);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // 이미 목록이 있으면 그대로 둔 채 다시 읽는다 (스크롤·검색 유지).
    final hadRows = _rows.isNotEmpty && _error == null;
    if (!hadRows) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final repo = ref.read(gosuSitesRepositoryProvider);
    try {
      final lastSyncFuture = repo.fetchLastSyncAt();
      // 아래 목록 조회가 먼저 실패해도 처리되지 않은 오류로 남지 않게.
      lastSyncFuture.ignore();
      final results = await Future.wait([
        repo.fetchReceivedOn(todayYmdSeoul()),
        repo.fetchReceiving(),
        repo.fetchCanceled(),
        repo.fetchInProgress(),
      ]);
      final withReason = await repo.fetchCancelReasonIds(
        results[2].map((s) => s.gosuId),
      );
      final lastSync = await lastSyncFuture;
      // 진행 = ②방문 확정(고수는 아직 접수중) + 고수 접수완료 이후 (①·⑪·취소 제외).
      // ⑤입찰진행중·⑥견적 도착·입찰실패는 「입찰」 탭으로 따로 모은다.
      final now = DateTime.now();
      final progress = [
        ...results[1].where(
          (s) => gosuStageFor(s)?.key == GosuStageKey.visitset,
        ),
        ...results[3].where(gosuInProgressTab),
      ];
      final bid = results[3].where((s) => gosuInBidTab(s, now: now)).toList()
        ..sort((a, b) => gosuCompareBidRows(a, b, now: now));
      if (!mounted) return;
      setState(() {
        _rows[GosuSiteTab.today] = results[0];
        _rows[GosuSiteTab.receiving] = results[1];
        _rows[GosuSiteTab.progress] = _sortProgress(progress);
        _rows[GosuSiteTab.bid] = bid;
        _rows[GosuSiteTab.cancel] = results[2];
        _cancelWithReason = withReason;
        _lastSync = lastSync;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (hadRows) {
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

  /// 고수 사이트에서 새로 가져온다. [onlyIfStale] 이면 마지막 동기화가 15분 넘었을 때만.
  Future<void> _sync({bool onlyIfStale = false}) async {
    final repo = ref.read(gosuSitesRepositoryProvider);
    if (!repo.canSync || _syncing) {
      if (!onlyIfStale) await _load();
      return;
    }
    setState(() => _syncing = true);
    String? error;
    var synced = false;
    if (onlyIfStale) {
      synced = await repo.syncIfStale();
    } else {
      final r = await repo.syncNow();
      synced = r.ok;
      error = r.error;
    }
    if (!mounted) return;
    setState(() => _syncing = false);
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
    if (synced || !onlyIfStale) {
      ref.invalidate(gosuSiteCountsProvider);
      await _load();
    }
  }

  bool _needsCancelReason(GosuSite s) =>
      !_cancelWithReason.contains(s.gosuId) && s.gosuMemo == null;

  /// 멈춘 건 먼저, 그다음 단계 순서(②→⑩), 같은 단계는 오래 머문 건이 위.
  static List<GosuSite> _sortProgress(List<GosuSite> list) {
    int order(GosuSite s) => kGosuProgressStages.indexOf(
      gosuStageFor(s)?.key ?? GosuStageKey.receiving,
    );
    final now = DateTime.now();
    list.sort((a, b) {
      final sa = gosuPipelineStale(a, now: now) != null ? 0 : 1;
      final sb = gosuPipelineStale(b, now: now) != null ? 0 : 1;
      if (sa != sb) return sa - sb;
      final c = order(a).compareTo(order(b));
      if (c != 0) return c;
      return gosuDaysInStage(
        b,
        now: now,
      ).compareTo(gosuDaysInStage(a, now: now));
    });
    return list;
  }

  List<GosuSite> _filtered(GosuSiteTab tab) {
    var list = _rows[tab] ?? const <GosuSite>[];
    if (tab == GosuSiteTab.receiving && _staleOnly) {
      list = list.where((s) => gosuSiteStaleReason(s) != null).toList();
    }
    if (tab == GosuSiteTab.progress) {
      if (_stage != null) {
        list = list.where((s) => gosuStageFor(s)?.key == _stage).toList();
      }
      if (_progressStaleOnly) {
        list = list.where((s) => gosuPipelineStale(s) != null).toList();
      }
    }
    if (tab == GosuSiteTab.today) {
      // 대응 순서: 접수중(통화 필요) → 접수완료 → 취소
      list = sortGosuSitesForResponse(
        _todayBucket == null
            ? list
            : list.where((s) => gosuSiteBucket(s) == _todayBucket),
      );
    }
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return list;
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return list.where((s) {
      if (digits.length >= 3 &&
          (s.customerPhone ?? '')
              .replaceAll(RegExp(r'\D'), '')
              .contains(digits)) {
        return true;
      }
      return [
        s.customerName,
        s.area,
        s.address,
        s.productName,
        s.workerName,
        s.requestText,
      ].any((v) => (v ?? '').toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _open(GosuSite site) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => GosuSiteDetailScreen(initial: site)),
    );
    if (changed == true) {
      ref.invalidate(gosuSiteCountsProvider);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final receiving = _rows[GosuSiteTab.receiving] ?? const [];
    final staleCount = receiving
        .where((s) => gosuSiteStaleReason(s) != null)
        .length;
    final cancelTodo = (_rows[GosuSiteTab.cancel] ?? const [])
        .where(_needsCancelReason)
        .length;
    final progress = _rows[GosuSiteTab.progress] ?? const <GosuSite>[];
    final progressStale = progress
        .where((s) => gosuPipelineStale(s) != null)
        .length;
    final bidCheck = (_rows[GosuSiteTab.bid] ?? const <GosuSite>[])
        .where((s) => gosuBidNeedsCheck(s))
        .length;

    String tabLabel(String name, int? n) => n == null ? name : '$name $n';

    return Scaffold(
      appBar: AppBar(
        title: const Text('홈페이지 문의 (고수)'),
        backgroundColor: accent,
        foregroundColor: Colors.white,
        titleTextStyle: Theme.of(
          context,
        ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
        actions: [
          IconButton(
            tooltip: '방문 달력',
            icon: const Icon(Icons.calendar_month_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const GosuSiteVisitCalendarScreen(),
              ),
            ),
          ),
          IconButton(
            tooltip: '고수에서 새로고침',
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
            onPressed: _loading || _syncing ? null : () => _sync(),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          indicatorColor: Colors.white,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelStyle: const TextStyle(fontWeight: FontWeight.w900),
          tabs: [
            Tab(text: tabLabel('오늘 접수', _rows[GosuSiteTab.today]?.length)),
            Tab(text: tabLabel('접수중', _rows[GosuSiteTab.receiving]?.length)),
            Tab(text: tabLabel('진행', _rows[GosuSiteTab.progress]?.length)),
            // 괄호는 멈춘 건이거나 다음 확인 통화 예정일이 오늘·지난 건.
            Tab(
              text: _loading
                  ? '입찰'
                  : '입찰 ${_rows[GosuSiteTab.bid]?.length ?? 0}'
                        '${bidCheck > 0 ? ' (확인 필요 $bidCheck)' : ''}',
            ),
            // 숫자는 목록 건수, 괄호는 사유를 아직 안 적은 건.
            Tab(
              text: _loading
                  ? '접수취소'
                  : '접수취소 ${_rows[GosuSiteTab.cancel]?.length ?? 0}'
                        '${cancelTodo > 0 ? ' (미기록 $cancelTodo)' : ''}',
            ),
          ],
        ),
      ),
      body: _loading
          ? const AppLoading(message: '홈페이지 문의를 불러오는 중…')
          : _error != null
          ? AppErrorState(message: koreanErrorMessage(_error!), onRetry: _load)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: '이름 · 전화 · 주소 · 담당자',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    _lastSync == null
                        ? '고수 사이트에서 가져옵니다.'
                        : _syncing
                        ? '고수 사이트에서 가져오는 중… (20초 정도)'
                        : '고수에서 가져온 시각 ${formatSeoulMonthDayTime(_lastSync)} · 위 ⟳ 로 지금 가져오기',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: GosuSiteBucketChips(
                                counts: gosuSiteBucketCounts(
                                  _rows[GosuSiteTab.today] ?? const [],
                                ),
                                selected: _todayBucket,
                                onSelected: (b) =>
                                    setState(() => _todayBucket = b),
                              ),
                            ),
                          ),
                          Expanded(
                            child: _list(
                              GosuSiteTab.today,
                              _todayBucket == null
                                  ? '오늘 들어온 홈페이지 문의가 없습니다.'
                                  : '오늘 ${gosuSiteBucketLabel(_todayBucket!)} 건이 없습니다.',
                            ),
                          ),
                        ],
                      ),
                      Column(
                        children: [
                          if (staleCount > 0 || _staleOnly)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FilterChip(
                                  label: Text('지연만 보기 ($staleCount)'),
                                  selected: _staleOnly,
                                  selectedColor: scheme.errorContainer,
                                  onSelected: (v) =>
                                      setState(() => _staleOnly = v),
                                ),
                              ),
                            ),
                          Expanded(
                            child: _list(
                              GosuSiteTab.receiving,
                              '접수중인 홈페이지 문의가 없습니다.',
                            ),
                          ),
                        ],
                      ),
                      Column(
                        children: [
                          SizedBox(
                            // 큰 글씨에서 칩 글자가 위아래로 잘리지 않게.
                            height: MediaQuery.textScalerOf(
                              context,
                            ).scale(48).clamp(48, 80),
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                              children: [
                                if (progressStale > 0 || _progressStaleOnly)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: FilterChip(
                                      label: Text('멈춘 건 $progressStale'),
                                      selected: _progressStaleOnly,
                                      selectedColor: scheme.errorContainer,
                                      onSelected: (v) => setState(
                                        () => _progressStaleOnly = v,
                                      ),
                                    ),
                                  ),
                                for (final k in kGosuProgressStages)
                                  if (!kGosuBidStages.contains(k) &&
                                          progress.any(
                                            (s) => gosuStageFor(s)?.key == k,
                                          ) ||
                                      _stage == k)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        label: Text(
                                          '${kGosuStages.firstWhere((s) => s.key == k).numbered} ${progress.where((s) => gosuStageFor(s)?.key == k).length}',
                                        ),
                                        selected: _stage == k,
                                        onSelected: (v) => setState(
                                          () => _stage = v ? k : null,
                                        ),
                                      ),
                                    ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _list(
                              GosuSiteTab.progress,
                              _stage == null
                                  ? '진행 중인 홈페이지 문의가 없습니다.'
                                  : '이 단계에 해당하는 건이 없습니다.',
                            ),
                          ),
                        ],
                      ),
                      _list(GosuSiteTab.bid, '입찰 중이거나 최근 입찰실패한 건이 없습니다.'),
                      _list(GosuSiteTab.cancel, '최근 30일 접수취소가 없습니다.'),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _list(GosuSiteTab tab, String empty) {
    final rows = _filtered(tab);
    return RefreshIndicator(
      onRefresh: _load,
      child: rows.isEmpty
          ? ListView(
              children: [
                const SizedBox(height: 60),
                AppEmpty(message: empty),
              ],
            )
          : tab == GosuSiteTab.today
          ? ListView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
              children: [
                // 오늘 접수는 접수중 / 접수완료 / 접수취소 로 나눠 보여 준다 (rows 는 이미 그 순서)
                for (final b in GosuSiteBucket.values)
                  if (rows.any((s) => gosuSiteBucket(s) == b)) ...[
                    GosuBucketHeader(
                      bucket: b,
                      count: rows.where((s) => gosuSiteBucket(s) == b).length,
                    ),
                    for (final s in rows.where((x) => gosuSiteBucket(x) == b))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GosuSiteCard(site: s, onTap: () => _open(s)),
                      ),
                  ],
              ],
            )
          : tab == GosuSiteTab.bid
          ? ListView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
              children: [
                // 입찰진행중 / 견적 도착 / 입찰실패(최근 30일) — 각 묶음은 이미 정렬돼 있다
                for (final k in kGosuBidStages)
                  if (rows.any((s) => gosuStageFor(s)?.key == k)) ...[
                    _BidSectionHeader(
                      title: k == GosuStageKey.bidfail
                          ? '입찰실패 (최근 $kGosuBidFailTabDays일)'
                          : kGosuStages.firstWhere((g) => g.key == k).numbered,
                      count: rows
                          .where((s) => gosuStageFor(s)?.key == k)
                          .length,
                    ),
                    for (final s in rows.where(
                      (x) => gosuStageFor(x)?.key == k,
                    ))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GosuSiteCard(
                          site: s,
                          stageNote: gosuBidAgeNote(s),
                          onTap: () => _open(s),
                        ),
                      ),
                  ],
              ],
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 28),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) => GosuSiteCard(
                site: rows[i],
                needsCancelReason:
                    tab == GosuSiteTab.cancel && _needsCancelReason(rows[i]),
                onTap: () => _open(rows[i]),
              ),
            ),
    );
  }
}

class GosuSiteCard extends StatelessWidget {
  const GosuSiteCard({
    super.key,
    required this.site,
    required this.onTap,
    this.needsCancelReason = false,
    this.showSource = false,
    this.scheduleNote,
    this.stageNote,
  });

  /// 「입찰」 탭에서 이 단계에 머문 날 ('입찰 5일째').
  final String? stageNote;

  /// 팔로우 목록에서 이 건의 일정 ('오늘 방문 14:00 · 12/9 통화'). 맨 위에 강조.
  final String? scheduleNote;

  final GosuSite site;
  final VoidCallback onTap;
  final bool needsCancelReason;

  /// 전화 접수와 섞인 목록에서 '홈페이지' 표시.
  final bool showSource;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stale = gosuPipelineStale(site);
    final call = site.lastResult == null
        ? null
        : parseGosuSiteCall(site.lastResult!);
    final canceled = site.workerStatus == kGosuSiteCanceled;
    final receiving = site.workerStatus == kGosuSiteReceiving;
    final stage = gosuStageFor(site);
    final statusColor = canceled
        ? scheme.error
        : receiving
        ? AppTokens.gosuAccent(scheme)
        : scheme.tertiary;
    final mismatch = gosuVisitMismatch(site);
    final measure = gosuMeasureCell(site);
    final detail = gosuStageDetail(site);
    final showSub = !receiving && !canceled && stage != null;

    final lines = <String>[
      '${site.displayPhone} · ${gosuSiteRegion(site)}',
      site.productLabel,
      if (showSub)
        [gosuSubStage(site), ?detail].join(' · ')
      else if (call != null)
        '${call.round}차 통화 · ${call.outcome}${site.lastNextActionAt != null && !canceled ? ' → 다음 ${formatSeoulDate(site.lastNextActionAt)}' : ''}'
      else if (!canceled)
        '통화 기록 없음',
      if (site.onsiteAt != null && !canceled)
        '방문 ${formatSeoulMonthDayTime(site.onsiteAt)}',
      if (measure != null && !canceled) '정밀실측 $measure',
    ];

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border(
              left: BorderSide(
                color: stale != null ? scheme.error : Colors.transparent,
                width: 4,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 단계 이름이 길어도 고객명이 몇 글자만 남지 않게 칩 폭을 줄 절반 남짓으로 묶는다.
              LayoutBuilder(
                builder: (context, box) => Row(
                  children: [
                    Expanded(
                      child: Text(
                        site.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: box.maxWidth * 0.58,
                      ),
                      child: _Chip(
                        text:
                            '${showSource ? '홈페이지 · ' : ''}${gosuStageLabel(site)}',
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              // 접수 시각 · 담당을 한 줄로 (카드 높이 줄이기).
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '접수 ${formatSeoulMonthDayTime(site.receivedAt)} · ',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    TextSpan(
                      text: site.workerName == null
                          ? '담당 미배정'
                          : '담당 ${site.workerName}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: site.workerName == null
                            ? scheme.error
                            : AppTokens.gosuAccent(scheme),
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (stageNote != null) ...[
                const SizedBox(height: 4),
                Text(
                  stageNote!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              if (scheduleNote != null) ...[
                const SizedBox(height: 4),
                Text(
                  '📅 $scheduleNote',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: AppTokens.gosuAccent(scheme),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              for (final l in lines)
                Text(
                  l,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              if (mismatch != null) ...[
                const SizedBox(height: 6),
                Text(
                  '📅 앱 방문일 ${mismatch.app} ≠ 고수 ${mismatch.gosu}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: scheme.error,
                  ),
                ),
              ],
              if (stale != null) ...[
                const SizedBox(height: 6),
                Text(
                  stale.startsWith('🚨') ? stale : '⚠ $stale',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: scheme.error,
                  ),
                ),
              ],
              if (needsCancelReason) ...[
                const SizedBox(height: 6),
                Text(
                  '취소 사유 미기록',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
    );
  }
}

class _BidSectionHeader extends StatelessWidget {
  const _BidSectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Text(
        '$title $count',
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w900,
          color: scheme.onSurface,
        ),
      ),
    );
  }
}
