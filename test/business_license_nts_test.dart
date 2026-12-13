import 'package:coad_customer_calls/features/business_licenses/nts_status_badge.dart';
import 'package:coad_customer_calls/models/business_license.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('국세청 상태 코드를 읽는다 (없으면 조회 전)', () {
    final l = BusinessLicense.fromJson({
      'id': 'a',
      'biz_no': '2068802394',
      'nts_status': 'closed',
      'nts_tax_type': '부가가치세 일반과세자',
      'nts_closed_on': '2026-11-11',
      'nts_checked_at': '2026-12-11T09:00:00Z',
    });
    expect(l.ntsStatus, NtsBizStatus.closed);
    expect(l.ntsStatus!.isWarning, isTrue);
    expect(ntsStatusText(l), '폐업 2026.11.11');
    expect(l.ntsCheckedAt, isNotNull);

    final none = BusinessLicense.fromJson({'id': 'b'});
    expect(none.ntsStatus, isNull);
    expect(ntsStatusText(none), '조회 전');
    expect(NtsBizStatus.fromCode('weird'), isNull);
  });

  test('다시 조회 결과는 국세청 칸만 바꾸고 나머지는 그대로 둔다', () {
    final l = BusinessLicense.fromJson({
      'id': 'a',
      'company_name': '주식회사 가람',
      'biz_no': '3148613164',
      'visibility': 'private',
      'created_by': 'u1',
    });
    final r = l.withNts({
      'nts_status': 'suspended',
      'nts_tax_type': '부가가치세 일반과세자',
      'nts_closed_on': null,
      'nts_checked_at': '2026-12-11T09:00:00Z',
    });
    expect(r.ntsStatus, NtsBizStatus.suspended);
    expect(ntsStatusText(r), '휴업');
    expect(r.companyName, '주식회사 가람');
    expect(r.bizNo, '3148613164');
    expect(r.isPrivate, isTrue);
    expect(r.createdBy, 'u1');
  });

  test('영업중은 경고가 아니다', () {
    expect(NtsBizStatus.active.isWarning, isFalse);
    expect(NtsBizStatus.unregistered.isWarning, isTrue);
  });

  test('사업자번호 검증번호로 오타를 걸러 낸다', () {
    expect(isValidLicenseBizNo('120-81-47521'), isTrue);
    expect(isValidLicenseBizNo('2208162517'), isTrue);
    expect(isValidLicenseBizNo('1208147522'), isFalse);
    expect(isValidLicenseBizNo('12081475'), isFalse);
  });
}
