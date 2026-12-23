import 'dart:async';

import 'package:coad_customer_calls/core/utils/business_card_permissions.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/utils/launcher_utils.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/core/widgets/search_highlight_text.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_batch_screen.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_detail_screen.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_edit_screen.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_widgets.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/business_card.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class BusinessCardListScreen extends ConsumerStatefulWidget {
  const BusinessCardListScreen({super.key, this.showAppBar = true});

  /// 명함 수첩 탭(명함 | 사업자등록증) 안에 넣을 때는 false — 바깥이 제목줄을 그린다.
  final bool showAppBar;

  @override
  ConsumerState<BusinessCardListScreen> createState() =>
      _BusinessCardListScreenState();
}

class _BusinessCardListScreenState
    extends ConsumerState<BusinessCardListScreen> {
  final _queryCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  Timer? _debounce;

  BusinessCardListFilter _filter = BusinessCardListFilter.all;
  BusinessCardSort _sort = BusinessCardSort.recent;
  List<BusinessCard> _items = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  Object? _error;
  String _activeQuery = '';

  /// 탭별 건수(검색어 반영). 못 불러온 탭은 숫자 없이 보인다.
  Map<BusinessCardListFilter, int> _counts = const {};
  int _countSeq = 0;

  /// 빠르게 타이핑하면 늦게 온 이전 검색이 최신 결과를 덮는다 — 마지막 요청만 반영.
  int _requestSeq = 0;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_reload());
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _loadingMore || !_hasMore) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 240) {
      unawaited(_loadMore());
    }
  }

  void _onQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      unawaited(_reload());
    });
  }

  Future<void> _reload({bool keepItems = false}) async {
    final user = ref.read(authControllerProvider);
    if (user == null || !canAccessBusinessCards(user)) {
      setState(() {
        _loading = false;
        _error = '명함 수첩 권한이 없습니다.';
      });
      return;
    }
    final seq = ++_requestSeq;
    setState(() {
      _loading = !keepItems || _items.isEmpty;
      _loadingMore = false;
      _error = null;
      _activeQuery = _queryCtrl.text.trim();
    });
    unawaited(_reloadCounts(user, _activeQuery));
    try {
      final result = await ref
          .read(businessCardRepositoryProvider)
          .list(user: user, query: _activeQuery, filter: _filter, sort: _sort);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _items = result.items;
        _hasMore = result.hasMore;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _requestSeq) return;
      if (keepItems && _items.isNotEmpty) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(koreanErrorMessage(e))),
        );
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _reloadCounts(AppUser user, String query) async {
    final seq = ++_countSeq;
    try {
      final counts = await ref
          .read(businessCardRepositoryProvider)
          .countByFilter(user: user, query: query);
      if (!mounted || seq != _countSeq) return;
      setState(() => _counts = counts);
    } catch (_) {}
  }

  Future<void> _loadMore() async {
    final user = ref.read(authControllerProvider);
    if (user == null || _loadingMore || !_hasMore) return;
    final seq = _requestSeq;
    setState(() => _loadingMore = true);
    try {
      final result = await ref
          .read(businessCardRepositoryProvider)
          .list(
            user: user,
            query: _activeQuery,
            filter: _filter,
            sort: _sort,
            offset: _items.length,
          );
      // 그사이 검색어·필터가 바뀌었으면 이전 목록 뒤에 붙이지 않는다.
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _items = [..._items, ...result.items];
        _hasMore = result.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() => _loadingMore = false);
    }
  }

  /// 명함 등록 버튼: 한 장(촬영·인식 후 확인) 또는 여러 장 한꺼번에.
  Future<void> _chooseCreate() async {
    HapticFeedback.selectionClick();
    final batch = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_card_outlined),
              title: const Text('한 장 등록'),
              subtitle: const Text('촬영·인식 후 내용을 확인하고 저장'),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: const Icon(Icons.collections_outlined),
              title: const Text('여러 장 한번에 등록'),
              subtitle: Text('앨범에서 명함 사진을 최대 $kBusinessCardBatchMax장 골라 일괄 인식'),
              onTap: () => Navigator.pop(ctx, true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || batch == null) return;
    if (batch) {
      await _openBatch();
    } else {
      await _openCreate();
    }
  }

  Future<void> _openBatch() async {
    final List<String> paths;
    try {
      paths = await pickBusinessCardImages();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('사진을 불러오지 못했습니다: ${koreanErrorMessage(e)}')),
      );
      return;
    }
    if (paths.isEmpty || !mounted) return;
    if (paths.length > kBusinessCardBatchMax) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '한 번에 $kBusinessCardBatchMax장까지 — 앞의 $kBusinessCardBatchMax장만 등록합니다.',
          ),
        ),
      );
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BusinessCardBatchScreen(imagePaths: paths),
      ),
    );
    if (saved == true && mounted) unawaited(_reload());
  }

  Future<void> _openCreate() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const BusinessCardEditScreen()),
    );
    if (saved == true && mounted) unawaited(_reload());
  }

  Future<void> _openDetail(BusinessCard card) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            BusinessCardDetailScreen(cardId: card.id, initial: card),
      ),
    );
    if (changed == true && mounted) {
      unawaited(_reload(keepItems: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final user = ref.watch(authControllerProvider);

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: widget.showAppBar
          ? AppBar(
              title: const Text(
                '명함 수첩',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
              ),
              centerTitle: true,
              backgroundColor: scheme.primary,
              foregroundColor: Colors.white,
              titleTextStyle: Theme.of(
                context,
              ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
              iconTheme: const IconThemeData(color: Colors.white),
            )
          : null,
      floatingActionButton: user != null && canAccessBusinessCards(user)
          ? FloatingActionButton.extended(
              heroTag: 'business_card_fab',
              onPressed: _chooseCreate,
              icon: const Icon(Icons.add_card_outlined),
              label: const Text('명함 등록'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: SearchBar(
              controller: _queryCtrl,
              hintText: '이름 · 회사 · 번호 · 주소 · 메모 · 등록자',
              leading: const Icon(Icons.search_rounded, size: 20),
              trailing: _queryCtrl.text.isEmpty
                  ? null
                  : [
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _queryCtrl.clear();
                          unawaited(_reload());
                          setState(() {});
                        },
                      ),
                    ],
              onChanged: (v) {
                setState(() {});
                _onQueryChanged(v);
              },
              onSubmitted: (_) => unawaited(_reload()),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 10),
              ),
              elevation: const WidgetStatePropertyAll(0),
              backgroundColor: WidgetStatePropertyAll(
                scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      _filterChip('전체', BusinessCardListFilter.all, scheme),
                      _filterChip('내가 등록', BusinessCardListFilter.mine, scheme),
                      _filterChip(
                        '비공개',
                        BusinessCardListFilter.privateOnly,
                        scheme,
                      ),
                      _filterChip(
                        '블랙리스트',
                        BusinessCardListFilter.blacklisted,
                        scheme,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<BusinessCardSort>(
                  tooltip: '정렬',
                  initialValue: _sort,
                  onSelected: (value) {
                    if (value == _sort) return;
                    HapticFeedback.selectionClick();
                    setState(() => _sort = value);
                    unawaited(_reload());
                  },
                  itemBuilder: (_) => [
                    for (final s in BusinessCardSort.values)
                      CheckedPopupMenuItem(
                        value: s,
                        checked: s == _sort,
                        child: Text(s.label),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.sort_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _sort.label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody(scheme)),
        ],
      ),
    );
  }

  Widget _filterChip(
    String label,
    BusinessCardListFilter value,
    ColorScheme scheme,
  ) {
    final selected = _filter == value;
    final count = _counts[value];
    return FilterChip(
      label: Text(count == null ? label : '$label $count'),
      selected: selected,
      onSelected: (_) {
        HapticFeedback.selectionClick();
        setState(() => _filter = value);
        unawaited(_reload());
      },
      selectedColor: value == BusinessCardListFilter.blacklisted
          ? scheme.errorContainer
          : scheme.primaryContainer,
      labelStyle: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 13,
        color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
      ),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildBody(ColorScheme scheme) {
    if (_loading) {
      return const AppLoading(message: '명함을 불러오는 중…');
    }
    if (_error != null) {
      return AppErrorState(
        message: koreanErrorMessage(_error!),
        onRetry: () => unawaited(_reload()),
      );
    }
    if (_items.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: AppEmpty(
                icon: Icons.contact_page_outlined,
                message: _activeQuery.isEmpty
                    ? '등록된 명함이 없습니다.'
                    : '검색 결과가 없습니다.',
                detail: _activeQuery.isEmpty
                    ? '명함을 촬영하면 이름·전화번호가 자동으로 채워집니다.'
                    : null,
                actionLabel: _activeQuery.isEmpty ? '명함 등록' : null,
                onAction: _activeQuery.isEmpty ? _openCreate : null,
              ),
            ),
          );
        },
      );
    }
    return RefreshIndicator(
      onRefresh: () => _reload(keepItems: true),
      child: ListView.separated(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
        itemCount: _items.length + (_loadingMore ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index >= _items.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: AppLoading(compact: true)),
            );
          }
          final card = _items[index];
          return _CardTile(
            card: card,
            query: _activeQuery,
            scheme: scheme,
            onTap: () => unawaited(_openDetail(card)),
          );
        },
      ),
    );
  }
}

