/// 계약서 미리보기·PDF 용 계산.
/// COAD_home `contractDocument.ts`(엑셀 칸 채우기)와 양식(계약서양식.xlsx)의 수식을 그대로 옮긴다.
library;

import 'package:coad_customer_calls/features/contract/contract_request_model.dart';

/// 수급인 사업자번호·주소. 양식의 AL5:AN8 표와 같다 (본사 주소는 시트마다 조금 다르다).
const _contractorInfo = {
  '㈜ 코 아 드': (
    bizNo: '143-81-26854',
    company: '경기도 화성시 만세구 남양읍 현대기아로 202-37',
    person: '경기도 화성시 남양읍 현대기아로 202-37',
  ),
  '㈜ 코아드 대전': (
    bizNo: '644-85-02329',
    company: '충북 청주시 서원구 현도면 죽전3길 22',
    person: '충북 청주시 서원구 현도면 죽전3길 22',
  ),
  '㈜ 코아드 대구': (
    bizNo: '625-85-02503',
    company: '대구광역시 달성군 논공읍 금강로4길 21',
    person: '대구광역시 달성군 논공읍 금강로4길 21',
  ),
  '㈜ 코아드 전남': (
    bizNo: '152-85-02631',
    company: '전라남도 나주시 산포면 내길1길 36',
    person: '전라남도 나주시 산포면 내길1길 36',
  ),
};

const contractorCeo = '이 대 훈';

typedef ContractItem = ({String name, int qty});

/// 'COAD-1 (기본형자동문) 1대, COAD-50 (AL 내풍압셔터) 2대' → [(name, qty)]
List<ContractItem> parseContractItems(String text) => [
  for (final p in text.split(RegExp(r'\s*,\s*')))
    if (p.trim().isNotEmpty)
      () {
        final m = RegExp(r'^(.*?)\s*(\d+)\s*대$').firstMatch(p.trim());
        return (
          name: (m != null ? m[1]! : p).trim(),
          qty: m != null ? int.parse(m[2]!) : 1,
        );
      }(),
];

/// 'COAD-1 (기본형자동문)' → '기본형자동문'
String contractShortName(String name) {
  final inner = RegExp(r'\(([^)]+)\)\s*$').firstMatch(name)?[1]?.trim() ?? '';
  return inner.isNotEmpty ? inner : name;
}

/// 엑셀 NUMBERSTRING(n, 1): 1234500 → '일백이십삼만사천오백'
String koreanAmount(int n) {
  if (n <= 0) return n == 0 ? '영' : '';
  const digits = ['', '일', '이', '삼', '사', '오', '육', '칠', '팔', '구'];
  const small = ['', '십', '백', '천'];
  const big = ['', '만', '억', '조', '경'];
  final out = StringBuffer();
  final s = '$n';
  final groups = <String>[];
  for (var end = s.length; end > 0; end -= 4) {
    groups.insert(0, s.substring(end - 4 < 0 ? 0 : end - 4, end));
  }
  for (var g = 0; g < groups.length; g++) {
    final grp = groups[g];
    final part = StringBuffer();
    for (var i = 0; i < grp.length; i++) {
      final d = int.parse(grp[i]);
      if (d == 0) continue;
      part
        ..write(digits[d])
        ..write(small[grp.length - 1 - i]);
    }
    if (part.isNotEmpty) {
      out
        ..write(part)
        ..write(big[groups.length - 1 - g]);
    }
  }
  return out.toString();
}

String _comma(int n) => n.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]},',
);

/// '2026-12-01' → '2026년 12월 1일'
String contractDateText(String? ymd) {
  if (ymd == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(ymd)) return '';
  return '${ymd.substring(0, 4)}년 ${int.parse(ymd.substring(5, 7))}월 ${int.parse(ymd.substring(8, 10))}일';
}

String contractTodayText(DateTime d) =>
    '${d.year}년 ${d.month.toString().padLeft(2, '0')}월 ${d.day.toString().padLeft(2, '0')}일';

/// 계약서 1쪽에 찍히는 값. 빈 칸은 ''.
class ContractPaperData {
  ContractPaperData._({
    required this.isCompany,
    required this.title,
    required this.siteAddress,
    required this.itemName,
    required this.totalQty,
    required this.model,
    required this.colorQty,
    required this.periodStart,
    required this.periodEnd,
    required this.amountLine,
    required this.advanceRate,
    required this.advanceAmount,
    required this.advanceWhen,
    required this.progressRate,
    required this.progressAmount,
    required this.progressWhen,
    required this.advanceBond,
    required this.performanceRate,
    required this.performanceWords,
    required this.performanceAmount,
    required this.defectRate,
    required this.defectWords,
    required this.defectAmount,
    required this.defectPeriod,
    required this.today,
    required this.clientName,
    required this.clientBizNo,
    required this.clientAddress,
    required this.clientRep,
    required this.clientPhone,
    required this.contractor,
    required this.contractorBizNo,
    required this.contractorAddress,
  });

  final bool isCompany;
  final String title;
  final String siteAddress;
  final String itemName;
  final String totalQty;
  final String model;
  final String colorQty;
  final String periodStart;
  final String periodEnd;

