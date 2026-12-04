import 'package:coad_customer_calls/core/utils/business_card_permissions.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/data/business_license_repository.dart';
import 'package:coad_customer_calls/data/checksheet_archive_repository.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/data/support_call_log_repository.dart';
import 'package:coad_customer_calls/data/temp_manager_logic.dart';
import 'package:coad_customer_calls/features/assistant/assistant_intent.dart';
import 'package:coad_customer_calls/features/business_cards/business_book_screen.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_detail_screen.dart';
import 'package:coad_customer_calls/features/business_licenses/business_license_detail_screen.dart';
import 'package:coad_customer_calls/features/checksheet/checksheet_search_screen.dart';
import 'package:coad_customer_calls/features/contract/contract_request_page.dart';
import 'package:coad_customer_calls/features/contract/contract_request_repository.dart';
import 'package:coad_customer_calls/features/customer_support/customer_support_reception_list_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_list_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_detail_screen.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_list_screen.dart';
import 'package:coad_customer_calls/features/home/home_providers.dart';
import 'package:coad_customer_calls/features/issuance/issuance_completed_list_page.dart';
import 'package:coad_customer_calls/features/issuance/issuance_filtered_list_page.dart';
import 'package:coad_customer_calls/features/issuance/issuance_list_kind.dart';
import 'package:coad_customer_calls/features/issuance/issuance_request_provider.dart';
import 'package:coad_customer_calls/features/sales_calls/master_data_provider.dart';
import 'package:coad_customer_calls/features/sales_calls/sales_call_detail_screen.dart';
import 'package:coad_customer_calls/features/sales_calls/sales_call_list_screen.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/models/sales_call.dart';
import 'package:coad_customer_calls/models/temp_manager_override.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 결과 한 줄 — 누르면 [page] 로 간다.
class AssistantItem {
  const AssistantItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.page,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final WidgetBuilder page;
}

class AssistantAnswer {
  const AssistantAnswer({
    required this.title,
    this.items = const [],
    this.message,
    this.openAll,
    this.openAllLabel = '목록 화면으로',
  });

  /// "오늘 미통화 3건" 같은 한 줄.
  final String title;
  final List<AssistantItem> items;

  /// 결과 대신 보여 줄 안내 (권한 없음 등).
  final String? message;

  /// 전체 목록 화면. 없으면 버튼을 숨긴다.
  final WidgetBuilder? openAll;
  final String openAllLabel;
}

/// 창에 한 번에 보여 줄 최대 건수. 나머지는 [AssistantAnswer.openAll] 로.
const int kAssistantMaxItems = 50;

String _join(Iterable<String?> parts) =>
    parts.map((p) => p?.trim() ?? '').where((p) => p.isNotEmpty).join(' · ');

String _ymdHead(String? raw) {
  final s = raw?.trim() ?? '';
  return s.length >= 10 ? s.substring(0, 10) : s;
}

String _shortDate(String? raw) {
  final ymd = _ymdHead(raw);
  if (ymd.length != 10) return ymd;
  return '${int.parse(ymd.substring(5, 7))}/${int.parse(ymd.substring(8, 10))}';
}

/// [AssistantIntent] 를 로그인한 직원 권한으로 실제 조회한다.
class AssistantRunner {
  AssistantRunner(this.ref);

  final WidgetRef ref;

  String get _today => todayYmdSeoul();

  String? get _loginName {
    final n = ref.read(authControllerProvider)?.name.trim();
    return n == null || n.isEmpty ? null : n;
  }

  Future<AssistantAnswer> run(AssistantIntent intent) {
    return switch (intent.tool) {
      AssistantTool.salesUncalled => _salesUncalled(intent),
      AssistantTool.salesFollow => _salesFollow(intent),
      AssistantTool.salesReceptions => _salesReceptions(intent),
      AssistantTool.searchSalesCalls => _searchSalesCalls(intent),
      AssistantTool.searchBusinessCards => _searchBusinessCards(intent),
      AssistantTool.gosuReceiving => _gosuReceiving(),
      AssistantTool.gosuFollow => _gosuFollow(intent),
      AssistantTool.asReceptions => _asReceptions(intent),
      AssistantTool.searchChecksheets => _searchChecksheets(intent),
      AssistantTool.searchBusinessLicenses => _searchBusinessLicenses(intent),
      AssistantTool.searchContractRequests => _searchContractRequests(intent),
      AssistantTool.searchIssuanceRequests => _searchIssuanceRequests(intent),
    };
  }

  // ── 영업 ──────────────────────────────────────────────

