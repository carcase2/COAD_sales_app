// 웹 `TaxInvoiceTab.tsx` · `flutter-tax-invoice-prompt.md` §3 공통 계산.

List<Map<String, dynamic>> taxIssuedIssues(List<Map<String, dynamic>> issues) =>
    issues
        .where((i) => _hasText(i['invoice_image_url']))
        .toList(growable: false);

List<Map<String, dynamic>> taxPendingIssues(
  List<Map<String, dynamic>> issues,
) => issues
    .where((i) => !_hasText(i['invoice_image_url']))
    .toList(growable: false);

double taxIssuedPct(List<Map<String, dynamic>> issues) => taxIssuedIssues(
  issues,
).fold<double>(0, (sum, i) => sum + _toNum(i['percentage']));

double taxRemainingPct(List<Map<String, dynamic>> issues) =>
    (100 - taxIssuedPct(issues)).clamp(0.0, 100.0);

bool taxHasAnyIssued({
  required Map<String, dynamic> invoice,
  required List<Map<String, dynamic>> issues,
}) {
  if (taxIssuedIssues(issues).isNotEmpty) return true;
  final pct = _toNum(invoice['percentage']);
  return _hasText(invoice['invoice_image_url']) && pct >= 100 && issues.isEmpty;
}

bool taxIsFullyIssued({
  required Map<String, dynamic> invoice,
  required List<Map<String, dynamic>> issues,
}) {
  if (issues.isNotEmpty) return taxIssuedPct(issues) >= 100;
  final pct = _toNum(invoice['percentage']);
  return _hasText(invoice['invoice_image_url']) && pct >= 100;
}

/// 발급대기 목록·배지에 올릴 요청 — 미발급 issue 1건 = 1행.
///
/// 일부가 이미 발급된 계산서라도 잔여분 요청이 있으면 대기에 포함한다.
/// issue 없이 접수만 된 건은 `null` 1행으로 돌려준다. (웹 `getRequestRows`와 동일)
List<Map<String, dynamic>?> taxRequestRows({
  required Map<String, dynamic> invoice,
  required List<Map<String, dynamic>> issues,
}) {
  final pending = taxPendingIssues(issues);
  if (pending.isNotEmpty) return pending;
  final status = (invoice['status'] ?? '').toString().trim().toLowerCase();
  if (issues.isEmpty &&
      status == 'pending' &&
      !taxHasAnyIssued(invoice: invoice, issues: issues)) {
    return const [null];
  }
  return const [];
}

/// 발급도 요청도 되지 않은 잔여 %.
double taxLeftoverPct({
  required Map<String, dynamic> invoice,
  required List<Map<String, dynamic>> issues,
}) {
  final issued = taxIssuedPct(issues);
  var used = issued +
      taxPendingIssues(
        issues,
      ).fold<double>(0, (sum, i) => sum + _toNum(i['percentage']));
  if (issued <= 0) {
    // 첫 요청은 issue 없이 마스터 %에만 있을 수 있다.
    final master =
        num.tryParse('${invoice['percentage']}')?.toDouble() ??
        (issues.isEmpty ? 100.0 : 0.0);
    if (master > used) used = master;
  }
  return (100 - used).clamp(0.0, 100.0);
}

bool taxIsLegacyFullyIssuedWithoutIssues(Map<String, dynamic> invoice) {
  final pct = _toNum(invoice['percentage']);
  return _hasText(invoice['invoice_image_url']) && pct >= 100;
}

bool _hasText(dynamic value) => (value ?? '').toString().trim().isNotEmpty;

double _toNum(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse((value ?? '').toString()) ?? 0;
}
