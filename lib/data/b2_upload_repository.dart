import 'dart:convert';
import 'dart:io';
import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/attachment_utils.dart';
import 'package:coad_customer_calls/data/app_dependencies.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';

/// 사진·첨부 올리기. 인트라넷 서버(`/api/storage/media/presign`)가 내준 잠깐 쓰는 주소로
/// 저장소(Cloudflare R2, 서버 설정 전에는 B2)에 바로 PUT 한다.
/// 저장소 비밀 키는 앱에 넣지 않는다. (클래스 이름은 호출하는 곳이 많아 그대로 둔다)
class B2UploadRepository {
  B2UploadRepository(this._deps, {String Function()? userId})
    : _userId = userId ?? (() => '');

  final AppDependencies _deps;
  final String Function() _userId;

  /// 이미지인 경우 압축을 수행하고 임시 파일 경로를 반환합니다.
  Future<File> _compressIfNeeded(String originalPath) async {
    if (classifyAttachmentUrl(originalPath) != AttachmentKind.image) {
      return File(originalPath);
    }

    try {
      final tempDir = await getTemporaryDirectory();
      final targetPath = p.join(
        tempDir.path,
        'compressed_${DateFormat('HHmmss').format(DateTime.now())}_${p.basename(originalPath)}',
      );

      final result = await FlutterImageCompress.compressAndGetFile(
        originalPath,
        targetPath,
        quality: 80,
        minWidth: 1920,
        minHeight: 1080,
      );

      if (result == null) return File(originalPath);
      return File(result.path);
    } catch (e) {
      // 압축 실패 시 원본 반환 (안전 장치)
      return File(originalPath);
    }
  }

  /// 업로드 후 공개 [url] 반환.
  Future<String> uploadSalesCallFile({
    required String filePath,
    required String siteName,
    String? customerPhone,
  }) async {
    final now = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(now);
    final fileName = p.basename(filePath);
    final timestamp = now.millisecondsSinceEpoch;

    // 고객 연락처에서 숫자만 추출하여 폴더명으로 사용 (없으면 'unknown')
    final phoneFolder =
        customerPhone?.replaceAll(RegExp(r'[^0-9]'), '') ?? 'unknown';
    final safePhone = phoneFolder.isEmpty ? 'unknown' : phoneFolder;

    // 경로 규칙: sales_calls/연락처/날짜_타임스탬프_파일명
    final objectPath =
        'sales_calls/$safePhone/${dateStr}_${timestamp}_$fileName';
    return _putPublicObject(filePath: filePath, objectPath: objectPath);
  }

  /// 명함 이미지 업로드. 경로: business_cards/작성자/날짜_타임스탬프_파일명
  Future<String> uploadBusinessCardFile({
    required String filePath,
    required String userId,
  }) async {
    final now = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(now);
    final fileName = p.basename(filePath);
    final timestamp = now.millisecondsSinceEpoch;
    final safeUser = userId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final folder = safeUser.isEmpty ? 'unknown' : safeUser;
    final objectPath =
        'business_cards/$folder/${dateStr}_${timestamp}_$fileName';
    return _putPublicObject(filePath: filePath, objectPath: objectPath);
  }

  /// 사업자등록증 보관함 사진·PDF. 경로: business_licenses/사용자/날짜_타임스탬프_파일명
  Future<String> uploadBusinessLicenseFile({
    required String filePath,
    required String userId,
  }) async {
    final now = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(now);
    final fileName = p.basename(filePath);
    final timestamp = now.millisecondsSinceEpoch;
    final safeUser = userId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final folder = safeUser.isEmpty ? 'unknown' : safeUser;
    final objectPath =
        'business_licenses/$folder/${dateStr}_${timestamp}_$fileName';
    return _putPublicObject(filePath: filePath, objectPath: objectPath);
  }

