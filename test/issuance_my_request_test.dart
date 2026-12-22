import 'package:coad_customer_calls/features/issuance/issuance_request_provider.dart';
import 'package:coad_customer_calls/features/issuance/tax_invoice_calc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  IssuanceRequestRow taxRow({
    required String name,
    String invoice = '',
    String requester = '김경덕',
  }) {
    return IssuanceRequestRow(
      domain: IssuanceDomain.taxInvoice,
      kind: IssuanceRowKind.request,
      master: {
        'id': name,
        'customer_name': name,
        'invoice_number': invoice,
        'requester': requester,
      },
      issue: null,
    );
  }

  test('issuanceRowMatchesQuery — 현장명·번호', () {
    final row = taxRow(name: '삼성전자 평택', invoice: 'TAX-202608-0012');
    expect(issuanceRowMatchesQuery(row, '삼성'), isTrue);
    expect(issuanceRowMatchesQuery(row, '평택'), isTrue);
    expect(issuanceRowMatchesQuery(row, '202608'), isTrue);
    expect(issuanceRowMatchesQuery(row, '현대'), isFalse);
    expect(issuanceRowMatchesQuery(row, ''), isTrue);
  });

  test('issuanceIsOwnRequest — 요청자 이름', () {
    final row = taxRow(name: '현장', requester: '김경덕');
    expect(issuanceIsOwnRequest(row, '김경덕'), isTrue);
    expect(issuanceIsOwnRequest(row, '홍길동'), isFalse);
  });

  test('leftoverRequestPct — 첫 요청 30%면 잔여 70', () {
    final pending30 = IssuanceRequestRow(
      domain: IssuanceDomain.taxInvoice,
      kind: IssuanceRowKind.request,
      master: {'percentage': 30, 'customer_name': '현장'},
      issue: null,
    );
    expect(pending30.leftoverRequestPct, 70);

    final partial = IssuanceRequestRow(
      domain: IssuanceDomain.taxInvoice,
      kind: IssuanceRowKind.partial,
      issuedPct: 40,
      remainingPct: 60,
      master: {'percentage': 40, 'customer_name': '현장'},
      issue: null,
    );
    expect(partial.leftoverRequestPct, 60);
  });

  group('잔여분 요청', () {
    const issued50 = {'percentage': 50, 'invoice_image_url': 'x.png'};
    const request50 = {'percentage': 50, 'invoice_image_url': null};
    Map<String, dynamic> inv(String status, [num pct = 50]) => {
      'status': status,
      'percentage': pct,
    };

    test('일부 발급된 계산서의 미발급 요청도 대기에 들어간다', () {
      for (final status in ['pending', 'in_progress']) {
        expect(
          taxRequestRows(
            invoice: inv(status),
            issues: [issued50, request50],
          ),
          [request50],
        );
      }
    });

    test('발급만 된 건은 대기에 없고, 접수만 된 건은 1행', () {
      expect(
        taxRequestRows(invoice: inv('pending'), issues: [issued50]),
        isEmpty,
      );
      expect(taxRequestRows(invoice: inv('pending'), issues: []), [null]);
      expect(taxRequestRows(invoice: inv('in_progress'), issues: []), isEmpty);
    });

    test('잔여 %는 요청 중인 몫을 뺀다', () {
      double left(Map<String, dynamic> i, List<Map<String, dynamic>> l) =>
          taxLeftoverPct(invoice: i, issues: l);
      expect(left(inv('in_progress'), [issued50]), 50);
      expect(left(inv('pending', 100), [issued50, request50]), 0);
      expect(left(inv('pending', 200), [issued50, request50, request50]), 0);
      expect(left(inv('pending', 30), []), 70);
      expect(left({'status': 'pending'}, []), 0);
      // 첫 30%는 마스터에만, 잔여 70%는 issue 로 있는 경우
      expect(
        left(inv('pending', 100), [
          {'percentage': 70, 'invoice_image_url': null},
        ]),
        0,
      );
    });
  });
}
