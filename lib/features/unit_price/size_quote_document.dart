import 'dart:convert';

import 'package:coad_customer_calls/core/utils/korean_amount_words.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

const kSizeQuoteKindMain = 'main';
const kSizeQuoteKindAccessory = 'accessory';
const kSizeQuoteKindOther = 'other';

const kSizeQuoteKindOrder = [
  kSizeQuoteKindMain,
  kSizeQuoteKindAccessory,
  kSizeQuoteKindOther,
];

const kSizeQuoteUnits = ['SET', 'EA', '식', '장', 'M'];

const kSizeQuoteMarkupNone = 'none';
const kSizeQuoteMarkupPercent = 'percent';
const kSizeQuoteMarkupAmount = 'amount';
const kSizeQuoteMarkupBoth = 'both';

const kSizeQuoteFitLineName = '금액 조정';

const kSizeQuoteDetailBody = 'body';
const kSizeQuoteDetailSensor = 'sensor';
const kSizeQuoteDetailInstall = 'install';
const kSizeQuoteDetailTransport = 'transport';

const kSizeQuoteDetailOrder = [
  kSizeQuoteDetailBody,
  kSizeQuoteDetailSensor,
  kSizeQuoteDetailInstall,
  kSizeQuoteDetailTransport,
];

const kSizeQuoteDefaultSensor = 200000;
const kSizeQuoteDefaultInstall = 800000;
const kSizeQuoteDefaultTransport = 300000;

String sizeQuoteDetailLabel(String role) {
  switch (role) {
    case kSizeQuoteDetailSensor:
      return '센서';
    case kSizeQuoteDetailInstall:
      return '시공비';
    case kSizeQuoteDetailTransport:
      return '운반장비대';
    default:
      return '본체';
  }
}

String? normalizeSizeQuoteDetailRole(Object? raw) {
  switch ('${raw ?? ''}'.trim()) {
    case kSizeQuoteDetailBody:
    case '본체':
      return kSizeQuoteDetailBody;
    case kSizeQuoteDetailSensor:
    case '센서':
    case '센처':
      return kSizeQuoteDetailSensor;
    case kSizeQuoteDetailInstall:
    case '시공비':
      return kSizeQuoteDetailInstall;
    case kSizeQuoteDetailTransport:
    case '운반장비대':
      return kSizeQuoteDetailTransport;
    default:
      return null;
  }
}

String sizeQuoteDetailBodyName(String modelName) {
  final model = modelName.trim();
  if (model.isEmpty) return '본체';
  if (model.endsWith('본체')) return model;
  return '$model 본체';
}

/// 목표 단가에서 센서·시공비·운반장비대를 뺀 본체 단가. 0원 아래로는 내려가지 않는다.
int sizeQuoteDetailBodyUnit({
  required int targetUnit,
  required int sensor,
  required int install,
  required int transport,
}) {
  final extras =
      (sensor < 0 ? 0 : sensor) +
      (install < 0 ? 0 : install) +
      (transport < 0 ? 0 : transport);
  final target = targetUnit < 0 ? 0 : targetUnit;
  final body = target - extras;
  return body < 0 ? 0 : body;
}

String sizeQuoteSignedWon(int value) {
  final won = NumberFormat('#,###');
  if (value == 0) return '0원';
  final sign = value > 0 ? '+' : '−';
  return '$sign${won.format(value.abs())}원';
}

/// 부호가 붙은 퍼센트. 소수 한 자리까지, 0.0은 정수로.
String sizeQuoteSignedPercent(num pct) {
  if (pct == 0) return '0%';
  final absPct = pct.abs();
  final rounded = (absPct * 10).round() / 10;
  final body = rounded == rounded.roundToDouble()
      ? '${rounded.round()}'
      : rounded.toStringAsFixed(1);
  final sign = pct > 0 ? '+' : '−';
  return '$sign$body%';
}

/// 표준단가와 목표(판매) 단가의 차이. 같으면 `차이 없음`.
String sizeQuotePriceGapLabel({
  required int standardPrice,
  required int targetUnit,
}) {
  final delta = targetUnit - standardPrice;
  if (delta == 0) return '차이 없음';
  final amount = sizeQuoteSignedWon(delta);
  if (standardPrice <= 0) return amount;
  final pct = delta / standardPrice * 100;
  return '$amount (${sizeQuoteSignedPercent(pct)})';
}

String sizeQuoteKindLabel(String kind) {
  switch (kind) {
    case kSizeQuoteKindAccessory:
      return '부자재';
    case kSizeQuoteKindOther:
      return '기타';
    default:
      return '메인';
  }
}

String normalizeSizeQuoteKind(String? raw) {
  switch ((raw ?? '').trim()) {
    case kSizeQuoteKindAccessory:
    case '부자재':
    case 'sub':
      return kSizeQuoteKindAccessory;
    case kSizeQuoteKindOther:
    case '기타':
      return kSizeQuoteKindOther;
    default:
      return kSizeQuoteKindMain;
  }
}

String normalizeSizeQuoteMarkup(String? raw) {
  switch ((raw ?? '').trim()) {
    case kSizeQuoteMarkupPercent:
    case '%':
      return kSizeQuoteMarkupPercent;
    case kSizeQuoteMarkupAmount:
    case '금액':
      return kSizeQuoteMarkupAmount;
    case kSizeQuoteMarkupBoth:
      return kSizeQuoteMarkupBoth;
    default:
      return kSizeQuoteMarkupNone;
  }
}

num readSizeQuoteMarkupPercent(Map<String, dynamic> json) {
  final raw = json['markupPercent'] ?? json['markup_percent'];
  if (raw != null && '$raw'.trim().isNotEmpty) {
    return num.tryParse('$raw') ?? 0;
  }
  final type = normalizeSizeQuoteMarkup(
    '${json['markupType'] ?? json['markup_type'] ?? ''}',
  );
  if (type == kSizeQuoteMarkupPercent) {
    return num.tryParse(
          '${json['markupValue'] ?? json['markup_value'] ?? 0}',
        ) ??
        0;
  }
  return 0;
}

int readSizeQuoteMarkupAmount(Map<String, dynamic> json) {
  final raw = json['markupAmount'] ?? json['markup_amount'];
  if (raw != null && '$raw'.trim().isNotEmpty) {
    return int.tryParse('$raw') ?? 0;
  }
  final type = normalizeSizeQuoteMarkup(
    '${json['markupType'] ?? json['markup_type'] ?? ''}',
  );
  if (type == kSizeQuoteMarkupAmount) {
    return num.tryParse(
          '${json['markupValue'] ?? json['markup_value'] ?? 0}',
        )?.round() ??
        0;
  }
  return 0;
}

int sizeQuoteApplyMarkup({
  required int standardPrice,
  String markupType = kSizeQuoteMarkupNone,
  num markupValue = 0,
  num percent = 0,
  int amount = 0,
}) {
  if (standardPrice <= 0) return 0;
  final parts = _sizeQuoteMarkupParts(
    markupType: markupType,
    markupValue: markupValue,
    percent: percent,
    amount: amount,
  );
  var next = (standardPrice * (1 + parts.percent / 100)).round();
  next += parts.amount;
  return next < 0 ? 0 : next;
}

String sizeQuoteMarkupSummary({
  String markupType = kSizeQuoteMarkupNone,
  num markupValue = 0,
  num percent = 0,
  int amount = 0,
}) {
  final parts = _sizeQuoteMarkupParts(
    markupType: markupType,
    markupValue: markupValue,
    percent: percent,
    amount: amount,
  );
  final bits = <String>[];
  if (parts.percent != 0) {
    final p = parts.percent == parts.percent.roundToDouble()
        ? '${parts.percent.round()}'
        : parts.percent.toStringAsFixed(1);
    final sign = parts.percent > 0 ? '+' : '';
    bits.add('$sign$p%');
  }
  if (parts.amount != 0) {
    final won = NumberFormat('#,###');
    final sign = parts.amount > 0 ? '+' : '';
    bits.add('$sign${won.format(parts.amount)}원');
  }
  return bits.join(' ');
}

