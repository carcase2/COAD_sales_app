import 'dart:convert';
import 'dart:math' show min;

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/data/app_dependencies.dart';
import 'package:coad_customer_calls/features/issuance/issuance_list_kind.dart';
import 'package:coad_customer_calls/features/issuance/tax_invoice_calc.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum IssuanceDomain { taxInvoice, performanceBond }

/// 웹 `IssuanceInnerTab` 과 대응 (Flutter 메인 UI는 request / all / issued 만 사용).
enum IssuanceRowKind { request, partial, completed, issued, cancelled }

typedef IssuanceLaunchTarget = ({
  IssuanceDomain domain,
  bool showCompleted,
  String? masterId,
  String? issueId,
  IssuanceListKind? listKind,
});
final pendingIssuanceLaunchProvider = StateProvider<IssuanceLaunchTarget?>(
  (ref) => null,
);

class IssuanceRequestRow {
  IssuanceRequestRow({
    required this.master,
    required this.issue,
    required this.domain,
    required this.kind,
    this.issuedPct = 0,
    this.remainingPct = 0,
    this.leftoverPct,
  });

  final Map<String, dynamic> master;
  final Map<String, dynamic>? issue;
  final IssuanceDomain domain;
  final IssuanceRowKind kind;
  final double issuedPct;

  /// 100% − 발급된 % (요청 중인 %는 빼지 않음).
  final double remainingPct;

  /// 100% − 발급된 % − 요청 중인 %. 모르면 null.
  final double? leftoverPct;

  bool get isCompleted =>
      kind == IssuanceRowKind.issued ||
      kind == IssuanceRowKind.completed ||
      kind == IssuanceRowKind.partial;

  bool get isRequest => kind == IssuanceRowKind.request;

  bool get isPartial => kind == IssuanceRowKind.partial;

  /// 이미 일부 발급된 계산서의 잔여분 요청.
  /// 취소는 계산서 전체에 걸리므로 이런 건에는 취소를 내주지 않는다.
  bool get isLeftoverRequest => isRequest && issuedPct > 0;

  /// 아직 요청하지 않은 잔여 %. 첫 요청이 30%면 70.
  int get leftoverRequestPct {
    final leftover = leftoverPct;
    if (leftover != null) return leftover.round().clamp(0, 100);
    if (issuedPct > 0) return remainingPct.round().clamp(0, 100);
    final first = num.tryParse('${master['percentage']}')?.toDouble() ?? 100;
    return (100 - first).round().clamp(0, 100);
  }

  /// 세금계산서 이번 요청 비율(%). 요청 이력이 없으면 계산서 비율.
  double get requestPct {
    double? pct(Object? v) => num.tryParse('${v ?? ''}')?.toDouble();
    final fromIssue = pct(issue?['percentage']);
    if (fromIssue != null) return fromIssue;
    final fromMaster = pct(master['percentage']) ?? 100;
    return fromMaster == 0 ? 100 : fromMaster;
  }

  /// 이번 요청 금액 = 계산서 총액 × 요청 비율 (인트라넷 `getRequestRowView`).
  /// 첫 긴급 요청은 이력에 전체 금액이 저장돼 있어 이력 금액을 쓰지 않는다.
  int get requestTotal {
    final total = num.tryParse('${master['total_amount'] ?? ''}') ?? 0;
    return (total * requestPct / 100).round();
  }

  /// 계산서 전체가 아니라 일부만 요청한 건.
  bool get isPartialAmountRequest =>
      domain == IssuanceDomain.taxInvoice && isRequest && requestPct < 100;

