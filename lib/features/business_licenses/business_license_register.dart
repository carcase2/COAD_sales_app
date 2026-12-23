import 'dart:io';

import 'package:coad_customer_calls/data/business_license_repository.dart';
import 'package:coad_customer_calls/features/contract/contract_request_model.dart';
import 'package:coad_customer_calls/features/contract/contract_request_repository.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// 사업자등록증 보관함에 넣은 결과
class LicenseSaveResult {
  const LicenseSaveResult(this.license, {required this.created});
  final BusinessLicense license;

  /// false 면 같은 사업자번호가 이미 있어 새로 만들지 않았다
  final bool created;
}

/// 파일을 Claude 로 읽고(인트라넷 `/api/contract-requests/recognize`), 사진을 올린 뒤 보관함에 저장한다.
/// 이미 읽은 결과가 있으면 [recognized] 로 넘겨 다시 읽지 않는다.
/// 같은 사업자번호가 이미 있으면 새로 만들지 않고 그것을 돌려준다.
Future<LicenseSaveResult> registerBusinessLicense(
  WidgetRef ref, {
  required AppUser user,
  required File file,
  required String contentType,
  required String source,
  RecognizedDocument? recognized,
  String memo = '',
}) async {
  final repo = ref.read(businessLicenseRepositoryProvider);
  // 저장 도중 화면을 닫으면 ref 를 쓸 수 없으므로 미리 잡아 둔다.
  final uploader = ref.read(b2UploadRepositoryProvider);
  final doc =
      recognized ??
      await ref
          .read(contractRequestRepositoryProvider)
          .recognize(user.id, 'business_license', file, contentType);
  if (doc.companyName.isEmpty && licenseBizNoDigits(doc.bizNo).isEmpty) {
    throw Exception('사업자등록증에서 상호·사업자번호를 읽지 못했습니다. 사진을 다시 찍어 주세요.');
  }
  final existing = await repo.findByBizNo(doc.bizNo);
  if (existing != null) return LicenseSaveResult(existing, created: false);

  var imageUrl = '';
  try {
    imageUrl = await uploader.uploadBusinessLicenseFile(
      filePath: file.path,
      userId: user.id,
    );
  } catch (_) {
    // 사진을 못 올려도 읽은 내용은 남긴다
  }
  final BusinessLicense created;
  try {
    created = await repo.create(
      user: user,
      draft: BusinessLicense(
        companyName: doc.companyName,
        bizNo: doc.bizNo,
        representative: doc.representative,
        address: doc.address,
        memo: memo,
        imageUrl: imageUrl,
        contentType: imageUrl.isEmpty ? '' : contentType,
        source: source,
      ),
    );
  } on PostgrestException catch (e) {
    // 그사이 다른 사람이 같은 사업자번호를 저장했다 (유일 인덱스)
    final again = e.code == '23505' ? await repo.findByBizNo(doc.bizNo) : null;
    if (again == null) rethrow;
    return LicenseSaveResult(again, created: false);
  }
  return LicenseSaveResult(created, created: true);
}

/// 파일 없이 사업자번호(와 아는 만큼의 상호·대표자)만으로 보관함에 넣는다.
/// 국세청 휴·폐업 조회는 저장 직후 서버(DB 트리거)가 한다.
/// 같은 사업자번호가 이미 있으면 새로 만들지 않고 그것을 돌려준다.
Future<LicenseSaveResult> registerBusinessLicenseByBizNo(
  WidgetRef ref, {
  required AppUser user,
  required String bizNo,
  String companyName = '',
  String representative = '',
}) async {
  final digits = licenseBizNoDigits(bizNo);
  if (digits.length != 10) throw Exception('사업자번호 10자리를 넣어 주세요.');
  if (!isValidLicenseBizNo(digits)) {
    throw Exception('사업자번호가 올바르지 않습니다. 다시 확인해 주세요.');
  }
  final repo = ref.read(businessLicenseRepositoryProvider);
  final existing = await repo.findByBizNo(digits);
  if (existing != null) return LicenseSaveResult(existing, created: false);
  try {
    final created = await repo.create(
      user: user,
      draft: BusinessLicense(
        companyName: companyName.trim(),
        bizNo: digits,
        representative: representative.trim(),
        source: 'manual',
      ),
    );
    return LicenseSaveResult(created, created: true);
  } on PostgrestException catch (e) {
    final again = e.code == '23505' ? await repo.findByBizNo(digits) : null;
    if (again == null) rethrow;
    return LicenseSaveResult(again, created: false);
  }
}

/// 보관함에 저장된 사업자등록증 사진·PDF 를 임시 파일로 받는다 (계약서 첨부로 다시 올리기 위해).
Future<File> downloadLicenseFile(BusinessLicense l) async {
  final res = await http
      .get(Uri.parse(l.imageUrl))
      .timeout(const Duration(seconds: 60));
  if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
    throw Exception('사진을 받지 못했습니다 (${res.statusCode})');
  }
  var name = Uri.parse(l.imageUrl).pathSegments.lastOrNull ?? '';
  try {
    name = Uri.decodeComponent(name);
  } catch (_) {}
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|%]'), '_');
  if (name.isEmpty) name = l.isPdf ? 'license.pdf' : 'license.jpg';
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$name');
  await f.writeAsBytes(res.bodyBytes);
  return f;
}