  /// '일금 육백오만 원정 (₩6,050,000 원, VAT. 포함)'
  final String amountLine;
  final String advanceRate;
  final String advanceAmount;
  final String advanceWhen;
  final String progressRate;
  final String progressAmount;
  final String progressWhen;
  final bool advanceBond;
  final String performanceRate;
  final String performanceWords;
  final String performanceAmount;
  final String defectRate;
  final String defectWords;
  final String defectAmount;
  final String defectPeriod;
  final String today;
  final String clientName;
  final String clientBizNo;
  final String clientAddress;
  final String clientRep;
  final String clientPhone;
  final String contractor;
  final String contractorBizNo;
  final String contractorAddress;

  factory ContractPaperData.from(ContractFields r, {DateTime? today}) {
    final company = r.clientType != '개인';
    final items = parseContractItems(r.items);
    final total = items.fold<int>(0, (s, it) => s + it.qty);
    final names = [for (final it in items) contractShortName(it.name)];

    // 판매가(VAT 포함) = 공급가 × 1.1 — 양식 AF6
    final sale = r.supplyAmount == null ? null : r.supplyAmount! * 1.1;
    String won(double? v) => v == null ? '' : '₩ ${_comma(v.round())} 원';
    String words(double? v) => v == null || v.round() <= 0
        ? '일금              원정'
        : '일금 ${koreanAmount(v.round())} 원정';

    // 선급금·기성금: 기업 시트는 비율을 넣고, 개인 시트는 기성금 = 100 - 선급금
    final adv = r.advanceRate;
    final int? prog = company
        ? (r.progressRate ?? (adv != null ? 100 - adv : null))
        : 100 - (adv ?? 0);
    final double? advAmt = sale == null || adv == null
        ? null
        : sale * adv / 100;
    final double? progAmt = sale == null || prog == null
        ? null
        : (company ? sale * prog / 100 : sale - (advAmt ?? 0));

    double? bond(bool on, int? rate) =>
        !on || rate == null || sale == null ? null : sale * rate / 100;
    final perfRate = r.performanceBond ? r.performanceBondRate : null;
    final defRate = r.defectBond ? r.defectBondRate : null;
    final perf = bond(r.performanceBond, perfRate);
    final def = bond(r.defectBond, defRate);

    final info = _contractorInfo[r.contractor];
    return ContractPaperData._(
      isCompany: company,
      title: [
        r.siteName.trim(),
        if (items.isNotEmpty) '${names.join(', ')} $total대',
      ].where((s) => s.isNotEmpty).join(', '),
      siteAddress: r.siteAddress.trim(),
      itemName: names.join(', '),
      totalQty: total > 0 ? '$total' : '',
      model: items.map((it) => it.name).join(', '),
      colorQty: items
          .map((it) => '${contractShortName(it.name)} ${it.qty}대')
          .join(', '),
      periodStart: contractDateText(r.periodStart),
      periodEnd: contractDateText(r.periodEnd),
      amountLine: sale == null
          ? ''
          : '일금 ${koreanAmount(sale.round())} 원정 (₩ ${_comma(sale.round())} 원, VAT. 포함)',
      advanceRate: adv != null ? '$adv%' : '',
      advanceAmount: won(advAmt),
      advanceWhen: r.advancePayWhen.isEmpty ? '' : dotDate(r.advancePayWhen),
      progressRate: prog != null ? '$prog%' : '',
      progressAmount: won(progAmt),
      progressWhen: r.progressPayWhen.trim(),
      advanceBond: r.advanceBond,
      performanceRate: perfRate != null ? '$perfRate' : '',
      performanceWords: words(perf),
      performanceAmount: perf == null ? '' : _comma(perf.round()),
      defectRate: defRate != null ? '$defRate' : '',
      defectWords: words(def),
      defectAmount: def == null ? '' : _comma(def.round()),
      defectPeriod: r.warranty.trim().isEmpty ? '1년' : r.warranty.trim(),
      today: contractTodayText(today ?? DateTime.now()),
      clientName: r.clientName.trim(),
      clientBizNo: company ? r.clientBizNo.trim() : '',
      clientAddress: r.clientAddress.trim(),
      clientRep: company ? r.clientRep.trim() : '',
      clientPhone: company ? '' : r.clientPhone.trim(),
      contractor: r.contractor,
      contractorBizNo: info?.bizNo ?? '',
      contractorAddress: info == null
          ? ''
          : (company ? info.company : info.person),
    );
  }
}

/// 일반조건 한 조항
typedef ContractTermsArticle = ({String title, String body});

/// 일반조건 (최신 판). 못 불러오면 articles 가 비어 있다.
typedef ContractTerms = ({int? version, List<ContractTermsArticle> articles});

/// 내려받을 PDF 이름: 계약서_20261207_상호.pdf (엑셀 이름 규칙과 같다)
String contractPdfFileName(ContractFields r, {DateTime? today}) {
  final d = today ?? DateTime.now();
  final ymd =
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
  String safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
  final who = safe(r.clientName.trim().isNotEmpty ? r.clientName : r.siteName);
  return '계약서_${ymd}_${who.isEmpty ? '계약' : who}.pdf';
}
