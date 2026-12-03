/// 사업자등록증 보관함 (`business_licenses`). 명함 수첩 옆 탭.
library;

enum BusinessLicenseListFilter { all, mine }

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
  );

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
  );
}

String licenseBizNoDigits(String s) => s.replaceAll(RegExp(r'\D'), '');

String formatLicenseBizNo(String s) {
  final d = licenseBizNoDigits(s);
  return d.length == 10
      ? '${d.substring(0, 3)}-${d.substring(3, 5)}-${d.substring(5)}'
      : s.trim();
}
