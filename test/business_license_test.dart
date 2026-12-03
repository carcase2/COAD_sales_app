import 'package:coad_customer_calls/features/contract/contract_request_model.dart';
import 'package:coad_customer_calls/models/business_license.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BusinessLicense', () {
    test('사업자번호는 숫자만 저장하고 하이픈으로 보여 준다', () {
      const l = BusinessLicense(bizNo: '123-45-67890', companyName: ' ㈜가나 ');
      final j = l.toInsertJson(userId: 'u1', userName: '홍길동');
      expect(j['biz_no'], '1234567890');
      expect(j['company_name'], '㈜가나');
      expect(j['visibility'], 'team');
      expect(l.bizNoText, '123-45-67890');
    });

    test('fromJson 과 PDF 판별', () {
      final l = BusinessLicense.fromJson({
        'id': 'a',
        'company_name': '가나',
        'biz_no': '1234567890',
        'visibility': 'private',
        'image_url': 'https://x/y/license.PDF',
      });
      expect(l.isPrivate, isTrue);
      expect(l.isPdf, isTrue);
      expect(l.bizNoText, '123-45-67890');
    });

    test('상호가 없으면 표시 이름이 비지 않는다', () {
      expect(const BusinessLicense().displayName, '(상호 없음)');
    });
  });

  group('missingContractAttachments', () {
    test('기업은 사업자등록증·명함이 모두 있어야 한다', () {
      expect(missingContractAttachments({'business_card': 1}), ['발주처 사업자등록증']);
    });

    test('개인은 첨부가 없어도 된다', () {
      expect(missingContractAttachments({}, clientType: '개인'), isEmpty);
    });
  });
}