  /// A/S 접수 첨부. 경로: as_calls/연락처/날짜_타임스탬프_파일명
  Future<String> uploadSupportCallFile({
    required String filePath,
    String? customerPhone,
  }) async {
    final now = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(now);
    final fileName = p.basename(filePath);
    final timestamp = now.millisecondsSinceEpoch;
    final phoneFolder =
        customerPhone?.replaceAll(RegExp(r'[^0-9]'), '') ?? 'unknown';
    final safePhone = phoneFolder.isEmpty ? 'unknown' : phoneFolder;
    final objectPath = 'as_calls/$safePhone/${dateStr}_${timestamp}_$fileName';
    return _putPublicObject(filePath: filePath, objectPath: objectPath);
  }

  /// A/S 단가표 사진. 경로: as_unit_prices/품목ID/날짜_타임스탬프_파일명
  Future<String> uploadAsUnitPriceFile({
    required String filePath,
    required String itemId,
  }) async {
    final now = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(now);
    final fileName = p.basename(filePath);
    final timestamp = now.millisecondsSinceEpoch;
    final safeId = itemId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final folder = safeId.isEmpty ? 'unknown' : safeId;
    final objectPath =
        'as_unit_prices/$folder/${dateStr}_${timestamp}_$fileName';
    return _putPublicObject(filePath: filePath, objectPath: objectPath);
  }

  /// 자동문의고수 첨부. 경로: gosu_sales_calls/연락처/날짜_타임스탬프_파일명
  Future<String> uploadGosuCallFile({
    required String filePath,
    String? customerPhone,
  }) async {
    final now = DateTime.now();
    final dateStr = DateFormat('yyyyMMdd').format(now);
    final fileName = p.basename(filePath);
    final timestamp = now.millisecondsSinceEpoch;
    final phoneFolder =
        customerPhone?.replaceAll(RegExp(r'[^0-9]'), '') ?? 'unknown';
    final safePhone = phoneFolder.isEmpty ? 'unknown' : phoneFolder;
    final objectPath =
        'gosu_sales_calls/$safePhone/${dateStr}_${timestamp}_$fileName';
    return _putPublicObject(filePath: filePath, objectPath: objectPath);
  }

  Future<String> _putPublicObject({
    required String filePath,
    required String objectPath,
  }) async {
    if (!isAllowedPickerPath(filePath, mimeType: lookupMimeType(filePath))) {
      throw ApiException('지원하지 않는 형식입니다. 이미지 또는 PDF만 업로드할 수 있습니다.');
    }
    final userId = _userId().trim();
    if (userId.isEmpty) throw ApiException('로그인 후 다시 시도해 주세요.');

    final fileToUpload = await _compressIfNeeded(filePath);
    final isCompressed = fileToUpload.path != filePath;
    if (!await fileToUpload.exists()) {
      throw ApiException('업로드할 파일을 찾을 수 없습니다.');
    }

    try {
      final contentType =
          lookupMimeType(filePath) ?? 'application/octet-stream';
      final presign = await http
          .post(
            Uri.parse('${_deps.coadHomeBaseUrl}/api/storage/media/presign'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'x-user-id': Uri.encodeComponent(userId),
            },
            body: jsonEncode({'key': objectPath, 'contentType': contentType}),
          )
          .timeout(const Duration(seconds: 30));
      Map<String, dynamic> j = const {};
      try {
        j = Map<String, dynamic>.from(
          jsonDecode(utf8.decode(presign.bodyBytes)) as Map,
        );
      } catch (_) {}
      final uploadUrl = '${j['uploadUrl'] ?? ''}';
      final publicUrl = '${j['publicUrl'] ?? ''}';
      if (presign.statusCode != 200 || uploadUrl.isEmpty || publicUrl.isEmpty) {
        throw ApiException(
          '${j['error'] ?? '올릴 주소를 받지 못했습니다 (${presign.statusCode})'}',
        );
      }
      final put = await http
          .put(
            Uri.parse(uploadUrl),
            headers: {'Content-Type': contentType},
            body: await fileToUpload.readAsBytes(),
          )
          .timeout(const Duration(minutes: 5));
      if (put.statusCode < 200 || put.statusCode >= 300) {
        throw ApiException('저장소에 올리지 못했습니다 (${put.statusCode})');
      }
      return publicUrl;
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('파일을 올리지 못했습니다: $e');
    } finally {
      if (isCompressed && await fileToUpload.exists()) {
        await fileToUpload.delete();
      }
    }
  }
}