({num percent, int amount}) _sizeQuoteMarkupParts({
  required String markupType,
  required num markupValue,
  required num percent,
  required int amount,
}) {
  if (percent != 0 || amount != 0) {
    return (percent: percent, amount: amount);
  }
  final type = normalizeSizeQuoteMarkup(markupType);
  if (type == kSizeQuoteMarkupPercent) {
    return (percent: markupValue, amount: 0);
  }
  if (type == kSizeQuoteMarkupAmount) {
    return (percent: 0, amount: markupValue.round());
  }
  return (percent: 0, amount: 0);
}

class SizeQuoteLine {
  const SizeQuoteLine({
    required this.name,
    this.spec = '',
    this.unit = 'EA',
    this.qty = 1,
    this.unitPrice,
    this.note = '',
    this.kind = kSizeQuoteKindMain,
    this.isProduct = false,
    this.detailRole,
    this.widthMm = 0,
    this.heightMm = 0,
    this.standardPrice = 0,
  });

  final String name;
  final String spec;
  final String unit;
  final int qty;
  final int? unitPrice;
  final String note;
  final String kind;
  final bool isProduct;

  /// 세부견적 역할. 본체·센서·시공비·운반장비대. 기본 견적이면 null.
  final String? detailRole;

  /// 이 줄이 속한 사이즈. 없으면 견적서의 대표 사이즈다.
  final int widthMm;
  final int heightMm;

  /// 이 사이즈의 표준단가. 제품·본체 줄에만 둔다. 고객 용지에는 찍지 않는다.
  final int standardPrice;

  int get amount {
    final p = unitPrice ?? 0;
    // 「나머지 맞추기」로 넣은 금액 조정 줄만 깎는 금액(음수)이 될 수 있다.
    if (p < 0 && !sizeQuoteLineIsFit(this)) return 0;
    return p * qty;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'spec': spec,
    'unit': unit,
    'qty': qty,
    'unitPrice': unitPrice,
    'note': note,
    'kind': kind,
    'isProduct': isProduct,
    if (detailRole != null) 'detailRole': detailRole,
    if (widthMm > 0) 'widthMm': widthMm,
    if (heightMm > 0) 'heightMm': heightMm,
    if (standardPrice > 0) 'standardPrice': standardPrice,
  };

  factory SizeQuoteLine.fromJson(Map<String, dynamic> json) {
    return SizeQuoteLine(
      name: (json['name'] ?? '').toString(),
      spec: (json['spec'] ?? '').toString(),
      unit: (json['unit'] ?? '').toString(),
      qty: int.tryParse('${json['qty'] ?? 1}') ?? 1,
      unitPrice: int.tryParse(
        '${json['unitPrice'] ?? json['unit_price'] ?? ''}',
      ),
      note: (json['note'] ?? '').toString(),
      kind: normalizeSizeQuoteKind(
        (json['kind'] ?? json['category'] ?? '').toString(),
      ),
      isProduct: json['isProduct'] == true || json['is_product'] == true,
      detailRole: normalizeSizeQuoteDetailRole(
        json['detailRole'] ?? json['detail_role'],
      ),
      widthMm: int.tryParse('${json['widthMm'] ?? json['width_mm'] ?? 0}') ?? 0,
      heightMm:
          int.tryParse('${json['heightMm'] ?? json['height_mm'] ?? 0}') ?? 0,
      standardPrice:
          int.tryParse(
            '${json['standardPrice'] ?? json['standard_price'] ?? 0}',
          ) ??
          0,
    );
  }

  SizeQuoteLine copyWith({
    String? name,
    String? spec,
    String? unit,
    int? qty,
    int? unitPrice,
    bool clearUnitPrice = false,
    String? note,
    String? kind,
    bool? isProduct,
    String? detailRole,
    int? widthMm,
    int? heightMm,
    int? standardPrice,
  }) {
    return SizeQuoteLine(
      name: name ?? this.name,
      spec: spec ?? this.spec,
      unit: unit ?? this.unit,
      qty: qty ?? this.qty,
      unitPrice: clearUnitPrice ? null : (unitPrice ?? this.unitPrice),
      note: note ?? this.note,
      kind: kind ?? this.kind,
      isProduct: isProduct ?? this.isProduct,
      detailRole: detailRole ?? this.detailRole,
      widthMm: widthMm ?? this.widthMm,
      heightMm: heightMm ?? this.heightMm,
      standardPrice: standardPrice ?? this.standardPrice,
    );
  }
}

class SizeQuoteEditEvent {
  const SizeQuoteEditEvent({
    required this.at,
    required this.by,
    required this.summary,
  });

  final String at;
  final String by;
  final String summary;

  Map<String, dynamic> toJson() => {'at': at, 'by': by, 'summary': summary};

  factory SizeQuoteEditEvent.fromJson(Map<String, dynamic> json) {
    return SizeQuoteEditEvent(
      at: (json['at'] ?? '').toString(),
      by: (json['by'] ?? '').toString(),
      summary: (json['summary'] ?? '').toString(),
    );
  }
}

class SizeQuotePromoImage {
  const SizeQuotePromoImage({
    required this.id,
    required this.modelId,
    this.title = '',
    required this.storagePath,
    this.sortOrder = 0,
    this.createdBy,
    this.createdAt,
  });

  final String id;
  final String modelId;
  final String title;
  final String storagePath;
  final int sortOrder;
  final String? createdBy;
  final String? createdAt;

  factory SizeQuotePromoImage.fromJson(Map<String, dynamic> json) {
    return SizeQuotePromoImage(
      id: '${json['id'] ?? ''}',
      modelId: '${json['model_id'] ?? json['modelId'] ?? ''}',
      title: '${json['title'] ?? ''}',
      storagePath: '${json['storage_path'] ?? json['storagePath'] ?? ''}',
      sortOrder:
          (json['sort_order'] as num?)?.toInt() ??
          int.tryParse('${json['sortOrder'] ?? 0}') ??
          0,
      createdBy: (json['created_by'] ?? json['createdBy'])?.toString(),
      createdAt: (json['created_at'] ?? json['createdAt'])?.toString(),
    );
  }

  SizeQuotePromoImage copyWith({
    String? title,
    String? storagePath,
    int? sortOrder,
  }) {
    return SizeQuotePromoImage(
      id: id,
      modelId: modelId,
      title: title ?? this.title,
      storagePath: storagePath ?? this.storagePath,
      sortOrder: sortOrder ?? this.sortOrder,
      createdBy: createdBy,
      createdAt: createdAt,
    );
  }
}

/// 사이즈 표준단가에서 작성하는 영업 견적서.
class SizeQuoteDocument {
  const SizeQuoteDocument({
    required this.id,
    required this.customerName,
    this.phone = '',
    this.email = '',
    this.site = '',
    this.address = '',
    this.workName = '',
    this.quoteNo = '',
    required this.ymd,
    this.categoryId,
    this.categoryName = '',
    this.modelId,
    this.modelName = '',
    this.widthMm = 0,
    this.heightMm = 0,
    this.quantity = 1,
    this.standardPrice = 0,
    this.markupType = kSizeQuoteMarkupNone,
    this.markupValue = 0,
    this.markupPercent = 0,
    this.markupAmount = 0,
    this.lines = const [],
    this.promoImageIds = const [],
    this.note = '',
    this.createdBy,
    this.createdAt,
    this.updatedBy,
    this.updatedAt,
    this.sentYmd,
    this.emailSentYmd,
    this.negoAmount = 0,
    this.negoPercent = 0,
    this.targetTotal,
    this.editHistory = const [],
    this.pdfPath,
    this.pdfUploadedAt,
    this.pdfUploadedBy,
  });

