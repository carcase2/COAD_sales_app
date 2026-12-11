/// 사업자등록증 보관함 (`business_licenses`). 명함 수첩 옆 탭.
library;

enum BusinessLicenseListFilter { all, mine, inactive }

/// 국세청 사업자 상태 (`nts_status`). null 이면 아직 조회 전.
enum NtsBizStatus {
  active('active', '영업중'),
  suspended('suspended', '휴업'),
  closed('closed', '폐업'),
  unregistered('unregistered', '국세청 미등록');

  const NtsBizStatus(this.code, this.label);
  final String code;
  final String label;

  /// 휴업·폐업·미등록 — 거래 전에 확인해야 하는 상태
  bool get isWarning => this != NtsBizStatus.active;

  static NtsBizStatus? fromCode(Object? v) {
    for (final s in values) {
      if (s.code == v) return s;
    }
    return null;
  }
}

class BusinessLicense {
  const BusinessLicense({
    this.id = '',
    this.companyName = '',
    this.bizNo = '',
    this.representative = '',
    this.address = '',
    this.memo = '',
    this.imageUrl = '',
    this.contentType = '',
    this.source = 'manual',
    this.isPrivate = false,
    this.createdBy = '',
    this.createdByName = '',
    this.updatedByName = '',
    this.createdAt,
    this.updatedAt,
    this.ntsStatus,
    this.ntsTaxType = '',
    this.ntsClosedOn,
    this.ntsCheckedAt,
  });

  final String id;
  final String companyName;

  /// 숫자 10자리 (하이픈 없이 저장)
  final String bizNo;
  final String representative;
  final String address;
  final String memo;
  final String imageUrl;
  final String contentType;

  /// 'contract' (계약서 요청에서 자동) / 'manual'
  final String source;
  final bool isPrivate;
  final String createdBy;
  final String createdByName;
  final String updatedByName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// 국세청 상태 (서버가 등록·번호 변경 때와 매주 조회해 채운다)
  final NtsBizStatus? ntsStatus;
  final String ntsTaxType;
  final DateTime? ntsClosedOn;
  final DateTime? ntsCheckedAt;

  bool get isPdf =>
      contentType == 'application/pdf' ||
      imageUrl.toLowerCase().split('?').first.endsWith('.pdf');

  String get displayName =>
      companyName.trim().isNotEmpty ? companyName.trim() : '(상호 없음)';

  /// '1234567890' → '123-45-67890'
  String get bizNoText => formatLicenseBizNo(bizNo);

  factory BusinessLicense.fromJson(Map<String, dynamic> j) => BusinessLicense(
    id: '${j['id'] ?? ''}',
    companyName: '${j['company_name'] ?? ''}',
    bizNo: '${j['biz_no'] ?? ''}',
    representative: '${j['representative'] ?? ''}',
    address: '${j['address'] ?? ''}',
    memo: '${j['memo'] ?? ''}',
    imageUrl: '${j['image_url'] ?? ''}',
    contentType: '${j['content_type'] ?? ''}',
    source: '${j['source'] ?? 'manual'}',
    isPrivate: j['visibility'] == 'private',
    createdBy: '${j['created_by'] ?? ''}',
    createdByName: '${j['created_by_name'] ?? ''}',
    updatedByName: '${j['updated_by_name'] ?? ''}',
    createdAt: DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal(),
    updatedAt: DateTime.tryParse('${j['updated_at'] ?? ''}')?.toLocal(),
    ntsStatus: NtsBizStatus.fromCode(j['nts_status']),
    ntsTaxType: '${j['nts_tax_type'] ?? ''}',
    ntsClosedOn: DateTime.tryParse('${j['nts_closed_on'] ?? ''}'),
    ntsCheckedAt: DateTime.tryParse('${j['nts_checked_at'] ?? ''}')?.toLocal(),
  );

  /// 국세청 결과만 바꾼 사본
  BusinessLicense withNts(Map<String, dynamic> j) => BusinessLicense.fromJson({
    ...toRowJson(),
    'nts_status': j['nts_status'],
    'nts_tax_type': j['nts_tax_type'],
    'nts_closed_on': j['nts_closed_on'],
    'nts_checked_at': j['nts_checked_at'],
  });