  DateTime get createdAt {
    final raw = issue?['created_at'] ?? master['created_at'];
    return DateTime.tryParse((raw ?? '').toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  String get createdAtText {
    final dt = createdAt;
    if (dt.millisecondsSinceEpoch == 0) return '날짜 없음';
    return ymdSeoulFromDateTime(dt);
  }

  String get title {
    if (domain == IssuanceDomain.taxInvoice) {
      return (master['customer_name'] ?? '세금계산서 요청').toString();
    }
    return (master['company_name'] ?? master['bond_type'] ?? '이행증권 요청')
        .toString();
  }

  String get subtitle {
    final requester = (master['requester'] ?? master['created_by'] ?? '')
        .toString();
    final status = _statusLabel((master['status'] ?? '').toString());
    if (isPartial && domain == IssuanceDomain.taxInvoice) {
      return '부분발급 · ${remainingPct.round()}% 남음 · 담당: $requester';
    }
    return '상태: $status${requester.isNotEmpty ? ' · 담당: $requester' : ''}';
  }

  String _statusLabel(String raw) {
    switch (raw.toLowerCase()) {
      case 'pending':
        return '대기';
      case 'in_progress':
      case 'inprogress':
        return '진행중';
      case 'completed':
      case 'complete':
        return '완료';
      case 'cancelled':
      case 'canceled':
      case 'cancel':
        return '취소';
      default:
        return raw.isEmpty ? '-' : raw;
    }
  }

  bool get isCancelled => IssuanceRequestService.isCancelledStatus(
    (master['status'] ?? '').toString(),
  );
}

String issuanceRequestOwnerName(IssuanceRequestRow row) {
  final requester = (row.master['requester'] ?? '').toString().trim();
  if (requester.isNotEmpty) return requester;
  return (row.master['created_by'] ?? '').toString().trim();
}

final _ownerSpaceRe = RegExp(r'\s+');

/// 이름 비교용 정규화 — 공백 차이("김경덕 " vs "김경덕")·연속 공백·대소문자 무시.
String _normalizeOwnerName(String raw) =>
    raw.trim().replaceAll(_ownerSpaceRe, ' ').toLowerCase();

/// 내 요청 판별.
///
/// DB(웹 포함)가 requester/created_by에 이름 또는 사번이 저장될 수 있어
/// [userName]·[userId]와 issue `issued_by`까지 함께 비교한다.
bool issuanceIsOwnRequest(
  IssuanceRequestRow row,
  String? userName, {
  String? userId,
}) {
  final me = _normalizeOwnerName(userName ?? '');
  final meId = (userId ?? '').trim().toLowerCase();
  if (me.isEmpty && meId.isEmpty) return false;

  final requester =
      _normalizeOwnerName((row.master['requester'] ?? '').toString());
  final createdBy =
      _normalizeOwnerName((row.master['created_by'] ?? '').toString());
  if (me.isNotEmpty && (requester == me || createdBy == me)) return true;
  if (meId.isNotEmpty && (requester == meId || createdBy == meId)) {
    return true;
  }

  final issuedBy =
      _normalizeOwnerName((row.issue?['issued_by'] ?? '').toString());
  if (me.isNotEmpty && issuedBy.isNotEmpty && issuedBy == me) return true;
  if (meId.isNotEmpty && issuedBy.isNotEmpty && issuedBy == meId) {
    return true;
  }

  return false;
}

List<IssuanceRequestRow> sortIssuanceRowsOwnFirst(
  List<IssuanceRequestRow> rows,
  String? userName,
) {
  final sorted = List<IssuanceRequestRow>.from(rows);
  sorted.sort((a, b) {
    final aOwn = issuanceIsOwnRequest(a, userName);
    final bOwn = issuanceIsOwnRequest(b, userName);
    if (aOwn != bOwn) return aOwn ? -1 : 1;
    return b.createdAt.compareTo(a.createdAt);
  });
  return sorted;
}

({List<IssuanceRequestRow> mine, List<IssuanceRequestRow> others})
splitIssuanceRowsByOwner(
  List<IssuanceRequestRow> rows,
  String? userName,
) {
  final mine = <IssuanceRequestRow>[];
  final others = <IssuanceRequestRow>[];
  for (final row in sortIssuanceRowsOwnFirst(rows, userName)) {
    if (issuanceIsOwnRequest(row, userName)) {
      mine.add(row);
    } else {
      others.add(row);
    }
  }
  return (mine: mine, others: others);
}

class IssuanceRequestService {
  IssuanceRequestService({AppDependencies? deps}) : _deps = deps;

  final AppDependencies? _deps;

  SupabaseClient get _client => Supabase.instance.client;

  static bool isCancelledStatus(String raw) {
    final normalized = raw.trim().toLowerCase();
    switch (normalized) {
      case 'cancelled':
      case 'canceled':
      case 'cancel':
        return true;
      default:
        return normalized == '취소';
    }
  }

  Future<IssuanceRequestRow?> fetchRowByMasterId({
    required IssuanceDomain domain,
    required String masterId,
    String? issueId,
  }) async {
    final rows = await fetchRows(domain);
    final mid = masterId.trim();
    if (mid.isEmpty) return null;
    final iid = issueId?.trim() ?? '';
    IssuanceRequestRow? fallback;
    for (final row in rows) {
      if (row.master['id']?.toString() != mid) continue;
      fallback ??= row;
      if (iid.isEmpty || row.issue?['id']?.toString() == iid) return row;
    }
    return fallback;
  }

  Future<List<IssuanceRequestRow>> searchOwnRecentMasters({
    required IssuanceDomain domain,
    required String userName,
    String? userId,
    String query = '',
    int limit = 8,
    List<IssuanceRequestRow>? rows,
  }) async {
    final q = query.trim();
    rows ??= await fetchRows(domain);
    final mine = rows.where((row) {
      return issuanceIsOwnRequest(row, userName, userId: userId);
    }).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final deduped = _dedupeIssuanceRowsByMaster(mine);
    final filtered = q.isEmpty
        ? deduped
        : deduped.where((row) => issuanceRowMatchesQuery(row, q)).toList();
    if (filtered.length <= limit) return filtered;
    return filtered.take(limit).toList();
  }

  static const _pageSize = 1000;
  static const _idChunk = 150;
  static const _parallelChunks = 4;

  /// 서버는 한 번에 1,000행까지만 준다 — id 순으로 나눠 끝까지 받는다.
  Future<List<Map<String, dynamic>>> _fetchAllPages(
    PostgrestFilterBuilder<PostgrestList> Function() query,
  ) async {
    final all = <Map<String, dynamic>>[];
    for (var from = 0; ; from += _pageSize) {
      final page = await query()
          .order('id', ascending: true)
          .range(from, from + _pageSize - 1);
      all.addAll(page);
      if (page.length < _pageSize) return all;
    }
  }

  /// id 목록이 길면 주소 길이·행 수 제한에 걸리므로 나눠서 동시에 받는다.
  Future<List<Map<String, dynamic>>> _fetchIssuesByIds({
    required String table,
    required String columns,
    required String idColumn,
    required List<Object> ids,
  }) async {
    final chunks = [
      for (var i = 0; i < ids.length; i += _idChunk)
        ids.sublist(i, min(i + _idChunk, ids.length)),
    ];
    final all = <Map<String, dynamic>>[];
    for (var i = 0; i < chunks.length; i += _parallelChunks) {
      final pages = await Future.wait([
        for (final chunk in chunks.skip(i).take(_parallelChunks))
          _fetchAllPages(
            () => _client.from(table).select(columns).inFilter(idColumn, chunk),
          ),
      ]);
      for (final page in pages) {
        all.addAll(page);
      }
    }
    return all;
  }

  Future<List<IssuanceRequestRow>> fetchRows(IssuanceDomain domain) async {
    return domain == IssuanceDomain.taxInvoice
        ? _fetchTaxInvoiceRequests()
        : _fetchPerformanceBondRequests();
  }

  /// 웹 `issuanceRequestBadgeCounts.ts` 와 동일한 발급요청 건수.
  Future<int> fetchRequestBadgeCount(IssuanceDomain domain) async {
    return domain == IssuanceDomain.taxInvoice
        ? _fetchTaxRequestBadgeCount()
        : _fetchBondRequestBadgeCount();
  }

  /// 하단 탭 배지 — 내 발급대기 건수(경량 count API).
  Future<int> fetchMyRequestBadgeCount(
    IssuanceDomain domain, {
    required String? userName,
    String? userId,
  }) async {
    return domain == IssuanceDomain.taxInvoice
        ? _fetchTaxRequestBadgeCount(
            ownerName: userName,
            ownerId: userId,
          )
        : _fetchBondRequestBadgeCount(
            ownerName: userName,
            ownerId: userId,
          );
  }

  bool _matchesOwnerFilter(
    Map<String, dynamic> row, {
    required String ownerName,
    required String ownerId,
  }) {
    if (ownerName.isEmpty && ownerId.isEmpty) return true;
    final requester =
        _normalizeOwnerName((row['requester'] ?? '').toString());
    final createdBy =
        _normalizeOwnerName((row['created_by'] ?? '').toString());
    if (ownerName.isNotEmpty &&
        (requester == ownerName || createdBy == ownerName)) {
      return true;
    }
    if (ownerId.isNotEmpty &&
        (requester == ownerId || createdBy == ownerId)) {
      return true;
    }
    return false;
  }

  Future<int> _fetchTaxRequestBadgeCount({
    String? ownerName,
    String? ownerId,
  }) async {
    final owner = _normalizeOwnerName(ownerName ?? '');
    final ownerKey = (ownerId ?? '').trim().toLowerCase();
    final filterByOwner = owner.isNotEmpty || ownerKey.isNotEmpty;

    final invoicesRes = await _fetchAllPages(
      () => _client
        .from('tax_invoices')
        .select('id, invoice_image_url, percentage, status, requester, created_by')
        // 일부 발급(in_progress)된 건에도 잔여분 요청이 남아 있을 수 있다.
        .inFilter('status', ['pending', 'in_progress']),
    );
    var invoices = List<Map<String, dynamic>>.from(invoicesRes);
    if (filterByOwner) {
      invoices = invoices
          .where(
            (row) => _matchesOwnerFilter(
              row,
              ownerName: owner,
              ownerId: ownerKey,
            ),
          )
          .toList();
    }
    if (invoices.isEmpty) return 0;

    final invoiceIds =
        invoices.map((e) => e['id']).whereType<Object>().toList();
    final issuesRes = await _fetchIssuesByIds(
      table: 'tax_invoice_issues',
      columns: 'tax_invoice_id, invoice_image_url',
      idColumn: 'tax_invoice_id',
      ids: invoiceIds,
    );
    final issuesByInvoice = <dynamic, List<Map<String, dynamic>>>{};
    for (final issue in List<Map<String, dynamic>>.from(issuesRes)) {
      final id = issue['tax_invoice_id'];
      issuesByInvoice.putIfAbsent(id, () => []);
      issuesByInvoice[id]!.add(issue);
    }

    var count = 0;
    for (final invoice in invoices) {
      final issues =
          issuesByInvoice[invoice['id']] ?? const <Map<String, dynamic>>[];
      count += taxRequestRows(invoice: invoice, issues: issues).length;
    }
    return count;
  }

  Future<int> _fetchBondRequestBadgeCount({
    String? ownerName,
    String? ownerId,
  }) async {
    final owner = _normalizeOwnerName(ownerName ?? '');
    final ownerKey = (ownerId ?? '').trim().toLowerCase();
    final filterByOwner = owner.isNotEmpty || ownerKey.isNotEmpty;

    final bondsRes = await _fetchAllPages(
      () => _client
        .from('performance_bonds')
        .select('id, status, bond_image_url, requester, created_by')
        .inFilter('status', ['pending', 'draft']),
    );
    var bonds = List<Map<String, dynamic>>.from(bondsRes);
    if (filterByOwner) {
      bonds = bonds
          .where(
            (row) => _matchesOwnerFilter(
              row,
              ownerName: owner,
              ownerId: ownerKey,
            ),
          )
          .toList();
    }
    if (bonds.isEmpty) return 0;

    final bondIds = bonds.map((b) => b['id']).whereType<Object>().toList();
    if (bondIds.isEmpty) return 0;

    final issuesRes = await _fetchIssuesByIds(
      table: 'performance_bond_issues',
      columns: 'performance_bond_id, bond_image_url',
      idColumn: 'performance_bond_id',
      ids: bondIds,
    );
    final issues = List<Map<String, dynamic>>.from(issuesRes);
    final issuesByBond = <dynamic, List<Map<String, dynamic>>>{};
    for (final issue in issues) {
      final id = issue['performance_bond_id'];
      issuesByBond.putIfAbsent(id, () => []);
      issuesByBond[id]!.add(issue);
    }

    var count = 0;
    for (final bond in bonds) {
      final bondIssues = issuesByBond[bond['id']] ?? const [];
      final hasIssued =
          bondIssues.any((i) => _hasText(i['bond_image_url'])) ||
          _hasText(bond['bond_image_url']);
      if (hasIssued) continue;
      if (bondIssues.isEmpty) {
        count += 1;
      } else {
        count += bondIssues
            .where((i) => !_hasText(i['bond_image_url']))
            .length;
      }
    }
    return count;
  }

  Future<List<IssuanceRequestRow>> fetchCancelledRows(
    IssuanceDomain domain,
  ) async {
    return domain == IssuanceDomain.taxInvoice
        ? _fetchCancelledTaxInvoices()
        : _fetchCancelledPerformanceBonds();
  }

  Future<void> cancelMaster({
    required IssuanceDomain domain,
    required String masterId,
    required String cancelledBy,
    required String cancelReason,
  }) async {
    if (domain == IssuanceDomain.performanceBond) {
      await _cancelPerformanceBond(
        masterId: masterId,
        cancelledBy: cancelledBy,
        cancelReason: cancelReason,
      );
      return;
    }
    await _cancelViaSupabase(
      table: 'tax_invoices',
      masterId: masterId,
      cancelledBy: cancelledBy,
      cancelReason: cancelReason,
    );
  }

  /// 웹 `handleCancelBond` 와 동일 — RPC/API로 status를 cancelled로 저장한다.
  Future<void> _cancelPerformanceBond({
    required String masterId,
    required String cancelledBy,
    required String cancelReason,
  }) async {
    final reason = cancelReason.trim();
    final userName = cancelledBy.trim();

    try {
      await _client.rpc<void>(
        'cancel_performance_bond',
        params: {
          'p_bond_id': masterId,
          'p_user_name': userName,
          'p_cancel_reason': reason,
        },
      );
      return;
    } on PostgrestException catch (e) {
      final code = e.code ?? '';
      final message = e.message;
      if (code == 'PGRST202' ||
          code == '42883' ||
          message.contains('cancel_performance_bond')) {
        // RPC 미배포 환경 — 아래 API/Supabase 폴백
      } else {
        throw Exception(_postgrestErrorMessage(e));
      }
    }

    final base = _deps?.effectiveBaseUrl.trim() ?? '';
    final payload = {
      'user_name': userName,
      'status': 'cancelled',
      'cancel_reason': reason,
      'cancelled_by': userName,
      'cancelled_at': DateTime.now().toUtc().toIso8601String(),
    };

    if (base.isNotEmpty) {
      final res = await _deps!.transport.request(
        baseUrl: base,
        method: 'PATCH',
        path: '/api/performance-bonds/$masterId',
        jsonBody: payload,
      );
      if (res.statusCode >= 200 && res.statusCode < 300) return;
      final message = _parseApiErrorMessage(res.body);
      throw Exception(
        message ?? '이행증권 취소에 실패했습니다. (${res.statusCode})',
      );
    }

    await _cancelViaSupabase(
      table: 'performance_bonds',
      masterId: masterId,
      cancelledBy: userName,
      cancelReason: reason,
    );
  }

  String _postgrestErrorMessage(PostgrestException error) {
    final message = error.message.trim();
    if (message.isNotEmpty &&
        message.toLowerCase() != 'bad request' &&
        !message.startsWith('{')) {
      return message;
    }
    final details = error.details?.toString().trim();
    if (details != null &&
        details.isNotEmpty &&
        details.toLowerCase() != 'bad request') {
      return details;
    }
    return '이행증권 취소에 실패했습니다.';
  }

  Future<void> _cancelViaSupabase({
    required String table,
    required String masterId,
    required String cancelledBy,
    required String cancelReason,
  }) async {
    final updated = await _client
        .from(table)
        .update({
          'status': 'cancelled',
          'cancel_reason': cancelReason.trim(),
          'cancelled_by': cancelledBy.trim(),
          'cancelled_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', masterId)
        .select('id');
    if (updated.isEmpty) {
      throw Exception(
        table == 'performance_bonds'
            ? '취소 권한이 없습니다. BASE_URL 설정 후 다시 시도해 주세요.'
            : '취소에 실패했습니다. 권한을 확인해 주세요.',
      );
    }
  }

  String? _parseApiErrorMessage(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error']?.toString().trim();
        if (error != null && error.isNotEmpty) return error;
      }
    } catch (_) {}
    return null;
  }

  /// 발급 이력(완료·부분발급) 표시 기간 — 대기(pending) 건은 기간 무관 전체 포함.
  static const int kIssuanceHistoryDays = 366;

  String get _historyCutoffIso => DateTime.now()
      .subtract(const Duration(days: kIssuanceHistoryDays))
      .toUtc()
      .toIso8601String();

  Future<List<IssuanceRequestRow>> _fetchTaxInvoiceRequests() async {
    final invoicesRes = await _fetchAllPages(
      () => _client
        .from('tax_invoices')
        .select('''
      id,
      created_at,
      status,
      percentage,
      invoice_image_url,
      invoice_number,
      customer_name,
      customer_registration_number,
      item_name,
      item_type,
      total_amount,
      supply_amount,
      tax_amount,
      issued_supply_amount,
      issued_tax_amount,
      issued_total_amount,
      mes_registered,
      issue_date,
      issue_request_date,
      branch,
      email,
      requester,
      created_by,
      business_registration_image_url,
      cancel_reason,
      cancelled_at,
      cancelled_by
    ''')
        .neq('status', 'cancelled')
        // 대기·부분발급 건은 전체, 그 외(완료 등)는 최근 1년만 — 오래된 이력 전건 로드를 방지.
        .or(
          'status.in.(pending,in_progress),created_at.gte.$_historyCutoffIso',
        ),
    );
    final invoices = List<Map<String, dynamic>>.from(invoicesRes);
    if (invoices.isEmpty) return [];

    final invoiceIds = invoices
        .map((e) => e['id'])
        .whereType<Object>()
        .toList();
    final issuesRes = await _fetchIssuesByIds(
      table: 'tax_invoice_issues',
      columns: '''
            id,
            tax_invoice_id,
            created_at,
            issue_date,
            invoice_image_url,
            percentage,
            issue_order,
            is_urgent
          ''',
      idColumn: 'tax_invoice_id',
      ids: invoiceIds,
    );
    final issues = List<Map<String, dynamic>>.from(issuesRes);

    final issuesByInvoiceId = <dynamic, List<Map<String, dynamic>>>{};
    for (final issue in issues) {
      final id = issue['tax_invoice_id'];
      issuesByInvoiceId.putIfAbsent(id, () => []);
      issuesByInvoiceId[id]!.add(issue);
    }

    final rows = <IssuanceRequestRow>[];
    for (final invoice in invoices) {
      if (isCancelledStatus((invoice['status'] ?? '').toString())) continue;

      final invoiceIssues =
          issuesByInvoiceId[invoice['id']] ?? const <Map<String, dynamic>>[];
      final issuedIssues = taxIssuedIssues(invoiceIssues);
      final issuedPct = taxIssuedPct(invoiceIssues);
      final remainingPct = taxRemainingPct(invoiceIssues);
      final leftoverPct = taxLeftoverPct(
        invoice: invoice,
        issues: invoiceIssues,
      );
      final hasAnyIssued = taxHasAnyIssued(
        invoice: invoice,
        issues: invoiceIssues,
      );
      final fullyIssued = taxIsFullyIssued(
        invoice: invoice,
        issues: invoiceIssues,
      );
      final statusRaw = (invoice['status'] ?? '').toString().toLowerCase();

      // §5-1 발급요청: 미발급 요청이 있으면 일부 발급된 계산서라도 포함 (웹과 동일).
      for (final issue in taxRequestRows(
        invoice: invoice,
        issues: invoiceIssues,
      )) {
        rows.add(
          IssuanceRequestRow(
            master: invoice,
            issue: issue,
            domain: IssuanceDomain.taxInvoice,
            kind: IssuanceRowKind.request,
            issuedPct: issuedPct,
            remainingPct: remainingPct,
            leftoverPct: leftoverPct,
          ),
        );
      }

      // §5-2 부분발급: invoice 1행, 발급했으나 100% 미만
      if (hasAnyIssued && !fullyIssued) {
        final latestIssued = _latestIssue(issuedIssues);
        rows.add(
          IssuanceRequestRow(
            master: invoice,
            issue: latestIssued,
            domain: IssuanceDomain.taxInvoice,
            kind: IssuanceRowKind.partial,
            issuedPct: issuedPct,
            remainingPct: remainingPct,
            leftoverPct: leftoverPct,
          ),
        );
      }

      // §5-4 발급완료: 실제 발급 이력 1건 이상 (status 무관)
      if (hasAnyIssued) {
        final latestIssued = _latestIssue(issuedIssues);
        rows.add(
          IssuanceRequestRow(
            master: invoice,
            issue: latestIssued,
            domain: IssuanceDomain.taxInvoice,
            kind: IssuanceRowKind.issued,
            issuedPct: issuedPct,
            remainingPct: remainingPct,
            leftoverPct: leftoverPct,
          ),
        );
      }

      // §5-3 완료 100% (전체 탭·추후용)
      if (fullyIssued &&
          (statusRaw == 'completed' || statusRaw == 'complete')) {
        final latestIssued = _latestIssue(issuedIssues);
        rows.add(
          IssuanceRequestRow(
            master: invoice,
            issue: latestIssued,
            domain: IssuanceDomain.taxInvoice,
            kind: IssuanceRowKind.completed,
            issuedPct: issuedPct,
            remainingPct: remainingPct,
            leftoverPct: leftoverPct,
          ),
        );
      }
    }

    rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return rows;
  }

  Future<List<IssuanceRequestRow>> _fetchPerformanceBondRequests() async {
    final bondsRes = await _fetchAllPages(
      () => _client
        .from('performance_bonds')
        .select('''
      id,
      created_at,
      status,
      bond_image_url,
      bond_number,
      bond_type,
      company_name,
      contract_amount,
      guarantee_rate,
      guarantee_period,
      contract_date,
      request_deadline,
      email,
      requester,
      created_by,
      cancel_reason,
      cancelled_at,
      cancelled_by
    ''')
        .neq('status', 'cancelled')
        // 대기 건은 전체, 그 외(발급됨 등)는 최근 1년만.
        .or('status.eq.pending,created_at.gte.$_historyCutoffIso'),
    );
    final bonds = List<Map<String, dynamic>>.from(bondsRes);
    if (bonds.isEmpty) return [];

    final bondIds = bonds
        .map((e) => e['id'])
        .whereType<Object>()
        .toList();
    final issuesRes = await _fetchIssuesByIds(
      table: 'performance_bond_issues',
      columns: '''
            id,
            performance_bond_id,
            created_at,
            issue_date,
            bond_image_url,
            request_image_url,
            construction_start_date,
            construction_end_date
          ''',
      idColumn: 'performance_bond_id',
      ids: bondIds,
    );
    final issues = List<Map<String, dynamic>>.from(issuesRes);

    final issuesByBondId = <dynamic, List<Map<String, dynamic>>>{};
    for (final issue in issues) {
      final id = issue['performance_bond_id'];
      issuesByBondId.putIfAbsent(id, () => []);
      issuesByBondId[id]!.add(issue);
    }

    final rows = <IssuanceRequestRow>[];
    for (final bond in bonds) {
      if (isCancelledStatus((bond['status'] ?? '').toString())) continue;

      final bondIssues =
          issuesByBondId[bond['id']] ?? const <Map<String, dynamic>>[];
      final issuedIssues = bondIssues
          .where((e) => _hasText(e['bond_image_url']))
          .toList();
      final pendingIssues = bondIssues
          .where((e) => !_hasText(e['bond_image_url']))
          .toList();
      final hasAnyIssued =
          issuedIssues.isNotEmpty || _hasText(bond['bond_image_url']);
      final statusRaw = (bond['status'] ?? '').toString().toLowerCase();

      if (!hasAnyIssued && (statusRaw == 'pending' || statusRaw == 'draft')) {
        if (pendingIssues.isNotEmpty) {
          for (final issue in pendingIssues) {
            rows.add(
              IssuanceRequestRow(
                master: bond,
                issue: issue,
                domain: IssuanceDomain.performanceBond,
                kind: IssuanceRowKind.request,
              ),
            );
          }
        } else {
          rows.add(
            IssuanceRequestRow(
              master: bond,
              issue: null,
              domain: IssuanceDomain.performanceBond,
              kind: IssuanceRowKind.request,
            ),
          );
        }
      }

      if (hasAnyIssued) {
        final latestIssued = _latestIssue(issuedIssues);
        rows.add(
          IssuanceRequestRow(
            master: bond,
            issue: latestIssued,
            domain: IssuanceDomain.performanceBond,
            kind: IssuanceRowKind.issued,
          ),
        );
      }
    }

    rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return rows;
  }

  /// [isCancelledStatus]와 동일한 취소 상태 값 (서버 필터용).
  static const _cancelledStatusValues = ['cancelled', 'canceled', 'cancel', '취소'];

  Future<List<IssuanceRequestRow>> _fetchCancelledTaxInvoices() async {
    final invoicesRes = await _fetchAllPages(
      () => _client
        .from('tax_invoices')
        .select('''
      id,
      created_at,
      status,
      invoice_number,
      customer_name,
      item_name,
      item_type,
      total_amount,
      requester,
      created_by,
      cancel_reason,
      cancelled_at,
      cancelled_by
    ''')
        .inFilter('status', _cancelledStatusValues),
    );
    final rows = <IssuanceRequestRow>[];
    for (final invoice in List<Map<String, dynamic>>.from(invoicesRes)) {
      rows.add(
        IssuanceRequestRow(
          master: invoice,
          issue: null,
          domain: IssuanceDomain.taxInvoice,
          kind: IssuanceRowKind.cancelled,
        ),
      );
    }
    rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return rows;
  }

  Future<List<IssuanceRequestRow>> _fetchCancelledPerformanceBonds() async {
    final bondsRes = await _fetchAllPages(
      () => _client
        .from('performance_bonds')
        .select('''
      id,
      created_at,
      status,
      bond_type,
      bond_number,
      company_name,
      contract_amount,
      requester,
      created_by,
      cancel_reason,
      cancelled_at,
      cancelled_by
    ''')
        .inFilter('status', _cancelledStatusValues),
    );
    final rows = <IssuanceRequestRow>[];
    for (final bond in List<Map<String, dynamic>>.from(bondsRes)) {
      rows.add(
        IssuanceRequestRow(
          master: bond,
          issue: null,
          domain: IssuanceDomain.performanceBond,
          kind: IssuanceRowKind.cancelled,
        ),
      );
    }
    rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return rows;
  }

  Map<String, dynamic>? _latestIssue(List<Map<String, dynamic>> issuedIssues) {
    if (issuedIssues.isEmpty) return null;
    final sorted = List<Map<String, dynamic>>.from(issuedIssues)
      ..sort(
        (a, b) => _toDateTime(
          b['created_at'],
        ).compareTo(_toDateTime(a['created_at'])),
      );
    return sorted.first;
  }

  bool _hasText(dynamic value) => (value ?? '').toString().trim().isNotEmpty;

  DateTime _toDateTime(dynamic value) {
    return DateTime.tryParse((value ?? '').toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }
}

int _rowKindPriority(IssuanceRowKind kind) {
  switch (kind) {
    case IssuanceRowKind.request:
      return 0;
    case IssuanceRowKind.partial:
      return 1;
    case IssuanceRowKind.issued:
      return 2;
    case IssuanceRowKind.completed:
      return 3;
    case IssuanceRowKind.cancelled:
      return 4;
  }
}

List<IssuanceRequestRow> _dedupeRowsForAllTab(List<IssuanceRequestRow> rows) {
  final best = <String, IssuanceRequestRow>{};
  for (final row in rows) {
    final id = row.master['id']?.toString();
    if (id == null || id.isEmpty) continue;
    final existing = best[id];
    if (existing == null ||
        _rowKindPriority(row.kind) < _rowKindPriority(existing.kind)) {
      best[id] = row;
    }
  }
  final merged = best.values.toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return merged;
}

final issuanceRequestServiceProvider = Provider<IssuanceRequestService>((ref) {
  return IssuanceRequestService(deps: ref.watch(appDependenciesProvider));
});

final issuanceAllRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      return ref.read(issuanceRequestServiceProvider).fetchRows(domain);
    });

