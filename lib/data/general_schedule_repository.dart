import 'dart:convert';

import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/schedule_branch.dart';
import 'package:coad_customer_calls/data/app_dependencies.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_notification.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_outsource.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_slot_logic.dart';
import 'package:coad_customer_calls/features/general_schedule/schedule_notification_history.dart';
import 'package:coad_customer_calls/models/general_schedule.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class GeneralScheduleRepository {
  GeneralScheduleRepository(
    this._deps, {
    this.branch = ScheduleBranch.headOffice,
  });

  // 다른 repository 와 동일하게 주입 유지 (향후 로깅·캐시 등).
  // ignore: unused_field
  final AppDependencies _deps;
  final ScheduleBranch branch;
  final SupabaseClient _client = Supabase.instance.client;

  String get _scheduleTable => branch.scheduleTable;
  String get _slotsTable => branch.slotsTable;

  String get _selectWithSlots {
    final modelsCol = branch.supportsModels ? 'models,' : '';
    return '''
        id,
        site,
        start,
        end_date,
        user_id,
        created_by,
        updated_by,
        door_types,
        $modelsCol
        model_name,
        outsourced,
        outsource_team,
        outsource_cost,
        slots:$_slotsTable(date, slot)
      ''';
  }

  Future<List<GeneralScheduleRecord>> _parseRecords(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return [];

    final userIds = <String>{};
    for (final row in rows) {
      for (final key in ['user_id', 'created_by', 'updated_by']) {
        final id = row[key]?.toString();
        if (id != null && id.isNotEmpty) userIds.add(id);
      }
    }

    final userMap = <String, Map<String, dynamic>>{};
    if (userIds.isNotEmpty) {
      final users = await _client
          .from('users')
          .select('id, name, role, color')
          .inFilter('id', userIds.toList());
      for (final u in users.whereType<Map>()) {
        final m = Map<String, dynamic>.from(u);
        final id = m['id']?.toString();
        if (id != null) userMap[id] = m;
      }
    }

    final parsed = <GeneralScheduleRecord>[];
    for (final row in rows) {
      _normalizeModelsField(row);
      final assigneeId =
          row['created_by']?.toString() ?? row['user_id']?.toString();
      if (assigneeId != null && userMap[assigneeId] != null) {
        row['user'] = userMap[assigneeId];
      }

      final slots = row['slots'];
      final perDate = <String, int>{};
      if (slots is List) {
        for (final s in slots) {
          if (s is! Map) continue;
          final d = s['date']?.toString();
          if (d != null) perDate[d] = (perDate[d] ?? 0) + 1;
        }
      }
      final teamCount = perDate.values.isEmpty
          ? 1
          : perDate.values.reduce((a, b) => a > b ? a : b);

      parsed.add(GeneralScheduleRecord.fromJson(row, teamCount: teamCount));
    }
    return parsed;
  }

  /// [endDateFromYmd] — 종료일이 이 날짜 이후인 일정만 (과거 이력 제한).
  /// 미래 일정은 빈 칸 탐색 정확성을 위해 항상 전부 포함해야 하므로 상한은 두지 않음.
  Future<List<GeneralScheduleRecord>> fetchAll({String? endDateFromYmd}) async {
    // 서버는 한 번에 1000건까지만 준다 — 잘리면 찬 칸이 빈 칸으로 보인다.
    const page = 1000;
    final rows = <Map<String, dynamic>>[];
    while (true) {
      var query = _client.from(_scheduleTable).select(_selectWithSlots);
      if (endDateFromYmd != null) {
        query = query.gte('end_date', endDateFromYmd);
      }
      final res = await query
          .order('id')
          .range(rows.length, rows.length + page - 1);
      rows.addAll(res.map((e) => Map<String, dynamic>.from(e)));
      if (res.length < page) break;
    }
    return _parseRecords(rows);
  }

  Future<GeneralScheduleRecord> fetchById(String scheduleId) async {
    final row = await _client
        .from(_scheduleTable)
        .select(_selectWithSlots)
        .eq('id', scheduleId)
        .single();
    final parsed = await _parseRecords([Map<String, dynamic>.from(row)]);
    if (parsed.isEmpty) {
      throw ApiException('일정을 불러오지 못했습니다.');
    }
    return parsed.first;
  }

  Future<List<DoorTypeOption>> fetchDoorTypes() async {
    final res = await _client
        .from('door_types')
        .select('code, name, color')
        .order('code');
    return res
        .whereType<Map>()
        .map((e) => DoorTypeOption.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<DoorModelOption>> fetchDoorModels({String? doorTypeCode}) async {
    var query = _client
        .from('door_models')
        .select('id, name, door_type, color');
    if (doorTypeCode != null && doorTypeCode.isNotEmpty) {
      query = query.eq('door_type', doorTypeCode);
    }
    final res = await query.order('door_type').order('name');
    return res
        .whereType<Map>()
        .map((e) => DoorModelOption.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<GeneralScheduleRecord> create({
    required String site,
    required String startYmd,
    required String endYmd,
    required String userId,
    required Map<String, int> slotMap,
    List<String> doorTypes = const [],
    String? modelName,
    List<ScheduleModelEntry> models = const [],
    Map<String, List<int>>? extraTeamSlots,
    bool outsourced = false,
    String outsourceTeam = '',
    int? outsourceCost,
  }) async {
    final body = <String, dynamic>{
      ...outsourceColumns(
        outsourced: outsourced,
        team: outsourceTeam,
        cost: outsourceCost,
      ),
      'site': site,
      'start': startYmd,
      'end_date': endYmd,
      'user_id': userId,
      'created_by': userId,
      'updated_by': userId,
      'door_types': doorTypes,
      'model_name': modelName,
    };
    if (branch.supportsModels) {
      body['models'] = models.map((e) => e.toJson()).toList();
    }

    final insertRes = await _client
        .from(_scheduleTable)
        .insert(body)
        .select()
        .single();

    final scheduleId = insertRes['id'].toString();
    // 외주 일정은 팀 칸을 차지하지 않는다 (slot 행 없음)
    final slotRows = outsourced
        ? const <({String date, int slot})>[]
        : scheduleSlotRows(slotMap, extraTeamSlots);
    if (!outsourced) {
      try {
        await _insertSlots(scheduleId, slotRows);
      } catch (_) {
        // 칸 없는 일정은 달력에 안 보인다 — 남기지 않고 지운 뒤 알린다.
        try {
          await delete(scheduleId);
        } catch (e) {
          debugPrint('[schedule create] 칸 저장 실패 후 정리 실패: $e');
        }
        rethrow;
      }
    }

    try {
      return await fetchById(scheduleId);
    } catch (e) {
      // 이미 저장됐다 — 다시 읽기만 실패했을 때 오류로 알리면 두 번 등록하게 된다.
      debugPrint('[schedule create] 저장 후 다시 읽기 실패: $e');
      final row = Map<String, dynamic>.from(insertRes);
      _normalizeModelsField(row);
      row['slots'] = [
        for (final s in slotRows) {'date': s.date, 'slot': s.slot},
      ];
      return GeneralScheduleRecord.fromJson(
        row,
        teamCount: extraTeamSlots == null
            ? 1
            : extraTeamSlots.values.fold<int>(
                1,
                (max, slots) => slots.length > max ? slots.length : max,
              ),
      );
    }
  }

  Future<void> update({
    required String id,
    required String site,
    required String startYmd,
    required String endYmd,
    required String userId,
    required Map<String, int> slotMap,
    List<String> doorTypes = const [],
    String? modelName,
    List<ScheduleModelEntry> models = const [],
    Map<String, List<int>>? extraTeamSlots,
    bool outsourced = false,
    String outsourceTeam = '',
    int? outsourceCost,
  }) async {
    final body = <String, dynamic>{
      ...outsourceColumns(
        outsourced: outsourced,
        team: outsourceTeam,
        cost: outsourceCost,
      ),
      'site': site,
      'start': startYmd,
      'end_date': endYmd,
      'updated_by': userId,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'door_types': doorTypes,
      'model_name': modelName,
    };
    if (branch.supportsModels) {
      body['models'] = models.map((e) => e.toJson()).toList();
    }

    await _client.from(_scheduleTable).update(body).eq('id', id);

    // 새 칸을 먼저 넣고 안 쓰는 칸만 지운다 — 중간에 끊겨도 달력에서 사라지지 않는다.
    final next = outsourced
        ? const <({String date, int slot})>[]
        : scheduleSlotRows(slotMap, extraTeamSlots);
    if (!outsourced && next.isEmpty) {
      throw ApiException('배치할 slot이 없습니다.');
    }
    final current = [
      for (final row
          in await _client
              .from(_slotsTable)
              .select('date, slot')
              .eq('schedule_id', id))
        (date: row['date'].toString(), slot: (row['slot'] as num).toInt()),
    ];
    final change = diffScheduleSlotRows(current: current, next: next);
    if (change.add.isNotEmpty) await _insertSlots(id, change.add);
    await Future.wait([
      for (final entry in change.removeByDate.entries)
        _client
            .from(_slotsTable)
            .delete()
            .eq('schedule_id', id)
            .eq('date', entry.key)
            .inFilter('slot', entry.value),
    ]);
  }

  Future<void> delete(String id) async {
    await _client.from(_scheduleTable).delete().eq('id', id);
  }

  /// 이 지사 일정 알림 내역 — 최근 순 (Edge Function 이 `schedule_notification_log` 에 기록).
  Future<List<ScheduleNotificationLogEntry>> fetchNotificationLog({
    int limit = 150,
  }) async {
    final rows = await _client
        .from('schedule_notification_log')
        .select(
          'id, action, site, title, body, actor_name, start_date, end_date, changes, created_at',
        )
        .eq('branch', branch.notificationLogBranch)
        .order('created_at', ascending: false)
        .limit(limit);
    return rows
        .map(ScheduleNotificationLogEntry.fromJson)
        .toList(growable: false);
  }

  /// enrich 실패 시 [base]만으로 FCM 전송 (접수 등록과 동일하게 await 호출).
  Future<void> dispatchGeneralScheduleNotification({
    required String action,
    required Map<String, dynamic> base,
    required GeneralScheduleRecord record,
    required String actorName,
  }) async {
    final fn = branch.notifyFunctionName;
    if (fn == null) return;

    // 알림 내역에서 일정과 이어 볼 수 있게 id 를 함께 보낸다.
    base = {'schedule_id': record.id, ...base};
    Map<String, dynamic> payload;
    try {
      payload = await enrichScheduleNotificationData(
        base: base,
        record: record,
        actorName: actorName,
      );
    } catch (e) {
      debugPrint('[dispatchGeneralScheduleNotification] enrich failed: $e');
      payload = base;
    }
    await notifyGeneralSchedulePush(action: action, scheduleData: payload);
  }

  /// 본사영업·관리자 FCM 알림 (`notify-new-call` / `notify-issuance-request`와 동일 패턴).
  Future<void> notifyGeneralSchedulePush({
    required String action,
    required Map<String, dynamic> scheduleData,
  }) async {
    final fn = branch.notifyFunctionName;
    if (fn == null) return;
    try {
      final res = await _client.functions.invoke(
        fn,
        body: {'action': action, 'scheduleData': scheduleData},
      );
      debugPrint('[$fn] status=${res.status} data=${res.data}');
      if (res.status >= 400) {
        debugPrint('[$fn] push invoke returned error status=${res.status}');
      }
    } catch (e, st) {
      debugPrint('[$fn] invoke failed: $e');
      debugPrint('$st');
    }
  }

  /// 알림 본문 강화 실패 시에도 기본 payload로 FCM은 보냄.
  Future<Map<String, dynamic>> enrichScheduleNotificationData({
    required Map<String, dynamic> base,
    required GeneralScheduleRecord record,
    required String actorName,
  }) async {
    try {
      // 월 잔여·가장 빠른 빈 칸 모두 오늘 이후 기준 — 지난 일정은 불필요.
      final all = await fetchAll(endDateFromYmd: todayYmdSeoul());
      final grid = buildGeneralScheduleGrid(all);
      final alarm = buildGeneralScheduleAlarmContext(
        grid: grid,
        record: record,
        actorName: actorName,
        todayYmd: todayYmdSeoul(),
        allowedGroupNames: branch.allowedGroupNames,
      );
      return mergeGeneralScheduleTelegramPayload(base: base, alarm: alarm);
    } catch (e) {
      debugPrint('[enrichScheduleNotificationData] failed, using base: $e');
      return base;
    }
  }

  Future<void> _insertSlots(
    String scheduleId,
    List<({String date, int slot})> slotRows,
  ) async {
    if (slotRows.isEmpty) {
      throw ApiException('배치할 slot이 없습니다.');
    }
    await _client.from(_slotsTable).insert([
      for (final s in slotRows)
        {'schedule_id': scheduleId, 'date': s.date, 'slot': s.slot},
    ]);
  }

  void _normalizeModelsField(Map<String, dynamic> row) {
    final raw = row['models'];
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        row['models'] = jsonDecode(raw);
      } catch (_) {
        row['models'] = [];
      }
    }
  }
}