  Map<String, dynamic> toRowJson() => {
    'id': id,
    'company_name': companyName,
    'biz_no': bizNo,
    'representative': representative,
    'address': address,
    'memo': memo,
    'image_url': imageUrl,
    'content_type': contentType,
    'source': source,
    'visibility': isPrivate ? 'private' : 'team',
    'created_by': createdBy,
    'created_by_name': createdByName,
    'updated_by_name': updatedByName,
    'created_at': createdAt?.toUtc().toIso8601String(),
    'updated_at': updatedAt?.toUtc().toIso8601String(),
    'nts_status': ntsStatus?.code,
    'nts_tax_type': ntsTaxType,
    'nts_closed_on': ntsClosedOn == null
        ? null
        : '${ntsClosedOn!.year.toString().padLeft(4, '0')}-'
              '${ntsClosedOn!.month.toString().padLeft(2, '0')}-'
              '${ntsClosedOn!.day.toString().padLeft(2, '0')}',
    'nts_checked_at': ntsCheckedAt?.toUtc().toIso8601String(),
  };

  Map<String, dynamic> _fields() => {
    'company_name': companyName.trim(),
    'biz_no': licenseBizNoDigits(bizNo),
    'representative': representative.trim(),
    'address': address.trim(),
    'memo': memo.trim(),
    'visibility': isPrivate ? 'private' : 'team',
  };

  Map<String, dynamic> toInsertJson({
    required String userId,
    required String userName,
  }) => {
    ..._fields(),
    'image_url': imageUrl,
    'content_type': contentType,
    'source': source,
    'created_by': userId,
    'created_by_name': userName,
    'updated_by': userId,
    'updated_by_name': userName,
  };

  Map<String, dynamic> toUpdateJson({
    required String userId,
    required String userName,
  }) => {..._fields(), 'updated_by': userId, 'updated_by_name': userName};

  BusinessLicense copyWith({
    String? companyName,
    String? bizNo,
    String? representative,
    String? address,
    String? memo,
    String? imageUrl,
    String? contentType,
    String? source,
    bool? isPrivate,
  }) => BusinessLicense(
    id: id,
    companyName: companyName ?? this.companyName,
    bizNo: bizNo ?? this.bizNo,
    representative: representative ?? this.representative,
    address: address ?? this.address,
    memo: memo ?? this.memo,
    imageUrl: imageUrl ?? this.imageUrl,
    contentType: contentType ?? this.contentType,
    source: source ?? this.source,
    isPrivate: isPrivate ?? this.isPrivate,
    createdBy: createdBy,
    createdByName: createdByName,
    updatedByName: updatedByName,
    createdAt: createdAt,
    updatedAt: updatedAt,
    ntsStatus: ntsStatus,
    ntsTaxType: ntsTaxType,
    ntsClosedOn: ntsClosedOn,
    ntsCheckedAt: ntsCheckedAt,
  );
}

String licenseBizNoDigits(String s) => s.replaceAll(RegExp(r'\D'), '');

/// 사업자등록번호 10자리 검증번호(마지막 자리)가 맞는지 본다. 오타를 걸러 낸다.
bool isValidLicenseBizNo(String s) {
  final d = licenseBizNoDigits(s);
  if (d.length != 10) return false;
  final n = d.split('').map(int.parse).toList();
  const w = [1, 3, 7, 1, 3, 7, 1, 3, 5];
  var sum = 0;
  for (var i = 0; i < 9; i++) {
    sum += n[i] * w[i];
  }
  sum += (n[8] * 5) ~/ 10;
  return (10 - sum % 10) % 10 == n[9];
}

String formatLicenseBizNo(String s) {
  final d = licenseBizNoDigits(s);
  return d.length == 10
      ? '${d.substring(0, 3)}-${d.substring(3, 5)}-${d.substring(5)}'
      : s.trim();
}
