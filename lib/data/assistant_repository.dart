import 'dart:convert';

import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/features/assistant/assistant_intent.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Claude 가 고른 조회와, 도구 대신 돌려준 안내 문장.
class AssistantPlan {
  const AssistantPlan({this.intent, this.reply = '', this.fromAi = true});

  final AssistantIntent? intent;
  final String reply;

  /// false 면 AI 가 아니라 앱 안 규칙이 고른 것.
  final bool fromAi;
}

/// Edge Function `ai-assistant` 호출. AI 키는 함수 쪽 비밀값에만 있다.
class AssistantRepository {
  AssistantRepository({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<AssistantPlan> plan({
    required String userId,
    required String query,
  }) async {
    try {
      final res = await _client.functions
          .invoke('ai-assistant', body: {'userId': userId, 'query': query})
          .timeout(const Duration(seconds: 25));
      final data = _asMap(res.data);
      if (data['ok'] != true) {
        throw ApiException(
          (data['error'] ?? 'AI 응답을 받지 못했습니다.').toString(),
          statusCode: res.status,
        );
      }
      return AssistantPlan(
        intent: AssistantIntent.fromToolCall(
          data['tool']?.toString(),
          data['input'],
        ),
        reply: (data['reply'] ?? '').toString().trim(),
      );
    } on ApiException {
      rethrow;
    } on FunctionException catch (e) {
      throw ApiException(_functionMessage(e), statusCode: e.status);
    } catch (_) {
      throw ApiException('AI 응답을 받지 못했습니다.');
    }
  }

  Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.trim().isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return const {};
  }

  String _functionMessage(FunctionException error) {
    final details = error.details;
    if (details is Map && details['error'] != null) {
      return details['error'].toString();
    }
    if (details is String && details.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(details);
        if (decoded is Map && decoded['error'] != null) {
          return decoded['error'].toString();
        }
      } catch (_) {}
    }
    return 'AI 응답을 받지 못했습니다.';
  }
}