  final String id;
  final String customerName;
  final String phone;
  final String email;
  final String site;
  final String address;
  final String workName;
  final String quoteNo;
  final String ymd;
  final String? categoryId;
  final String categoryName;
  final String? modelId;
  final String modelName;
  final int widthMm;
  final int heightMm;
  final int quantity;
  final int standardPrice;
  final String markupType;
  final num markupValue;
  final num markupPercent;
  final int markupAmount;
  final List<SizeQuoteLine> lines;
  final List<String> promoImageIds;
  final String note;
  final String? createdBy;
  final String? createdAt;
  final String? updatedBy;
  final String? updatedAt;
  final String? sentYmd;
  final String? emailSentYmd;
  final int negoAmount;
  final double negoPercent;
  final int? targetTotal;
  final List<SizeQuoteEditEvent> editHistory;
  final String? pdfPath;
  final String? pdfUploadedAt;
  final String? pdfUploadedBy;

  static const editHistoryLimit = 40;

  int get sellingUnitPrice => sizeQuoteApplyMarkup(
    standardPrice: standardPrice,
    markupType: markupType,
    markupValue: markupValue,
    percent: markupPercent,
    amount: markupAmount,
  );

  String get sizeLabel {
    if (widthMm <= 0 || heightMm <= 0) return '';
    return '$widthMm×$heightMm';
  }

  bool get hasCloudPdf => (pdfPath ?? '').trim().isNotEmpty;

  int get listTotal => lines.fold(0, (sum, e) => sum + e.amount);

  int get negoOff {
    final list = listTotal;
    if (list <= 0) return 0;
    if (negoPercent > 0) {
      final cut = (list * negoPercent / 100).round();
      return cut > list ? list : cut;
    }
    if (negoAmount > 0) return negoAmount > list ? list : negoAmount;
    return 0;
  }

  bool get hasNego => negoOff > 0;

  int get total => listTotal - negoOff;

  int? get remainingToTarget {
    final target = targetTotal;
    if (target == null || target <= 0) return null;
    return target - total;
  }

  String get negoSummary {
    if (!hasNego) return '';
    final won = NumberFormat('#,###');
    if (negoPercent > 0) {
      final p = negoPercent == negoPercent.roundToDouble()
          ? '${negoPercent.round()}'
          : negoPercent.toStringAsFixed(1);
      return '$p% (−${won.format(negoOff)}원)';
    }
    return '−${won.format(negoOff)}원';
  }

  bool get isDetailQuote => sizeQuoteLinesAreDetail(lines);

  /// 마진·네고·금액조정 전의 기준 합계. 제품은 그 사이즈의 표준단가×수량이다.
  /// 줄에 표준단가가 없으면 첫 제품만 견적서 표준단가를 쓴다.
  /// 세부견적의 센서·시공비·운반장비대는 목표 단가를 나눈 것이라 기준에 넣지 않는다.
  int get baselineTotal {
    var sum = 0;
    var seenProduct = false;
    for (final line in lines) {
      if (sizeQuoteLineIsFit(line)) continue;
      if (sizeQuoteLineIsDetailPart(line)) continue;
      if (line.isProduct) {
        final qty = line.qty <= 0 ? 1 : line.qty;
        final own = line.standardPrice;
        final standard = own > 0
            ? own
            : (!seenProduct && standardPrice > 0 ? standardPrice : 0);
        seenProduct = true;
        if (standard > 0) {
          sum += standard * qty;
          continue;
        }
      }
      sum += line.amount;
    }
    return sum;
  }

  /// 최종 금액이 기준 합계에서 움직인 차액. 0이면 변경 없음.
  int get finalDelta => total - baselineTotal;

  bool get finalUnchanged => finalDelta == 0;

  String get finalChangeLabel {
    if (finalUnchanged) return '변경 없음';
    final won = NumberFormat('#,###');
    if (finalDelta > 0) return '변경 +${won.format(finalDelta)}원';
    return '변경 −${won.format(-finalDelta)}원';
  }

  String get markupSummary => sizeQuoteMarkupSummary(
    markupType: markupType,
    markupValue: markupValue,
    percent: markupPercent,
    amount: markupAmount,
  );

  bool get isSent => (sentYmd ?? '').trim().isNotEmpty;
  bool get isEmailSent => (emailSentYmd ?? '').trim().isNotEmpty;

  bool get wasEdited =>
      (updatedAt ?? '').trim().isNotEmpty &&
      (updatedAt!.trim() != (createdAt ?? '').trim() ||
          ((updatedBy ?? '').trim().isNotEmpty &&
              (updatedBy!.trim() != (createdBy ?? '').trim())));

  List<SizeQuoteLine> linesOfKind(String kind) =>
      lines.where((e) => e.kind == kind).toList();

