import 'package:coad_customer_calls/features/issuance/issuance_helpers.dart';
import 'package:coad_customer_calls/features/issuance/issuance_request_provider.dart';
import 'package:flutter_test/flutter_test.dart';

IssuanceRequestRow _row({
  Map<String, dynamic>? issue,
  Map<String, dynamic>? master,
}) {
  return IssuanceRequestRow(
    master: master ?? const {'id': '1', 'created_at': '2026-06-18T00:00:00Z'},
    issue: issue,
    domain: IssuanceDomain.taxInvoice,
    kind: IssuanceRowKind.issued,
    issuedPct: 100,
    remainingPct: 0,
  );
}

void main() {
  test('issuanceIssueYmdForRow prefers issue_date', () {
    final ymd = issuanceIssueYmdForRow(
      _row(
        issue: const {'issue_date': '2026-06-17'},
        master: const {'id': '1', 'issue_date': '2026-06-18'},
      ),
    );
    expect(ymd, '2026-06-17');
  });

  test('issuanceIssueYmdForRow falls back to master issue_date', () {
    final ymd = issuanceIssueYmdForRow(
      _row(
        master: const {'id': '1', 'issue_date': '2026-06-18'},
      ),
    );
    expect(ymd, '2026-06-18');
  });

  test('createdAtText는 서울 날짜로 보여 준다', () {
    // UTC 16시 = 서울 다음 날 01시
    final row = _row(
      master: const {'id': '1', 'created_at': '2026-06-17T16:00:00Z'},
    );
    expect(row.createdAtText, '2026-06-18');
    expect(
      _row(master: const {'id': '1'}).createdAtText,
      '날짜 없음',
    );
  });

  group('이번 요청 금액', () {
    IssuanceRequestRow request({Map<String, dynamic>? issue, Object? pct}) =>
        IssuanceRequestRow(
          master: {'id': '1', 'total_amount': 6050000, 'percentage': pct},
          issue: issue,
          domain: IssuanceDomain.taxInvoice,
          kind: IssuanceRowKind.request,
        );

    test('일부 요청은 계산서 총액 × 요청 비율 — 이력에 적힌 금액은 쓰지 않는다', () {
      final row = request(
        issue: const {'percentage': 50, 'issued_total_amount': 6050000},
      );
      expect(row.isPartialAmountRequest, isTrue);
      expect(row.requestTotal, 3025000);
    });

    test('이력이 없으면 계산서 비율, 비율도 없으면 전체', () {
      expect(request(pct: 30).requestTotal, 1815000);
      expect(request().requestTotal, 6050000);
      expect(request().isPartialAmountRequest, isFalse);
    });
  });
}