  Future<List<TempManagerOverride>> _overrides() async {
    try {
      return await ref.read(tempManagerOverridesProvider.future);
    } catch (_) {
      return const [];
    }
  }

  Future<List<SalesCall>> _onlyMine(List<SalesCall> calls, bool mine) async {
    final me = _loginName;
    if (!mine || me == null) return calls;
    final overrides = await _overrides();
    final now = DateTime.now();
    return calls
        .where((c) => displayAssigneeForCall(c, overrides, now) == me)
        .toList();
  }

  AssistantItem _salesItem(SalesCall c, {bool showFollow = false}) {
    final date = showFollow
        ? '예정 ${_shortDate(c.nextScheduledDate)}'
        : '접수 ${_shortDate(c.callDate ?? c.createdAt)}';
    final region = c.regionLabel ?? c.regionName;
    return AssistantItem(
      title: (c.customerName?.trim().isNotEmpty ?? false)
          ? c.customerName!.trim()
          : (c.customerPhone ?? '(이름 없음)'),
      subtitle: _join([
        date,
        c.customerPhone,
        region,
        // 지역 표시에 담당자가 이미 있으면 다시 붙이지 않는다.
        if (!(region ?? '').contains(c.assignedTo ?? '\u0000')) c.assignedTo,
        c.statusLabel,
      ]),
      icon: Icons.phone_in_talk_rounded,
      page: (_) => SalesCallDetailScreen(id: c.id, initial: c),
    );
  }

  String _mineLabel(bool mine) => mine && _loginName != null ? '내 ' : '';

  Future<AssistantAnswer> _salesUncalled(AssistantIntent intent) async {
    final repo = ref.read(salesCallsRepositoryProvider);
    final mine = intent.flag('mine_only');
    final todayOnly = intent.str('scope') == 'today';
    final from = pendingUncalledFromYmd(_today);
    final raw = todayOnly
        ? await repo.fetchCallsAllPages(
            date: _today,
            uncalledOnly: true,
            includeCallHistory: false,
            cacheLocally: false,
          )
        : await repo.fetchCallsAllPages(
            fromDate: from,
            uncalledOnly: true,
            includeCallHistory: false,
            cacheLocally: false,
          );
    final calls = await _onlyMine(raw, mine);
    final me = mine ? _loginName : null;
    return AssistantAnswer(
      title:
          '${_mineLabel(mine)}${todayOnly ? '오늘' : '처리할'} 미통화 ${calls.length}건',
      items: calls.map(_salesItem).toList(),
      openAll: (_) => todayOnly
          ? SalesCallListScreen(
              mode: ListQueryMode.incomplete,
              date: _today,
              initialAssignee: me,
            )
          : SalesCallListScreen(
              mode: ListQueryMode.pendingUncalled,
              date: from,
              initialAssignee: me,
            ),
    );
  }

  Future<AssistantAnswer> _salesFollow(AssistantIntent intent) async {
    final repo = ref.read(salesCallsRepositoryProvider);
    final mine = intent.flag('mine_only');
    final me = mine ? _loginName : null;
    final when = intent.str('when') ?? 'today';
    final today = _today;

    final (String start, String end, String label) = switch (when) {
      'overdue' => (
        addDaysToYmd(today, -overdueFollowLookbackDays),
        addDaysToYmd(today, -1),
        '지연 팔로우',
      ),
      'tomorrow' => (addDaysToYmd(today, 1), addDaysToYmd(today, 1), '내일 팔로우'),
      'this_week' => (
        seoulWeekRangeContaining(today).$1,
        seoulWeekRangeContaining(today).$2,
        '이번 주 팔로우',
      ),
      'date' when _validYmd(intent.str('date')) => (
        intent.str('date')!,
        intent.str('date')!,
        '${_shortDate(intent.str('date'))} 팔로우',
      ),
      _ => (today, today, '오늘 팔로우'),
    };

    final raw = await repo.fetchCallsAllPages(
      followRangeStart: start,
      followRangeEndInclusive: end,
      incompleteOnly: true,
      excludeSimpleInquiries: true,
      includeCallHistory: false,
      cacheLocally: false,
    );
    final calls = await _onlyMine(raw, mine);
    calls.sort(
      (a, b) =>
          (a.nextScheduledDate ?? '').compareTo(b.nextScheduledDate ?? ''),
    );
    return AssistantAnswer(
      title: '${_mineLabel(mine)}$label ${calls.length}건',
      items: calls.map((c) => _salesItem(c, showFollow: true)).toList(),
      openAll: (_) => when == 'overdue'
          ? SalesCallListScreen(
              mode: ListQueryMode.overdueFollow,
              date: today,
              initialAssignee: me,
            )
          : SalesCallListScreen(
              mode: ListQueryMode.followRange,
              date: start,
              dateEndInclusive: end,
              initialAssignee: me,
            ),
    );
  }