  SizeQuoteLine? get productLine {
    for (final line in lines) {
      if (line.isProduct) return line;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'customerName': customerName,
    'phone': phone,
    'email': email,
    'site': site,
    'address': address,
    'workName': workName,
    'quoteNo': quoteNo,
    'ymd': ymd,
    'categoryId': categoryId,
    'categoryName': categoryName,
    'modelId': modelId,
    'modelName': modelName,
    'widthMm': widthMm,
    'heightMm': heightMm,
    'quantity': quantity,
    'standardPrice': standardPrice,
    'markupType': markupType,
    'markupValue': markupValue,
    'markupPercent': markupPercent,
    'markupAmount': markupAmount,
    'lines': lines.map((e) => e.toJson()).toList(),
    'promoImageIds': promoImageIds,
    'note': note,
    'createdBy': createdBy,
    'createdAt': createdAt,
    'updatedBy': updatedBy,
    'updatedAt': updatedAt,
    'sentYmd': sentYmd,
    'emailSentYmd': emailSentYmd,
    'negoAmount': negoAmount,
    'negoPercent': negoPercent,
    'targetTotal': targetTotal,
    'editHistory': editHistory.map((e) => e.toJson()).toList(),
    'pdfPath': pdfPath,
    'pdfUploadedAt': pdfUploadedAt,
    'pdfUploadedBy': pdfUploadedBy,
  };

  factory SizeQuoteDocument.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'];
    final rawHistory = json['editHistory'] ?? json['edit_history'];
    final rawPromo = json['promoImageIds'] ?? json['promo_image_ids'];
    String? ymdOf(Object? raw) {
      if (raw == null) return null;
      final s = raw.toString().split('T').first.split(' ').first.trim();
      return s.isEmpty ? null : s;
    }

    return SizeQuoteDocument(
      id: (json['id'] ?? '').toString(),
      customerName: (json['customerName'] ?? json['customer_name'] ?? '')
          .toString(),
      phone: (json['phone'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      site: (json['site'] ?? json['site_name'] ?? '').toString(),
      address: (json['address'] ?? '').toString(),
      workName: (json['workName'] ?? json['work_name'] ?? '').toString(),
      quoteNo: (json['quoteNo'] ?? json['quote_no'] ?? '').toString(),
      ymd: ymdOf(json['ymd'] ?? json['quote_date']) ?? '',
      categoryId: () {
        final raw = json['categoryId'] ?? json['category_id'];
        if (raw == null) return null;
        final s = raw.toString().trim();
        return s.isEmpty ? null : s;
      }(),
      categoryName: (json['categoryName'] ?? json['category_name'] ?? '')
          .toString(),
      modelId: () {
        final raw = json['modelId'] ?? json['model_id'];
        if (raw == null) return null;
        final s = raw.toString().trim();
        return s.isEmpty ? null : s;
      }(),
      modelName: (json['modelName'] ?? json['model_name'] ?? '').toString(),
      widthMm: int.tryParse('${json['widthMm'] ?? json['width_mm'] ?? 0}') ?? 0,
      heightMm:
          int.tryParse('${json['heightMm'] ?? json['height_mm'] ?? 0}') ?? 0,
      quantity: int.tryParse('${json['quantity'] ?? json['qty'] ?? 1}') ?? 1,
      standardPrice:
          int.tryParse(
            '${json['standardPrice'] ?? json['standard_price'] ?? 0}',
          ) ??
          0,
      markupType: normalizeSizeQuoteMarkup(
        (json['markupType'] ?? json['markup_type'] ?? '').toString(),
      ),
      markupValue:
          num.tryParse('${json['markupValue'] ?? json['markup_value'] ?? 0}') ??
          0,
      markupPercent: readSizeQuoteMarkupPercent(json),
      markupAmount: readSizeQuoteMarkupAmount(json),
      lines: rawLines is List
          ? rawLines
                .whereType<Map>()
                .map(
                  (e) => SizeQuoteLine.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
      promoImageIds: rawPromo is List
          ? rawPromo
                .map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toList()
          : const [],
      note: (json['note'] ?? '').toString(),
      createdBy: (json['createdBy'] ?? json['created_by'])?.toString(),
      createdAt: (json['createdAt'] ?? json['created_at'])?.toString(),
      updatedBy: (json['updatedBy'] ?? json['updated_by'])?.toString(),
      updatedAt: (json['updatedAt'] ?? json['updated_at'])?.toString(),
      sentYmd: ymdOf(json['sentYmd'] ?? json['sent_ymd']),
      emailSentYmd: ymdOf(json['emailSentYmd'] ?? json['email_sent_ymd']),
      negoAmount:
          int.tryParse('${json['negoAmount'] ?? json['nego_amount'] ?? 0}') ??
          0,
      negoPercent:
          double.tryParse(
            '${json['negoPercent'] ?? json['nego_percent'] ?? 0}',
          ) ??
          0,
      targetTotal: () {
        final raw = json['targetTotal'] ?? json['target_total'];
        if (raw == null || '$raw'.trim().isEmpty) return null;
        return int.tryParse('$raw');
      }(),
      editHistory: rawHistory is List
          ? rawHistory
                .whereType<Map>()
                .map(
                  (e) =>
                      SizeQuoteEditEvent.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
      pdfPath: () {
        final raw = json['pdfPath'] ?? json['pdf_path'];
        if (raw == null) return null;
        final s = raw.toString().trim();
        return s.isEmpty ? null : s;
      }(),
      pdfUploadedAt: (json['pdfUploadedAt'] ?? json['pdf_uploaded_at'])
          ?.toString(),
      pdfUploadedBy: (json['pdfUploadedBy'] ?? json['pdf_uploaded_by'])
          ?.toString(),
    );
  }

  SizeQuoteDocument copyWith({
    String? customerName,
    String? phone,
    String? email,
    String? site,
    String? address,
    String? workName,
    String? quoteNo,
    String? ymd,
    String? categoryId,
    String? categoryName,
    String? modelId,
    String? modelName,
    int? widthMm,
    int? heightMm,
    int? quantity,
    int? standardPrice,
    String? markupType,
    num? markupValue,
    num? markupPercent,
    int? markupAmount,
    List<SizeQuoteLine>? lines,
    List<String>? promoImageIds,
    String? note,
    String? createdBy,
    String? createdAt,
    String? updatedBy,
    String? updatedAt,
    String? sentYmd,
    bool clearSentYmd = false,
    String? emailSentYmd,
    bool clearEmailSentYmd = false,
    int? negoAmount,
    double? negoPercent,
    int? targetTotal,
    bool clearTargetTotal = false,
    List<SizeQuoteEditEvent>? editHistory,
    String? pdfPath,
    String? pdfUploadedAt,
    String? pdfUploadedBy,
  }) {
    return SizeQuoteDocument(
      id: id,
      customerName: customerName ?? this.customerName,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      site: site ?? this.site,
      address: address ?? this.address,
      workName: workName ?? this.workName,
      quoteNo: quoteNo ?? this.quoteNo,
      ymd: ymd ?? this.ymd,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      modelId: modelId ?? this.modelId,
      modelName: modelName ?? this.modelName,
      widthMm: widthMm ?? this.widthMm,
      heightMm: heightMm ?? this.heightMm,
      quantity: quantity ?? this.quantity,
      standardPrice: standardPrice ?? this.standardPrice,
      markupType: markupType ?? this.markupType,
      markupValue: markupValue ?? this.markupValue,
      markupPercent: markupPercent ?? this.markupPercent,
      markupAmount: markupAmount ?? this.markupAmount,
      lines: lines ?? this.lines,
      promoImageIds: promoImageIds ?? this.promoImageIds,
      note: note ?? this.note,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt ?? this.createdAt,
      updatedBy: updatedBy ?? this.updatedBy,
      updatedAt: updatedAt ?? this.updatedAt,
      sentYmd: clearSentYmd ? null : (sentYmd ?? this.sentYmd),
      emailSentYmd: clearEmailSentYmd
          ? null
          : (emailSentYmd ?? this.emailSentYmd),
      negoAmount: negoAmount ?? this.negoAmount,
      negoPercent: negoPercent ?? this.negoPercent,
      targetTotal: clearTargetTotal ? null : (targetTotal ?? this.targetTotal),
      editHistory: editHistory ?? this.editHistory,
      pdfPath: pdfPath ?? this.pdfPath,
      pdfUploadedAt: pdfUploadedAt ?? this.pdfUploadedAt,
      pdfUploadedBy: pdfUploadedBy ?? this.pdfUploadedBy,
    );
  }
}

class SizeQuoteSeed {
  const SizeQuoteSeed({
    required this.categoryId,
    required this.categoryName,
    required this.modelId,
    required this.modelName,
    required this.widthMm,
    required this.heightMm,
    required this.standardPrice,
  });

  final String categoryId;
  final String categoryName;
  final String modelId;
  final String modelName;
  final int widthMm;
  final int heightMm;
  final int standardPrice;

  /// 제품을 아직 안 고른 견적서(「새 견적서 → 직접 입력」).
  bool get isEmpty =>
      modelId.trim().isEmpty && modelName.trim().isEmpty && standardPrice <= 0;

  /// 셔터 견적기에서 온 제품. 표준단가 표가 없어 다른 사이즈를 표에서 못 고른다.
  bool get isShutter => categoryId.trim() == 'shutter';
}

const kSizeQuoteEmptySeed = SizeQuoteSeed(
  categoryId: '',
  categoryName: '',
  modelId: '',
  modelName: '',
  widthMm: 0,
  heightMm: 0,
  standardPrice: 0,
);

SizeQuoteLine sizeQuoteProductLine({
  required SizeQuoteSeed seed,
  int quantity = 1,
  String markupType = kSizeQuoteMarkupNone,
  num markupValue = 0,
  num markupPercent = 0,
  int markupAmount = 0,
}) {
  final selling = sizeQuoteApplyMarkup(
    standardPrice: seed.standardPrice,
    markupType: markupType,
    markupValue: markupValue,
    percent: markupPercent,
    amount: markupAmount,
  );
  final won = NumberFormat('#,###');
  final markup = sizeQuoteMarkupSummary(
    markupType: markupType,
    markupValue: markupValue,
    percent: markupPercent,
    amount: markupAmount,
  );
  return SizeQuoteLine(
    name: seed.modelName,
    spec: '${seed.widthMm}×${seed.heightMm}',
    unit: 'SET',
    qty: quantity <= 0 ? 1 : quantity,
    unitPrice: selling,
    kind: kSizeQuoteKindMain,
    isProduct: true,
    widthMm: seed.widthMm,
    heightMm: seed.heightMm,
    standardPrice: seed.standardPrice,
    note: [
      '표준단가 ${won.format(seed.standardPrice)}원',
      if (markup.isNotEmpty) markup,
    ].join(' '),
  );
}

/// 공사명 기본값. 모델 코드(PREMIUM)가 아니라 상위 분류(스피드도어)를 쓴다.
String sizeQuoteDefaultWorkName({
  required String categoryName,
  required String modelName,
}) {
  final category = categoryName.trim();
  final model = modelName.trim();
  final head = category.isNotEmpty ? category : model;
  if (head.isEmpty) return '설치 공사';
  return '$head 설치 공사';
}

/// 비어 있거나 예전 자동값(`PREMIUM 설치 공사`)이면 상위 분류 공사명으로 바꾼다.
String sizeQuoteResolvedWorkName({
  required String workName,
  required String categoryName,
  required String modelName,
}) {
  final stored = workName.trim();
  final model = modelName.trim();
  final legacy = model.isEmpty ? '' : '$model 설치 공사';
  if (stored.isEmpty || (legacy.isNotEmpty && stored == legacy)) {
    return sizeQuoteDefaultWorkName(
      categoryName: categoryName,
      modelName: modelName,
    );
  }
  return stored;
}

/// 견적서에 찍을 로그인 담당자. 이름이 있으면 이름, 직책이 있으면 뒤에 붙인다.
String sizeQuoteStaffLabel({
  required String name,
  String? title,
  String fallback = '',
}) {
  final who = name.trim().isNotEmpty ? name.trim() : fallback.trim();
  if (who.isEmpty) return '';
  final job = (title ?? '').trim();
  if (job.isEmpty || job == '팀원' || who.contains(job)) return who;
  return '$who $job';
}

/// 담당자 이름 뒤에 ` (H.P 010-0000-0000)` 을 붙인다.
String sizeQuoteManagerLine(String name, String? phone) {
  final who = name.trim();
  if (who.contains('H.P')) return who;
  final digits = normalizePhoneDigits(phone ?? '');
  if (digits.length < 9) return who;
  final hp = formatKoreanPhoneHyphenated(digits);
  if (who.isEmpty) return '(H.P $hp)';
  return '$who (H.P $hp)';
}

SizeQuoteDocument sizeQuoteFromSeed({
  required SizeQuoteSeed seed,
  required String ymd,
  String? createdBy,
  String id = '',
}) {
  return SizeQuoteDocument(
    id: id,
    customerName: '',
    ymd: ymd,
    categoryId: seed.categoryId,
    categoryName: seed.categoryName,
    modelId: seed.modelId,
    modelName: seed.modelName,
    widthMm: seed.widthMm,
    heightMm: seed.heightMm,
    quantity: 1,
    standardPrice: seed.standardPrice,
    workName: sizeQuoteDefaultWorkName(
      categoryName: seed.categoryName,
      modelName: seed.modelName,
    ),
    createdBy: createdBy,
    lines: [sizeQuoteProductLine(seed: seed)],
  );
}

/// 제품 라인의 판매단가·수량·규격을 표준단가+마진과 맞춘다.
List<SizeQuoteLine> sizeQuoteSyncProductLine({
  required List<SizeQuoteLine> lines,
  required SizeQuoteSeed seed,
  required int quantity,
  required String markupType,
  required num markupValue,
  num markupPercent = 0,
  int markupAmount = 0,
}) {
  final product = sizeQuoteProductLine(
    seed: seed,
    quantity: quantity,
    markupType: markupType,
    markupValue: markupValue,
    markupPercent: markupPercent,
    markupAmount: markupAmount,
  );
  final next = <SizeQuoteLine>[];
  var replaced = false;
  for (final line in lines) {
    if (line.isProduct && !replaced) {
      next.add(product);
      replaced = true;
    } else {
      next.add(line);
    }
  }
  if (!replaced) next.insert(0, product);
  return next;
}

/// 퍼센트를 [delta]만큼 올리고 내린다.
int sizeQuoteStepPercent(num current, int delta, {int min = 0, int max = 100}) {
  final next = current.round() + delta;
  if (next < min) return min;
  if (next > max) return max;
  return next;
}

/// 금액을 [delta]만큼 올리고 내린다.
int sizeQuoteStepAmount(int current, int delta, {int min = 0, int? max}) {
  var next = current + delta;
  if (next < min) next = min;
  if (max != null && next > max) next = max;
  return next;
}

int sizeQuoteAdjustmentForTarget({
  required int listTotalWithoutFit,
  required int targetTotal,
  required int negoAmount,
  required double negoPercent,
}) {
  if (targetTotal <= 0) return 0;
  if (negoPercent > 0) {
    final factor = 1 - (negoPercent / 100);
    if (factor <= 0) return 0;
    return (targetTotal / factor).round() - listTotalWithoutFit;
  }
  final off = negoAmount < 0 ? 0 : negoAmount;
  return targetTotal + off - listTotalWithoutFit;
}

/// 「나머지 맞추기」가 넣은 금액 조정 줄.
bool sizeQuoteLineIsFit(SizeQuoteLine line) =>
    line.kind == kSizeQuoteKindOther &&
    (line.name.trim() == kSizeQuoteFitLineName || line.note.trim() == 'fit');

bool sizeQuoteLineIsDetail(SizeQuoteLine line) =>
    (line.detailRole ?? '').isNotEmpty;

/// 센서·시공비·운반장비대. 본체는 제품 라인이라 여기 넣지 않는다.
bool sizeQuoteLineIsDetailPart(SizeQuoteLine line) {
  final role = line.detailRole;
  return role == kSizeQuoteDetailSensor ||
      role == kSizeQuoteDetailInstall ||
      role == kSizeQuoteDetailTransport;
}

bool sizeQuoteLinesAreDetail(Iterable<SizeQuoteLine> lines) =>
    lines.any((e) => e.detailRole == kSizeQuoteDetailBody);

bool sizeQuoteLineIsExtra(SizeQuoteLine line) =>
    !line.isProduct && !sizeQuoteLineIsDetail(line) && !sizeQuoteLineIsFit(line);

bool sizeQuoteLineShowsOnPaper(SizeQuoteLine line) {
  if (sizeQuoteLineIsDetail(line) && line.amount <= 0) return false;
  return true;
}

int sizeQuoteDetailUnitPrice(Iterable<SizeQuoteLine> lines, String role) {
  for (final line in lines) {
    if (line.detailRole == role) return line.unitPrice ?? 0;
  }
  return 0;
}

/// 목표 단가를 본체·센서·시공비·운반장비대로 나눈다.
/// 본체는 목표에서 나머지를 뺀 금액이고, 0원인 센서·시공비·운반장비대는 빼 둔다.
List<SizeQuoteLine> sizeQuoteDetailLines({
  required SizeQuoteSeed seed,
  required int quantity,
  required int targetUnit,
  required int sensor,
  required int install,
  required int transport,
}) {
  final qty = quantity <= 0 ? 1 : quantity;
  final safeSensor = sensor < 0 ? 0 : sensor;
  final safeInstall = install < 0 ? 0 : install;
  final safeTransport = transport < 0 ? 0 : transport;
  final body = sizeQuoteDetailBodyUnit(
    targetUnit: targetUnit,
    sensor: safeSensor,
    install: safeInstall,
    transport: safeTransport,
  );
  final spec = seed.widthMm > 0 && seed.heightMm > 0
      ? '${seed.widthMm}×${seed.heightMm}'
      : '';
  SizeQuoteLine row({
    required String role,
    required String name,
    required String unit,
    required int price,
    required bool product,
  }) {
    return SizeQuoteLine(
      name: name,
      spec: spec,
      unit: unit,
      qty: qty,
      unitPrice: price,
      kind: kSizeQuoteKindMain,
      isProduct: product,
      detailRole: role,
      widthMm: seed.widthMm,
      heightMm: seed.heightMm,
      standardPrice: product ? seed.standardPrice : 0,
    );
  }

  return [
    row(
      role: kSizeQuoteDetailBody,
      name: sizeQuoteDetailBodyName(seed.modelName),
      unit: 'SET',
      price: body,
      product: true,
    ),
    if (safeSensor > 0)
      row(
        role: kSizeQuoteDetailSensor,
        name: '센서',
        unit: 'SET',
        price: safeSensor,
        product: false,
      ),
    if (safeInstall > 0)
      row(
        role: kSizeQuoteDetailInstall,
        name: '시공비',
        unit: '식',
        price: safeInstall,
        product: false,
      ),
    if (safeTransport > 0)
      row(
        role: kSizeQuoteDetailTransport,
        name: '운반장비대',
        unit: '식',
        price: safeTransport,
        product: false,
      ),
  ];
}

/// 한 사이즈의 견적 줄. 세부 항목 수량은 그 사이즈의 세트 수와 같다.
List<SizeQuoteLine> sizeQuoteSizeLines({
  required String modelName,
  required int widthMm,
  required int heightMm,
  required int quantity,
  required int standardPrice,
  required bool detail,
  required int unitPrice,
  int sensor = 0,
  int install = 0,
  int transport = 0,
}) {
  if (detail) {
    return sizeQuoteDetailLines(
      seed: SizeQuoteSeed(
        categoryId: '',
        categoryName: '',
        modelId: '',
        modelName: modelName,
        widthMm: widthMm,
        heightMm: heightMm,
        standardPrice: standardPrice,
      ),
      quantity: quantity,
      targetUnit: unitPrice,
      sensor: sensor,
      install: install,
      transport: transport,
    );
  }
  final qty = quantity <= 0 ? 1 : quantity;
  final won = NumberFormat('#,###');
  return [
    SizeQuoteLine(
      name: modelName,
      spec: widthMm > 0 && heightMm > 0 ? '$widthMm×$heightMm' : '',
      unit: 'SET',
      qty: qty,
      unitPrice: unitPrice,
      kind: kSizeQuoteKindMain,
      isProduct: true,
      widthMm: widthMm,
      heightMm: heightMm,
      standardPrice: standardPrice,
      note: standardPrice > 0 ? '표준단가 ${won.format(standardPrice)}원' : '',
    ),
  ];
}

/// 세부 항목이 목표보다 크면 비율대로 줄여 합이 목표를 넘지 않게 한다.
({int sensor, int install, int transport}) sizeQuoteScaledDetailParts({
  required int target,
  required int previousTarget,
  required int sensor,
  required int install,
  required int transport,
}) {
  final safeSensor = sensor < 0 ? 0 : sensor;
  final safeInstall = install < 0 ? 0 : install;
  final safeTransport = transport < 0 ? 0 : transport;
  final extras = safeSensor + safeInstall + safeTransport;
  if (target <= 0) {
    return (sensor: 0, install: 0, transport: 0);
  }
  if (extras <= target) {
    return (sensor: safeSensor, install: safeInstall, transport: safeTransport);
  }
  final oldBody = previousTarget > extras ? previousTarget - extras : 0;
  final oldSum = oldBody + extras;
  if (oldSum <= 0) {
    return (sensor: 0, install: 0, transport: 0);
  }
  final nextSensor = (safeSensor * target / oldSum).floor();
  final nextInstall = (safeInstall * target / oldSum).floor();
  var nextTransport = (safeTransport * target / oldSum).floor();
  if (nextSensor + nextInstall + nextTransport > target) {
    nextTransport = target - nextSensor - nextInstall;
    if (nextTransport < 0) nextTransport = 0;
  }
  return (sensor: nextSensor, install: nextInstall, transport: nextTransport);
}

/// 한 견적 안의 사이즈. 단가는 1세트 금액이고 수량을 곱하면 줄 금액이 된다.
class SizeQuoteSizeGroup {
  const SizeQuoteSizeGroup({
    required this.widthMm,
    required this.heightMm,
    required this.quantity,
    required this.standardPrice,
    required this.sensor,
    required this.install,
    required this.transport,
    required this.bodyUnit,
    required this.sellingUnit,
  });

  final int widthMm;
  final int heightMm;
  final int quantity;
  final int standardPrice;
  final int sensor;
  final int install;
  final int transport;
  final int bodyUnit;
  final int sellingUnit;

  String get label {
    if (widthMm <= 0 || heightMm <= 0) return '';
    return '$widthMm×$heightMm';
  }
}

int sizeQuoteStandardFromNote(String note) {
  final match = RegExp(r'표준단가\s*([0-9,]+)').firstMatch(note);
  if (match == null) return 0;
  return int.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0;
}

({int width, int height})? _parseSizeSpec(String spec) {
  final match = RegExp(r'^(\d+)\s*[×xX]\s*(\d+)$').firstMatch(spec.trim());
  if (match == null) return null;
  final width = int.tryParse(match.group(1)!);
  final height = int.tryParse(match.group(2)!);
  if (width == null || height == null || width <= 0 || height <= 0) {
    return null;
  }
  return (width: width, height: height);
}

String _lineSizeKey(SizeQuoteLine line, SizeQuoteDocument doc) {
  if (line.widthMm > 0 && line.heightMm > 0) {
    return '${line.widthMm}x${line.heightMm}';
  }
  final parsed = _parseSizeSpec(line.spec);
  if (parsed != null) return '${parsed.width}x${parsed.height}';
  return '${doc.widthMm}x${doc.heightMm}';
}

/// 견적 줄을 사이즈별로 나눈다. 첫 항목이 대표 사이즈다.
List<SizeQuoteSizeGroup> sizeQuoteSizesOf(SizeQuoteDocument doc) {
  final order = <String>[];
  final buckets = <String, List<SizeQuoteLine>>{};
  for (final line in doc.lines) {
    if (!line.isProduct && !sizeQuoteLineIsDetail(line)) continue;
    final key = _lineSizeKey(line, doc);
    buckets
        .putIfAbsent(key, () {
          order.add(key);
          return <SizeQuoteLine>[];
        })
        .add(line);
  }
  if (order.isEmpty) return const [];
  final docKey = '${doc.widthMm}x${doc.heightMm}';
  final primaryKey = buckets.containsKey(docKey) ? docKey : order.first;
  final keys = [
    primaryKey,
    for (final key in order)
      if (key != primaryKey) key,
  ];
  return [
    for (final key in keys)
      _sizeGroupOf(
        doc,
        key,
        buckets[key] ?? const [],
        primary: key == primaryKey,
      ),
  ];
}

SizeQuoteSizeGroup _sizeGroupOf(
  SizeQuoteDocument doc,
  String key,
  List<SizeQuoteLine> lines, {
  required bool primary,
}) {
  final parts = key.split('x');
  final width = parts.isEmpty ? 0 : int.tryParse(parts.first) ?? 0;
  final height = parts.length < 2 ? 0 : int.tryParse(parts[1]) ?? 0;
  SizeQuoteLine? product;
  var sensor = 0;
  var install = 0;
  var transport = 0;
  var body = 0;
  var detail = false;
  for (final line in lines) {
    if (line.detailRole == kSizeQuoteDetailBody || line.isProduct) {
      product ??= line;
    }
    final role = line.detailRole;
    if (role == kSizeQuoteDetailSensor) {
      sensor = line.unitPrice ?? 0;
      detail = true;
    } else if (role == kSizeQuoteDetailInstall) {
      install = line.unitPrice ?? 0;
      detail = true;
    } else if (role == kSizeQuoteDetailTransport) {
      transport = line.unitPrice ?? 0;
      detail = true;
    } else if (role == kSizeQuoteDetailBody) {
      body = line.unitPrice ?? 0;
      detail = true;
    }
  }
  final qty = (product?.qty ?? (primary ? doc.quantity : 1));
  final own = product?.standardPrice ?? 0;
  final noted = sizeQuoteStandardFromNote(product?.note ?? '');
  final standard = own > 0
      ? own
      : (noted > 0 ? noted : (primary ? doc.standardPrice : 0));
  final selling = detail
      ? body + sensor + install + transport
      : (product?.unitPrice ?? 0);
  return SizeQuoteSizeGroup(
    widthMm: width,
    heightMm: height,
    quantity: qty <= 0 ? 1 : qty,
    standardPrice: standard < 0 ? 0 : standard,
    sensor: sensor,
    install: install,
    transport: transport,
    bodyUnit: detail ? body : (product?.unitPrice ?? 0),
    sellingUnit: selling < 0 ? 0 : selling,
  );
}

/// 목록에 보여줄 사이즈. 한 사이즈면 대표 규격만, 여러 개면 수량까지 붙인다.
String sizeQuoteSizeListLabel(SizeQuoteDocument doc) {
  final sizes = sizeQuoteSizesOf(doc);
  if (sizes.length <= 1) return doc.sizeLabel;
  return sizes
      .map((size) {
        if (size.label.isEmpty) return '';
        if (size.quantity <= 1) return size.label;
        return '${size.label} ${size.quantity}SET';
      })
      .where((label) => label.isNotEmpty)
      .join(' · ');
}

List<SizeQuoteLine> sizeQuoteLinesWithoutFit(List<SizeQuoteLine> lines) =>
    lines.where((e) => !sizeQuoteLineIsFit(e)).toList();

/// 목표 총액에 맞추기 위해 기타 「금액 조정」 라인을 넣거나 고친다.
SizeQuoteDocument sizeQuoteFitToTarget(SizeQuoteDocument doc, int targetTotal) {
  if (targetTotal <= 0) {
    return doc.copyWith(
      clearTargetTotal: true,
      lines: sizeQuoteLinesWithoutFit(doc.lines),
    );
  }
  final baseLines = sizeQuoteLinesWithoutFit(doc.lines);
  final baseTotal = baseLines.fold(0, (sum, e) => sum + e.amount);
  final adj = sizeQuoteAdjustmentForTarget(
    listTotalWithoutFit: baseTotal,
    targetTotal: targetTotal,
    negoAmount: doc.negoAmount,
    negoPercent: doc.negoPercent,
  );
  if (adj == 0) {
    return doc.copyWith(targetTotal: targetTotal, lines: baseLines);
  }
  return doc.copyWith(
    targetTotal: targetTotal,
    lines: [
      ...baseLines,
      SizeQuoteLine(
        name: kSizeQuoteFitLineName,
        spec: '목표 ${NumberFormat('#,###').format(targetTotal)}원',
        unit: '식',
        qty: 1,
        unitPrice: adj,
        kind: kSizeQuoteKindOther,
        note: 'fit',
      ),
    ],
  );
}

int sizeQuoteSizeDistanceMm({
  required int widthMm,
  required int heightMm,
  required int otherWidthMm,
  required int otherHeightMm,
}) {
  return (widthMm - otherWidthMm).abs() + (heightMm - otherHeightMm).abs();
}

bool sizeQuoteIsSimilarSize({
  required int widthMm,
  required int heightMm,
  required int otherWidthMm,
  required int otherHeightMm,
  int toleranceMm = 500,
}) {
  if (widthMm <= 0 || heightMm <= 0) return false;
  if (otherWidthMm <= 0 || otherHeightMm <= 0) return false;
  return (widthMm - otherWidthMm).abs() <= toleranceMm &&
      (heightMm - otherHeightMm).abs() <= toleranceMm;
}

List<SizeQuoteDocument> sizeQuoteSimilarOf({
  required List<SizeQuoteDocument> all,
  required String modelId,
  required int widthMm,
  required int heightMm,
  String? excludeId,
  int toleranceMm = 500,
  int limit = 20,
}) {
  final id = modelId.trim();
  if (id.isEmpty || widthMm <= 0 || heightMm <= 0) return const [];
  final rows = all.where((e) {
    if ((excludeId ?? '').isNotEmpty && e.id == excludeId) return false;
    if ((e.modelId ?? '').trim() != id) return false;
    return sizeQuoteIsSimilarSize(
      widthMm: widthMm,
      heightMm: heightMm,
      otherWidthMm: e.widthMm,
      otherHeightMm: e.heightMm,
      toleranceMm: toleranceMm,
    );
  }).toList();
  rows.sort((a, b) {
    final da = sizeQuoteSizeDistanceMm(
      widthMm: widthMm,
      heightMm: heightMm,
      otherWidthMm: a.widthMm,
      otherHeightMm: a.heightMm,
    );
    final db = sizeQuoteSizeDistanceMm(
      widthMm: widthMm,
      heightMm: heightMm,
      otherWidthMm: b.widthMm,
      otherHeightMm: b.heightMm,
    );
    final byDist = da.compareTo(db);
    if (byDist != 0) return byDist;
    return b.ymd.compareTo(a.ymd);
  });
  if (rows.length <= limit) return rows;
  return rows.take(limit).toList();
}

bool sizeQuoteMatches(SizeQuoteDocument doc, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final digits = normalizePhoneDigits(query);
  if (digits.length >= 4 && normalizePhoneDigits(doc.phone).contains(digits)) {
    return true;
  }
  final compactDate = q.replaceAll(RegExp(r'[^0-9]'), '');
  final ymdDigits = doc.ymd.replaceAll(RegExp(r'[^0-9]'), '');
  if (compactDate.length >= 4 && ymdDigits.contains(compactDate)) {
    return true;
  }
  final blob = [
    doc.customerName,
    doc.phone,
    doc.email,
    doc.site,
    doc.address,
    doc.workName,
    doc.quoteNo,
    doc.note,
    doc.ymd,
    doc.sentYmd ?? '',
    doc.emailSentYmd ?? '',
    doc.modelName,
    doc.categoryName,
    doc.sizeLabel,
    doc.createdBy ?? '',
    '${doc.total}',
    if (doc.isSent) '발송',
    if (doc.isEmailSent) '메일',
    if (doc.hasCloudPdf) 'pdf',
    ...doc.lines.map(
      (e) =>
          '${e.name} ${e.spec} ${e.unit} ${e.note} ${sizeQuoteKindLabel(e.kind)}',
    ),
  ].join(' ').toLowerCase();
  return blob.contains(q);
}

String sizeQuoteFileStem(SizeQuoteDocument doc) {
  final raw = doc.site.trim().isNotEmpty
      ? doc.site.trim()
      : (doc.customerName.trim().isEmpty ? '고객' : doc.customerName.trim());
  final safe = raw.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  final model = doc.modelName.trim().replaceAll(
    RegExp(r'[\\/:*?"<>|\s]+'),
    '_',
  );
  final day = doc.ymd.trim().isEmpty ? '' : '_${doc.ymd.trim()}';
  final modelPart = model.isEmpty ? '' : '_$model';
  return '견적서_$safe$modelPart$day';
}

String sizeQuoteEmailSubject(SizeQuoteDocument doc) {
  final who = doc.site.trim().isNotEmpty
      ? doc.site.trim()
      : (doc.customerName.trim().isEmpty ? '고객' : doc.customerName.trim());
  return '[COAD 견적서] $who ${doc.modelName} ${doc.ymd}'.trim();
}

String sizeQuoteEmailBody(SizeQuoteDocument doc, {required String totalLabel}) {
  final name = doc.customerName.trim().isEmpty ? '고객' : doc.customerName.trim();
  return [
    '$name 고객님 견적서입니다.',
    if (doc.site.trim().isNotEmpty) '현장: ${doc.site.trim()}',
    if (doc.modelName.trim().isNotEmpty)
      '모델: ${doc.modelName.trim()}${doc.sizeLabel.isEmpty ? '' : ' · ${doc.sizeLabel}'}',
    if (doc.quoteNo.trim().isNotEmpty) '견적번호: ${doc.quoteNo.trim()}',
    '견적일: ${doc.ymd}',
    '합계: $totalLabel',
    '첨부된 견적서를 확인해 주세요.',
  ].join('\n');
}

String sizeQuoteKoreanTotalLabel(int amount) {
  final won = NumberFormat('#,###');
  if (amount <= 0) return '일금 영원정 (0원, VAT. 별도)';
  final words = koreanWonInWords(amount).replaceFirst(RegExp(r'원$'), '');
  return '일금 $words원정 (${won.format(amount)}원, VAT. 별도)';
}

String sizeQuoteSnapshotSummary(SizeQuoteDocument doc) {
  final won = NumberFormat('#,###');
  return [
    if (doc.modelName.trim().isNotEmpty) doc.modelName.trim(),
    if (doc.sizeLabel.isNotEmpty) doc.sizeLabel,
    '품목 ${doc.lines.length}건',
    if (doc.isDetailQuote) '세부견적',
    '합계 ${doc.total <= 0 ? '0' : won.format(doc.total)}원',
    if (doc.hasNego) '네고 ${doc.negoSummary}',
    if (doc.isEmailSent) '메일발송',
    if (doc.isSent) '발송완료',
  ].join(' · ');
}

String sizeQuoteEditDiffSummary(
  SizeQuoteDocument before,
  SizeQuoteDocument after,
) {
  final won = NumberFormat('#,###');
  final changes = <String>[];
  if (before.total != after.total) {
    changes.add('합계 ${won.format(before.total)}→${won.format(after.total)}원');
  }
  if (before.lines.length != after.lines.length) {
    changes.add('품목 ${before.lines.length}→${after.lines.length}건');
  }
  if (before.negoOff != after.negoOff ||
      before.negoPercent != after.negoPercent ||
      before.negoAmount != after.negoAmount) {
    if (after.hasNego) {
      changes.add('네고 ${after.negoSummary}');
    } else if (before.hasNego) {
      changes.add('네고 해제');
    }
  }
  if (before.isDetailQuote != after.isDetailQuote) {
    changes.add(after.isDetailQuote ? '세부견적' : '기본견적');
  }
  if (before.markupType != after.markupType ||
      before.markupValue != after.markupValue ||
      before.markupPercent != after.markupPercent ||
      before.markupAmount != after.markupAmount) {
    changes.add(
      after.markupSummary.isEmpty ? '표준가 그대로' : '마진 ${after.markupSummary}',
    );
  }
  if (before.customerName.trim() != after.customerName.trim()) {
    changes.add('고객명 변경');
  }
  if (before.site.trim() != after.site.trim()) {
    changes.add('현장 변경');
  }
  if (before.ymd.trim() != after.ymd.trim()) {
    changes.add('견적일 ${before.ymd}→${after.ymd}');
  }
  if ((before.sentYmd ?? '') != (after.sentYmd ?? '')) {
    changes.add(after.isSent ? '발송완료 표시' : '미발송 표시');
  }
  if ((before.emailSentYmd ?? '') != (after.emailSentYmd ?? '')) {
    changes.add(after.isEmailSent ? '메일 발송' : '메일 미발송');
  }
  if (before.note.trim() != after.note.trim()) {
    changes.add('비고 변경');
  }
  if (changes.isEmpty) {
    changes.add('내용 저장 · ${sizeQuoteSnapshotSummary(after)}');
  }
  return changes.join(' · ');
}

String _sizeQuoteShortWhen(String? iso) {
  final raw = (iso ?? '').trim();
  if (raw.isEmpty) return '';
  final dt = DateTime.tryParse(raw);
  if (dt == null) {
    return raw.length >= 16 ? raw.substring(0, 16).replaceFirst('T', ' ') : raw;
  }
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String sizeQuoteAuditLine(SizeQuoteDocument doc) {
  final createdBy = (doc.createdBy ?? '').trim();
  final updatedBy = (doc.updatedBy ?? '').trim();
  final createdAt = _sizeQuoteShortWhen(doc.createdAt);
  final updatedAt = _sizeQuoteShortWhen(doc.updatedAt);
  final created = [
    if (createdBy.isNotEmpty) '작성 $createdBy',
    if (createdAt.isNotEmpty) createdAt,
  ].join(' ');
  final edited =
      doc.wasEdited ||
      (updatedBy.isNotEmpty && updatedBy != createdBy) ||
      (updatedAt.isNotEmpty && updatedAt != createdAt);
  final updated = !edited
      ? ''
      : [
          if (updatedBy.isNotEmpty) '수정 $updatedBy',
          if (updatedAt.isNotEmpty) updatedAt,
        ].join(' ');
  final sent = (doc.sentYmd ?? '').trim();
  final email = (doc.emailSentYmd ?? '').trim();
  return [
    if (created.isNotEmpty) created,
    if (updated.isNotEmpty) updated,
    if (sent.isNotEmpty) '발송 $sent',
    if (email.isNotEmpty) '메일 $email',
    if (doc.hasCloudPdf) '클라우드 PDF',
  ].join(' · ');
}

List<SizeQuoteEditEvent> sizeQuoteAppendEditHistory({
  required List<SizeQuoteEditEvent> previous,
  required String at,
  required String by,
  required String summary,
}) {
  final next = [
    ...previous,
    SizeQuoteEditEvent(
      at: at,
      by: by.trim().isEmpty ? '미상' : by.trim(),
      summary: summary,
    ),
  ];
  if (next.length <= SizeQuoteDocument.editHistoryLimit) return next;
  return next.sublist(next.length - SizeQuoteDocument.editHistoryLimit);
}

class SizeQuoteSiteGroup {
  const SizeQuoteSiteGroup({
    required this.key,
    required this.title,
    required this.items,
  });

  final String key;
  final String title;
  final List<SizeQuoteDocument> items;
}

List<SizeQuoteSiteGroup> sizeQuoteSiteGroups(List<SizeQuoteDocument> items) {
  final map = <String, List<SizeQuoteDocument>>{};
  for (final doc in items) {
    final site = doc.site.trim();
    final key = site.isNotEmpty
        ? site.toLowerCase()
        : (doc.customerName.trim().isEmpty
              ? '(현장 없음)'
              : doc.customerName.trim().toLowerCase());
    map.putIfAbsent(key, () => []).add(doc);
  }
  final groups = map.entries.map((e) {
    final first = e.value.first;
    final title = first.site.trim().isNotEmpty
        ? first.site.trim()
        : (first.customerName.trim().isEmpty
              ? '(현장 없음)'
              : first.customerName.trim());
    return SizeQuoteSiteGroup(key: e.key, title: title, items: e.value);
  }).toList();
  groups.sort((a, b) {
    final ay = a.items.isEmpty ? '' : a.items.first.ymd;
    final by = b.items.isEmpty ? '' : b.items.first.ymd;
    return by.compareTo(ay);
  });
  return groups;
}

/// 기존 견적서를 새 초안으로 복제(발송·PDF·이력 초기화).
SizeQuoteDocument sizeQuoteReuseAsNew(
  SizeQuoteDocument src, {
  required String newId,
  required String ymd,
}) {
  return SizeQuoteDocument(
    id: newId,
    customerName: src.customerName,
    phone: src.phone,
    email: src.email,
    site: src.site,
    address: src.address,
    workName: src.workName,
    quoteNo: '',
    ymd: ymd,
    categoryId: src.categoryId,
    categoryName: src.categoryName,
    modelId: src.modelId,
    modelName: src.modelName,
    widthMm: src.widthMm,
    heightMm: src.heightMm,
    quantity: src.quantity,
    standardPrice: src.standardPrice,
    markupType: src.markupType,
    markupValue: src.markupValue,
    markupPercent: src.markupPercent,
    markupAmount: src.markupAmount,
    lines: src.lines,
    promoImageIds: src.promoImageIds,
    note: src.note,
    negoAmount: src.negoAmount,
    negoPercent: src.negoPercent,
    targetTotal: src.targetTotal,
  );
}

const _kSizeQuoteLocalPrefs = 'standard_unit_price_quotes_local_v1';

/// 서버 테이블이 없을 때 기기 로컬에 견적서를 보관한다.
class SizeQuoteStore {
  SizeQuoteStore(this._prefs);

  final SharedPreferences _prefs;

  List<SizeQuoteDocument> load() {
    final raw = _prefs.getString(_kSizeQuoteLocalPrefs);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => SizeQuoteDocument.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<SizeQuoteDocument> items) async {
    await _prefs.setString(
      _kSizeQuoteLocalPrefs,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> upsert(SizeQuoteDocument doc) async {
    final next = [doc, ...load().where((e) => e.id != doc.id)];
    next.sort((a, b) {
      final byYmd = b.ymd.compareTo(a.ymd);
      if (byYmd != 0) return byYmd;
      return (b.updatedAt ?? b.createdAt ?? '').compareTo(
        a.updatedAt ?? a.createdAt ?? '',
      );
    });
    await save(next);
  }

  Future<void> remove(String id) async {
    await save(load().where((e) => e.id != id).toList());
  }
}