/// 발급요청 탭 — 미발급 issue 1건=1행 (웹 `request`).
final issuanceRequestRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      final rows = await ref.watch(issuanceAllRowsProvider(domain).future);
      return rows.where((row) => row.kind == IssuanceRowKind.request).toList();
    });

/// 내 발급대기 건 (정렬: 최신순).
final issuanceMyRequestRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      final user = ref.watch(authControllerProvider);
      final rows = await ref.watch(issuanceRequestRowsProvider(domain).future);
      return rows
          .where(
            (row) => issuanceIsOwnRequest(
              row,
              user?.name,
              userId: user?.id,
            ),
          )
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    });

List<IssuanceRequestRow> _dedupeIssuanceRowsByMaster(
  List<IssuanceRequestRow> rows,
) {
  final seen = <String>{};
  final out = <IssuanceRequestRow>[];
  for (final row in rows) {
    final id = row.master['id']?.toString() ?? '';
    if (id.isEmpty || !seen.add(id)) continue;
    out.add(row);
  }
  return out;
}

/// 내 요청 중 발급된 건 (부분·완료 포함, 마스터 1행).
final issuanceMyIssuedRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      final user = ref.watch(authControllerProvider);
      final rows = await ref.watch(issuanceAllRowsProvider(domain).future);
      final mine = rows.where((row) {
        if (!row.isCompleted) return false;
        return issuanceIsOwnRequest(row, user?.name, userId: user?.id);
      }).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return _dedupeIssuanceRowsByMaster(mine);
    });

