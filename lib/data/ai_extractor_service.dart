import 'dart:async';
import 'dart:convert';

import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/business_card_image.dart';
import 'package:coad_customer_calls/data/business_card_ocr.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

export 'business_card_ocr.dart' show BusinessCardResult, parseBusinessCardText;

class AiExtractorService {
  /// 명함 인식 API(COAD_home `/api/business-card-ocr`) 기본 주소.
  final String Function() cardOcrBaseUrl;

  AiExtractorService({required this.cardOcrBaseUrl});

  /// 명함 인식: COAD_home 서버(`/api/business-card-ocr`)가 Claude로 읽는다.
  /// API 키는 서버(Netlify 환경 변수)에만 있고 앱에는 없다.
  Future<BusinessCardResult> extractBusinessCard(
    Uint8List imageBytes, {
    String? filePath,
  }) async {
    final upload = await compute(resizeCardImageForOcr, imageBytes);
    debugPrint('명함 인식: Claude (${imageBytes.length} → ${upload.length} bytes)');

    final base = cardOcrBaseUrl().trim().replaceAll(RegExp(r'/+$'), '');
    final http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('$base/api/business-card-ocr'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'image': base64Encode(upload),
              'mime': 'image/jpeg',
            }),
          )
          .timeout(const Duration(seconds: 70));
    } on TimeoutException {
      throw ApiException('명함 인식 응답이 늦습니다. 잠시 후 다시 시도해 주세요.');
    } catch (e) {
      debugPrint('명함 인식 요청 실패: $e');
      throw ApiException('네트워크 연결을 확인한 뒤 다시 시도해 주세요.');
    }

    Map<String, dynamic> data = const {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (_) {}

    final card = data['card'];
    if (res.statusCode < 200 || res.statusCode >= 300 || data['success'] != true || card is! Map) {
      final msg = data['error']?.toString().trim() ?? '';
      if (msg.isNotEmpty) throw ApiException(msg, statusCode: res.statusCode);
      if (res.statusCode == 404) {
        throw ApiException('명함 인식 서버가 아직 준비되지 않았습니다.', statusCode: 404);
      }
      throw ApiException('명함 인식에 실패했습니다. 다시 촬영해 주세요.', statusCode: res.statusCode);
    }

    final result = BusinessCardResult.fromClaudeCard(Map<String, dynamic>.from(card));
    if (!result.hasAnyField) {
      throw ApiException('명함에서 글자를 읽지 못했습니다. 밝은 곳에서 정면으로 다시 촬영해 주세요.');
    }
    return result;
  }
}