  Future<AssistantAnswer> _salesReceptions(AssistantIntent intent) async {
    final repo = ref.read(salesCallsRepositoryProvider);
    final d = intent.str('date');
    final day = _validYmd(d) ? d! : _today;
    final calls = await repo.fetchCallsAllPages(
      date: day,
      includeCallHistory: false,
      cacheLocally: false,
    );
    final label = day == _today ? '오늘' : _shortDate(day);
    return AssistantAnswer(
      title: '$label 영업 접수 ${calls.length}건',
      items: calls.map(_salesItem).toList(),
      openAll: (_) => SalesCallListScreen(
        mode: ListQueryMode.dateRange,
        date: day,
        dateEndInclusive: day,
      ),
    );
  }

  Future<AssistantAnswer> _searchSalesCalls(AssistantIntent intent) async {
    final q = intent.str('query') ?? '';
    if (q.isEmpty) {
      return const AssistantAnswer(
        title: '영업 접수 검색',
        message: '찾을 이름이나 번호를 말해 주세요.',
      );
    }
    final calls = await ref
        .read(salesCallsRepositoryProvider)
        .searchCalls(q, limit: kAssistantMaxItems);
    return AssistantAnswer(
      title: '영업 접수 "$q" ${calls.length}건',
      items: calls.map(_salesItem).toList(),
    );
  }

  // ── 명함 ──────────────────────────────────────────────

  Future<AssistantAnswer> _searchBusinessCards(AssistantIntent intent) async {
    final user = ref.read(authControllerProvider);
    if (!canAccessBusinessCards(user)) {
      return const AssistantAnswer(title: '명함 찾기', message: '명함 수첩 권한이 없습니다.');
    }
    final q = intent.str('query') ?? '';
    final result = await ref
        .read(businessCardRepositoryProvider)
        .list(user: user!, query: q, limit: kAssistantMaxItems);
    return AssistantAnswer(
      title: q.isEmpty
          ? '최근 명함 ${result.items.length}건'
          : '명함 "$q" ${result.items.length}건',
      items: result.items
          .map(
            (c) => AssistantItem(
              title: c.displayName,
              subtitle: _join([
                if (c.name.isNotEmpty) c.company,
                c.title,
                c.primaryPhone,
                c.email,
              ]),
              icon: Icons.contact_page_rounded,
              page: (_) => BusinessCardDetailScreen(cardId: c.id, initial: c),
            ),
          )
          .toList(),
      openAll: (_) => const BusinessBookScreen(),
      openAllLabel: '명함 수첩으로',
    );
  }

  // ── 자동문의고수 ──────────────────────────────────────

  Future<AssistantAnswer> _gosuReceiving() async {
    final sites = await ref.read(gosuSitesRepositoryProvider).fetchReceiving();
    return AssistantAnswer(
      title: '자동문의고수 접수중 ${sites.length}건',
      items: sites.map(_gosuSiteItem).toList(),
      openAll: (_) =>
          const GosuSiteListScreen(initialTab: GosuSiteTab.receiving),
    );
  }

  AssistantItem _gosuSiteItem(GosuSite s) => AssistantItem(
    title: (s.customerName?.trim().isNotEmpty ?? false)
        ? s.customerName!.trim()
        : (s.customerPhone ?? '고수 문의'),
    subtitle: _join([
      '접수 ${s.receivedAt.month}/${s.receivedAt.day}',
      s.customerPhone,
      s.area,
      s.productName,
      s.workerName,
    ]),
    icon: Icons.language_rounded,
    page: (_) => GosuSiteDetailScreen(initial: s),
  );

  Future<AssistantAnswer> _gosuFollow(AssistantIntent intent) async {
    final repo = ref.read(gosuSalesCallsRepositoryProvider);
    final overdue = intent.str('when') == 'overdue';
    final List<GosuSalesCall> calls = overdue
        ? await repo.fetchOverdueFollowUps()
        : (await repo.fetchCallsPage(
            mode: GosuListMode.awaitingFollowUp,
            limit: kAssistantMaxItems,
          )).items;
    return AssistantAnswer(
      title: overdue
          ? '고수 지연 팔로업 ${calls.length}건'
          : '고수 팔로업 대기 ${calls.length}건${calls.length >= kAssistantMaxItems ? '+' : ''}',
      items: calls
          .map(
            (c) => AssistantItem(
              title: (c.customerName?.trim().isNotEmpty ?? false)
                  ? c.customerName!.trim()
                  : (c.customerPhone ?? '고수 건'),
              subtitle: _join([
                if (c.nextScheduledDate != null)
                  '예정 ${_shortDate(c.nextScheduledDate)}',
                c.customerPhone,
                c.regionName,
                c.assignedTo,
              ]),
              icon: Icons.support_agent_rounded,
              page: (_) => GosuCallDetailScreen(id: c.id, initial: c),
            ),
          )
          .toList(),
      openAll: overdue
          ? null
          : (_) => const GosuCallListScreen(
              mode: GosuListMode.awaitingFollowUp,
              title: '팔로업 대기',
            ),
    );
  }