bool issuanceRowMatchesQuery(IssuanceRequestRow row, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final blob = [
    row.title,
    row.master['customer_name'],
    row.master['company_name'],
    row.master['invoice_number'],
    row.master['bond_number'],
    row.master['item_name'],
    row.master['requester'],
  ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
  return blob.contains(q);
}

/// 부분발급 탭 (웹 `partial`) — 추후 UI 확장용.
final issuancePartialRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      final rows = await ref.watch(issuanceAllRowsProvider(domain).future);
      return rows.where((row) => row.kind == IssuanceRowKind.partial).toList();
    });

/// 완료 탭 (웹 `completed`) — 100% 발급 + status completed (세금계산서).
final issuanceFullyCompletedRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      if (domain != IssuanceDomain.taxInvoice) return const [];
      final rows = await ref.watch(issuanceAllRowsProvider(domain).future);
      return rows
          .where((row) => row.kind == IssuanceRowKind.completed)
          .toList();
    });

/// 발급완료 — 실제 발급 이력 1건 이상 (웹 `issued`, status·% 무관).
final issuanceCompletedRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      final rows = await ref.watch(issuanceAllRowsProvider(domain).future);
      return rows.where((row) => row.kind == IssuanceRowKind.issued).toList();
    });

/// 취소된 발급요청 건.
final issuanceCancelledRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      return ref
          .read(issuanceRequestServiceProvider)
          .fetchCancelledRows(domain);
    });