class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.query,
    required this.scheme,
    required this.onTap,
  });

  final BusinessCard card;
  final String query;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      child: InkWell(
        onTap: onTap,
        // 길게 누르면 상세에 들어가지 않고 전화·문자·복사·연락처 저장.
        onLongPress: () =>
            unawaited(showBusinessCardQuickActions(context, card)),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            children: [
              BusinessCardAvatar(card: card),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: SearchHighlightText(
                            text: card.displayName,
                            query: query,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (card.isBlacklisted)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.block_rounded,
                              size: 16,
                              color: scheme.error,
                            ),
                          ),
                        if (card.isPrivate)
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 16,
                            color: scheme.outline,
                          ),
                      ],
                    ),
                    if (card.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      SearchHighlightText(
                        text: card.subtitle,
                        query: query,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 4),
                    SearchHighlightText(
                      text: [
                        if (card.primaryPhone.isNotEmpty) card.primaryPhone,
                        if (card.officePhone.isNotEmpty &&
                            card.officePhone != card.primaryPhone)
                          card.officePhone,
                        if (card.faxPhone.isNotEmpty) '팩스 ${card.faxPhone}',
                        card.createdByName,
                        formatSeoulDateTime(card.createdAt),
                        if (card.commentCount > 0) '메모 ${card.commentCount}',
                      ].join(' · '),
                      query: query,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.9),
                      ),
                    ),
                    if (query.trim().isNotEmpty) ...[
                      for (final extra in _matchingExtras(card, query)) ...[
                        const SizedBox(height: 2),
                        SearchHighlightText(
                          text: extra,
                          query: query,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              // 번호가 있으면 상세에 들어가지 않고 바로 건다 (휴대폰 우선, 없으면 사무실).
              if (card.primaryPhone.trim().isNotEmpty)
                IconButton.filledTonal(
                  tooltip: '${card.primaryPhone} 전화',
                  onPressed: () =>
                      unawaited(LauncherUtils.makePhoneCall(card.primaryPhone)),
                  icon: const Icon(Icons.call_rounded, size: 20),
                )
              else
                Icon(Icons.chevron_right_rounded, color: scheme.outline),
            ],
          ),
        ),
      ),
    );
  }
}

List<String> _matchingExtras(BusinessCard card, String query) {
  final extras = <String>[];
  if (card.address.isNotEmpty && searchTextMatches(card.address, query)) {
    extras.add(card.address);
  }
  if (card.email.isNotEmpty && searchTextMatches(card.email, query)) {
    extras.add(card.email);
  }
  return extras;
}