  // ── A/S ───────────────────────────────────────────────

  Future<AssistantAnswer> _asReceptions(AssistantIntent intent) async {
    final repo = ref.read(supportCallLogRepositoryProvider);
    final filter = intent.str('filter') ?? 'pending';
    final today = _today;
    final List<SupportCallLog> logs;
    final String label;
    final WidgetBuilder openAll;
    switch (filter) {
      case 'today':
        logs = await repo.list(fromYmd: today, toYmdInclusive: today);
        label = '오늘 A/S 접수';
        openAll = (_) => CustomerSupportReceptionListScreen(
          title: '오늘 A/S 접수',
          fromYmd: today,
          toYmdInclusive: today,
        );
      case 'incomplete':
        logs = await repo.list(incompleteOnly: true);
        label = 'A/S 미완료';
        openAll = (_) => const CustomerSupportReceptionListScreen(
          title: '현장 · 미완료',
          incompleteOnly: true,
        );
      default:
        logs = await repo.list(pendingOnly: true);
        label = 'A/S 접수·미처리';
        openAll = (_) => const CustomerSupportReceptionListScreen(
          title: '접수 · 미처리',
          pendingOnly: true,
        );
    }
    return AssistantAnswer(
      title: '$label ${logs.length}건',
      items: logs
          .map(
            (l) => AssistantItem(
              title: l.customerName.trim().isNotEmpty
                  ? l.customerName.trim()
                  : (l.customerPhone.isNotEmpty ? l.customerPhone : 'A/S 접수'),
              subtitle: _join([
                if (l.createdAt != null)
                  '접수 ${l.createdAt!.toLocal().month}/${l.createdAt!.toLocal().day}',
                l.customerPhone,
                l.issue.replaceAll('\n', ' '),
              ]),
              icon: Icons.build_circle_rounded,
              page: (_) => CustomerSupportReceptionDetailScreen(log: l),
            ),
          )
          .toList(),
      openAll: openAll,
    );
  }

  // ── 체크시트 ──────────────────────────────────────────

  Future<AssistantAnswer> _searchChecksheets(AssistantIntent intent) async {
    final user = ref.read(authControllerProvider);
    if (!canViewChecksheets(user)) {
      return const AssistantAnswer(
        title: '체크시트 찾기',
        message: '체크시트 보기 권한이 없습니다.',
      );
    }
    final q = intent.str('query') ?? '';
    final year = intent.integer('year');
    final month = intent.integer('month');
    final result = await ref
        .read(checksheetArchiveRepositoryProvider)
        .search(
          query: q,
          year: year,
          month: (month != null && month >= 1 && month <= 12) ? month : null,
          limit: kAssistantMaxItems,
          userId: user?.id,
        );
    final when = [
      if (year != null) '$year년',
      if (month != null) '$month월',
    ].join(' ');
    final label = _join([if (q.isNotEmpty) '"$q"', when]);
    return AssistantAnswer(
      title: '체크시트 ${label.isEmpty ? '최근' : label} ${result.totalSites}곳',
      items: result.sites
          .map(
            (site) => AssistantItem(
              title: site.siteName,
              subtitle: _join([
                if (site.regDate != null) '등록 ${_shortDate(site.regDate)}',
                site.modelName,
                '${site.checksheetCount}장',
              ]),
              icon: Icons.fact_check_rounded,
              page: (_) =>
                  checksheetSiteGalleryPage(ref, site, highlightQuery: q),
            ),
          )
          .toList(),
      openAll: (_) => ChecksheetSearchScreen(initialQuery: q),
      openAllLabel: '체크시트 화면으로',
    );
  }

  // ── 사업자등록증 ──────────────────────────────────────

