import 'dart:convert';

import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/models/work_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 알림 탭으로 이미 열린 업무 목록을 다시 읽게 한다.
final workTasksRefreshProvider = StateProvider<int>((ref) => 0);

/// 이미 열린 업무 화면에서 알림을 누르면 이 업무 상세를 연다. 열고 나면 null.
final workTaskOpenProvider = StateProvider<String?>((ref) => null);

class WorkTaskRepository {
  WorkTaskRepository(this._client);

  final SupabaseClient _client;

  Future<WorkTaskBoard> load(String userId) {
    return _call(userId, const {'action': 'list'});
  }

  Future<WorkTaskBoard> create({
    required String userId,
    required String title,
    required List<String> assigneeEmails,
    String detail = '',
    String? dueDate,
    String? priorityId,

    /// 비우면 서버가 만든 사람으로 넣는다.
    String? requester,
  }) {
    return _call(userId, {
      'action': 'create',
      'title': title,
      'detail': detail,
      'assigneeEmails': assigneeEmails,
      // 서버를 새로 올리기 전에도 첫 담당은 들어가게.
      'assigneeEmail': assigneeEmails.isEmpty ? '' : assigneeEmails.first,
      'dueDate': dueDate,
      'priorityId': priorityId,
      if (requester != null && requester.trim().isNotEmpty)
        'requester': requester.trim(),
    });
  }

  Future<WorkTaskBoard> setStatus({
    required String userId,
    required String taskId,
    required String action,
  }) {
    return _call(userId, {'action': action, 'taskId': taskId});
  }

  /// 바뀐 항목만 보낸다 — null 인 칸은 그대로 둔다. [dueDate] '' 이면 마감일을 지운다.
  Future<WorkTaskBoard> update({
    required String userId,
    required String taskId,
    String? title,
    String? detail,
    String? dueDate,
    String? priorityId,
    List<String>? assigneeEmails,
    String? requester,
  }) {
    return _call(userId, {
      'action': 'update',
      'taskId': taskId,
      'title': ?title,
      'detail': ?detail,
      'dueDate': ?dueDate,
      'priorityId': ?priorityId,
      'assigneeEmails': ?assigneeEmails,
      'assigneeEmail': ?assigneeEmails?.firstOrNull,
      'requester': ?requester,
    });
  }

  /// 「실행 취소」 — 상태·시작일·완료일을 바꾸기 전 값으로. 알림은 보내지 않는다.
  Future<WorkTaskBoard> restore({
    required String userId,
    required WorkTaskUndo undo,
  }) {
    return _call(userId, {
      'action': 'restore',
      'taskId': undo.taskId,
      'status': undo.status,
      'startDate': undo.startDate,
      'completedDate': undo.completedDate,
    });
  }

  Future<List<WorkComment>> comments({
    required String userId,
    required String taskId,
  }) async {
    final data = await _invoke(userId, {
      'action': 'comments',
      'taskId': taskId,
    });
    return _comments(data);
  }

  Future<List<WorkComment>> addComment({
    required String userId,
    required String taskId,
    required String content,
  }) async {
    final data = await _invoke(userId, {
      'action': 'addComment',
      'taskId': taskId,
      'content': content,
    });
    return _comments(data);
  }

  List<WorkComment> _comments(Map<String, dynamic> data) {
    final raw = data['comments'];
    if (raw is! List) return const [];
    return [
      for (final row in raw)
        if (row is Map) WorkComment.fromJson(Map<String, dynamic>.from(row)),
    ];
  }

  Future<WorkTaskBoard> _call(String userId, Map<String, dynamic> body) async {
    return WorkTaskBoard.fromJson(await _invoke(userId, body));
  }

  Future<Map<String, dynamic>> _invoke(
    String userId,
    Map<String, dynamic> body,
  ) async {
    // 이 표시가 없으면(예전 앱) 서버가 결정대기를 「보류」로 바꿔 보낸다.
    final payload = {'userId': userId, 'waitingStatus': true, ...body};
    try {
      final res = await _client.functions.invoke('work-tasks', body: payload);
      final data = _asMap(res.data);
      if (data['ok'] == false) {
        throw ApiException(
          (data['error'] ?? '업무를 처리하지 못했습니다.').toString(),
          statusCode: res.status,
        );
      }
      if (res.status >= 400) {
        throw ApiException('업무를 처리하지 못했습니다.', statusCode: res.status);
      }
      return data;
    } on ApiException {
      rethrow;
    } on FunctionException catch (e) {
      throw ApiException(_functionMessage(e), statusCode: e.status);
    } catch (_) {
      throw ApiException('업무를 처리하지 못했습니다.');
    }
  }

  Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.trim().isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    throw ApiException('업무 응답을 읽지 못했습니다.');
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
      return details;
    }
    if (error.status == 403) return '업무관리를 볼 수 있는 계정이 아닙니다.';
    return '업무를 처리하지 못했습니다.';
  }
}
