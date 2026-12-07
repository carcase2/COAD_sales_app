import 'package:coad_customer_calls/features/contract/contract_request_model.dart';
import 'package:flutter_test/flutter_test.dart';

ContractRequest _req(Map<String, dynamic> extra) => ContractRequest.fromJson({
  'id': 'x',
  'seq': 12,
  'status': '요청',
  'site_name': '비렉스테크',
  'client_name': '㈜한빛건설',
  'client_biz_no': '123-45-67890',
  'client_rep': '김대표',
  ...extra,
});

void main() {
  test('검색: 발주자 상호·대표자·사업자번호(숫자만)·요청번호', () {
    final r = _req({});
    expect(r.matches('전체', '한빛'), isTrue);
    expect(r.matches('전체', '김대표'), isTrue);
    expect(r.matches('전체', '1234567890'), isTrue);
    expect(r.matches('전체', '4567'), isTrue);
    expect(r.matches('전체', 'C-0012'), isTrue);
    expect(r.matches('전체', '없는말'), isFalse);
    expect(r.matches('완료', '한빛'), isFalse);
  });

  test('수정 이력 읽기', () {
    final e = ContractHistoryEntry.fromJson({
      'action': 'update',
      'actor_name': '홍길동',
      'created_at': '2026-12-07T09:30:00Z',
      'changes': [
        {
          'field': 'supply_amount',
          'label': '계약금액(공급가)',
          'before': '550만원',
          'after': '600만원',
        },
        {'field': 'note', 'label': '요청 메모', 'before': '', 'after': '급함'},
      ],
    });
    expect(e.actionLabel, '고침');
    expect(e.changes.length, 2);
    expect(contractChangeText(e.changes[0]), '550만원 → 600만원');
    expect(contractChangeText(e.changes[1]), '(없음) → 급함');
    expect(e.createdAt, isNotNull);
  });
}