  Future<AssistantAnswer> _searchBusinessLicenses(
    AssistantIntent intent,
  ) async {
    final user = ref.read(authControllerProvider);
    if (!canAccessBusinessLicenses(user)) {
      return const AssistantAnswer(
        title: '사업자등록증 찾기',
        message: '사업자등록증 보관함 권한이 없습니다.',
      );
    }
    final q = intent.str('query') ?? '';
    final result = await ref
        .read(businessLicenseRepositoryProvider)
        .list(user: user!, query: q, limit: kAssistantMaxItems);
    return AssistantAnswer(
      title: q.isEmpty
          ? '최근 사업자등록증 ${result.items.length}건'
          : '사업자등록증 "$q" ${result.items.length}건',
      items: result.items
          .map(
            (b) => AssistantItem(
              title: b.companyName.trim().isNotEmpty ? b.companyName : b.bizNo,
              subtitle: _join([b.bizNo, b.representative, b.address]),
              icon: Icons.badge_rounded,
              page: (_) => BusinessLicenseDetailScreen(initial: b),
            ),
          )
          .toList(),
      openAll: (_) => const BusinessBookScreen(initialTab: 1),
      openAllLabel: '보관함으로',
    );
  }

  // ── 계약 요청 ─────────────────────────────────────────

  Future<AssistantAnswer> _searchContractRequests(
    AssistantIntent intent,
  ) async {
    final user = ref.read(authControllerProvider);
    final q = (intent.str('query') ?? '').toLowerCase();
    final status = intent.str('status') ?? 'all';
    final res = await ref
        .read(contractRequestRepositoryProvider)
        .list(user?.id ?? '');
    final rows = res.requests.where((r) {
      if (status != 'all' && r.status != status) return false;
      if (q.isEmpty) return true;
      final blob = [
        r.requestNo,
        r.clientName,
        r.siteName,
        r.siteAddress,
        r.clientAddress,
        r.items,
        r.requesterName,
      ].join(' ').toLowerCase();
      return blob.contains(q);
    }).toList();
    final label = _join([
      if (q.isNotEmpty) '"$q"',
      if (status != 'all') status,
    ]);
    return AssistantAnswer(
      title: '계약 요청 ${label.isEmpty ? '' : '$label '}${rows.length}건',
      items: rows
          .map(
            (r) => AssistantItem(
              title: _join([r.requestNo, r.clientName]),
              subtitle: _join([
                r.status,
                r.siteName,
                r.requesterName,
                if (r.createdAt != null)
                  '${r.createdAt!.toLocal().month}/${r.createdAt!.toLocal().day}',
              ]),
              icon: Icons.description_rounded,
              page: (_) => const ContractRequestPage(),
            ),
          )
          .toList(),
      openAll: (_) => const ContractRequestPage(),
      openAllLabel: '계약 요청 화면으로',
    );
  }

  // ── 발급 요청 ─────────────────────────────────────────

  Future<AssistantAnswer> _searchIssuanceRequests(
    AssistantIntent intent,
  ) async {
    final service = ref.read(issuanceRequestServiceProvider);
    final q = intent.str('query') ?? '';
    final domainArg = intent.str('domain') ?? 'all';
    final domains = switch (domainArg) {
      'tax_invoice' => const [IssuanceDomain.taxInvoice],
      'performance_bond' => const [IssuanceDomain.performanceBond],
      _ => IssuanceDomain.values,
    };
    final rows = <IssuanceRequestRow>[];
    for (final d in domains) {
      rows.addAll(await service.fetchRows(d));
    }
    final seen = <String>{};
    final matched =
        rows
            .where((r) => issuanceRowMatchesQuery(r, q))
            .where((r) => seen.add('${r.domain.name}:${r.master['id']}'))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final kindLabel = switch (domainArg) {
      'tax_invoice' => '세금계산서',
      'performance_bond' => '이행증권',
      _ => '발급',
    };
    return AssistantAnswer(
      title: '$kindLabel 요청 ${q.isEmpty ? '' : '"$q" '}${matched.length}건',
      items: matched.map((r) {
        final masterId = r.master['id']?.toString();
        final tax = r.domain == IssuanceDomain.taxInvoice;
        return AssistantItem(
          title: r.title,
          subtitle: _join([
            tax ? '세금계산서' : '이행증권',
            r.createdAtText,
            r.subtitle,
          ]),
          icon: tax ? Icons.receipt_long_rounded : Icons.verified_rounded,
          page: (_) => r.isCompleted && !r.isPartial
              ? IssuanceCompletedListPage(
                  domain: r.domain,
                  openMasterId: masterId,
                )
              : IssuanceFilteredListPage(
                  domain: r.domain,
                  kind: IssuanceListKind.all,
                  openMasterId: masterId,
                ),
        );
      }).toList(),
    );
  }
}

bool _validYmd(String? s) =>
    s != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s);
