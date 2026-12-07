import 'package:coad_customer_calls/features/contract/contract_document.dart';
import 'package:coad_customer_calls/features/contract/contract_request_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('koreanAmount 는 엑셀 NUMBERSTRING(n,1) 과 같다', () {
    expect(koreanAmount(6050000), '육백오만');
    expect(koreanAmount(123456789), '일억이천삼백사십오만육천칠백팔십구');
    expect(koreanAmount(10000), '일만');
    expect(koreanAmount(100000000), '일억');
    expect(koreanAmount(1010), '일천일십');
  });

  test('품목 글을 나누고 괄호 이름을 품목명으로 쓴다', () {
    final items = parseContractItems(
      'COAD-1 (기본형자동문) 1대, COAD-50 (AL 내풍압셔터) 2대',
    );
    expect(items.length, 2);
    expect(items[1].qty, 2);
    expect(contractShortName(items[1].name), 'AL 내풍압셔터');
    expect(contractShortName('그냥 문'), '그냥 문');
  });

  test('기업 계약서 칸: 판매가·선급금·기성금·보증금', () {
    final f = ContractFields(
      siteName: '비렉스테크',
      items: 'COAD-1 (기본형자동문) 2대',
      supplyAmount: 5500000,
      advanceRate: 30,
      advancePayWhen: '2026-12-01',
      performanceBond: true,
      performanceBondRate: 10,
      periodStart: '2026-12-01',
      periodEnd: '2026-12-20',
      contractor: '㈜ 코아드 대전',
    );
    final d = ContractPaperData.from(f, today: DateTime(2026, 12, 7));
    expect(d.title, '비렉스테크, 기본형자동문 2대');
    expect(d.amountLine, '일금 육백오만 원정 (₩ 6,050,000 원, VAT. 포함)');
    expect(d.advanceRate, '30%');
    expect(d.advanceAmount, '₩ 1,815,000 원');
    expect(d.progressRate, '70%');
    expect(d.progressAmount, '₩ 4,235,000 원');
    expect(d.advanceWhen, '26.12.01');
    expect(d.performanceAmount, '605,000');
    expect(d.performanceWords, '일금 육십만오천 원정');
    expect(d.defectRate, '');
    expect(d.defectPeriod, '1년');
    expect(d.periodStart, '2026년 12월 1일');
    expect(d.today, '2026년 12월 07일');
    expect(d.contractorBizNo, '644-85-02329');
  });

  test('개인 계약서: 기성금은 100 - 선급금, 사업자 칸은 비운다', () {
    final f = ContractFields(
      clientType: '개인',
      clientName: '홍길동',
      clientBizNo: '1234567890',
      clientPhone: '010-1111-2222',
      supplyAmount: 1000000,
      advanceRate: 50,
    );
    final d = ContractPaperData.from(f);
    expect(d.isCompany, isFalse);
    expect(d.progressRate, '50%');
    expect(d.progressAmount, '₩ 550,000 원');
    expect(d.clientBizNo, '');
    expect(d.clientPhone, '010-1111-2222');
    expect(d.contractorAddress, '경기도 화성시 남양읍 현대기아로 202-37');
  });

  test('PDF 파일 이름', () {
    final f = ContractFields(siteName: '현장', clientName: 'A/B 상사');
    expect(
      contractPdfFileName(f, today: DateTime(2026, 12, 7)),
      '계약서_20261207_AB 상사.pdf',
    );
  });
}