/// 전체 탭 — 마스터당 1행 (request > partial > issued > cancelled).
final issuanceAllTabRowsProvider =
    FutureProvider.family<List<IssuanceRequestRow>, IssuanceDomain>((
      ref,
      domain,
    ) async {
      final rows = await ref.watch(issuanceAllRowsProvider(domain).future);
      final cancelled = await ref.watch(
        issuanceCancelledRowsProvider(domain).future,
      );
      return _dedupeRowsForAllTab([...rows, ...cancelled]);
    });

/// false면 배지 API 미조회(앱 시작 부하 완화). 발급 탭·지연 후 true.
final issuanceBadgeLoadEnabledProvider = StateProvider<bool>((ref) => false);

/// 하단 탭 배지 — **내** 발급대기 건수 (경량 count API).
final issuanceRequestBadgeCountProvider = FutureProvider<int>((ref) async {
  final user = ref.watch(
    authControllerProvider.select(
      (u) => u == null ? null : (name: u.name, id: u.id),
    ),
  );
  if (user == null) return 0;
  final service = ref.read(issuanceRequestServiceProvider);
  final counts = await Future.wait([
    for (final domain in const [
      IssuanceDomain.taxInvoice,
      IssuanceDomain.performanceBond,
    ])
      service.fetchMyRequestBadgeCount(
        domain,
        userName: user.name,
        userId: user.id,
      ),
  ]);
  return counts[0] + counts[1];
});

/// 허브·도메인 탭용 경량 발급대기 건수 (웹 배지 API와 동일 규칙).
final issuancePendingCountProvider =
    FutureProvider.family<int, IssuanceDomain>((ref, domain) async {
      return ref.read(issuanceRequestServiceProvider).fetchRequestBadgeCount(
            domain,
          );
    });

/// 허브 등 — 전체 발급대기 건수 합산.
final issuanceRequestTotalBadgeCountProvider = FutureProvider<int>((ref) async {
  final counts = await Future.wait([
    ref.watch(issuancePendingCountProvider(IssuanceDomain.taxInvoice).future),
    ref.watch(
      issuancePendingCountProvider(IssuanceDomain.performanceBond).future,
    ),
  ]);
  return counts[0] + counts[1];
});

/// [issuanceBadgeLoadEnabledProvider]가 켜진 뒤에만 실제 건수를 조회.
final issuanceRequestBadgeCountVisibleProvider = Provider<AsyncValue<int>>((
  ref,
) {
  if (!ref.watch(issuanceBadgeLoadEnabledProvider)) {
    return const AsyncValue.data(0);
  }
  return ref.watch(issuanceRequestBadgeCountProvider);
});
