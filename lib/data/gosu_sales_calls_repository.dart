import 'package:coad_customer_calls/core/constants/gosu_appsheet.dart';
import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum GosuListMode {
  todayReception,
  todayUpdated,
  awaitingFollowUp,
  activeFollowUp,
  closed,
  scheduled,
  dateRange,
  updatedRange,
  followRange,
  all,
}

class GosuHomeCounts {
  const GosuHomeCounts({
    required this.periodReception,
    required this.periodUpdated,
    required this.awaitingFollowUp,
    required this.activeFollowUp,
    required this.periodFollow,
    required this.closedCount,
    required this.scheduled,
  });

  final int periodReception;
  final int periodUpdated;
  final int awaitingFollowUp;
  final int activeFollowUp;
  final int periodFollow;
  final int closedCount;
  final int scheduled;

  int get allCount => awaitingFollowUp + closedCount;

  static const empty = GosuHomeCounts(
    periodReception: 0,
    periodUpdated: 0,
    awaitingFollowUp: 0,
    activeFollowUp: 0,
    periodFollow: 0,
    closedCount: 0,
    scheduled: 0,
  );
}

class GosuListPage {
  const GosuListPage({required this.items, required this.hasMore});

  final List<GosuSalesCall> items;
  final bool hasMore;
}

class GosuSalesCallsRepository {
  GosuSalesCallsRepository();

  final SupabaseClient _client = Supabase.instance.client;

  static const int listPageSize = 50;
  static const String _listSelect = '''
        id, call_date, call_time, customer_name, customer_phone, inquiry_content,
        status_id, assigned_to, created_by, created_at, updated_at,
        region_sido, region_name, region_label, region_manager, region_branch_type,
        product_category_name, inquiry_method_name, inquiry_kind, status_name,
        follow_up, follow_up_content, call_stage, next_scheduled_date, source
      ''';

  PostgrestFilterBuilder<T> _applyOpenFilter<T>(PostgrestFilterBuilder<T> q) {
    return q.or('follow_up.is.null,follow_up.neq.$kGosuProgressClosed');
  }

  /// 미종료 건. 팔로업중 = 종료 전 전체, 기존진행중 = 1차 이후.
  /// 서버는 한 번에 1000건까지만 돌려준다 — 그 이상은 나눠 받아야 조용히 잘리지 않는다.
  Future<List<GosuSalesCall>> _fetchOpenCalls({int limit = 4000}) async {
    const page = 1000;
    final out = <GosuSalesCall>[];
    while (out.length < limit) {
      final res = await _client
          .from('gosu_sales_calls')
          .select(_listSelect)
          .or('follow_up.is.null,follow_up.neq.$kGosuProgressClosed')
          .order('created_at', ascending: false)
          .order('id')
          .range(out.length, out.length + page - 1);
      out.addAll(
        res.whereType<Map>().map(
          (e) => GosuSalesCall.fromJson(Map<String, dynamic>.from(e)),
        ),
      );
      if (res.length < page) break;
    }
    return out;
  }

  PostgrestFilterBuilder<int> _countQuery() =>
      _client.from('gosu_sales_calls').count(CountOption.exact);

  Future<GosuHomeCounts> fetchHomeCounts({
    required String fromYmd,
    required String toYmdInclusive,
  }) async {
    try {
      final startIso = '${fromYmd}T00:00:00+09:00';
      final endExclusiveIso =
          '${addDaysToYmd(toYmdInclusive, 1)}T00:00:00+09:00';

      final openFuture = _fetchOpenCalls();
      final results = await Future.wait<Object>([
        _countQuery()
            .gte('call_date', fromYmd)
            .lte('call_date', toYmdInclusive),
        _countQuery()
            .gte('updated_at', startIso)
            .lt('updated_at', endExclusiveIso),
        _countQuery().eq('follow_up', kGosuProgressClosed),
        openFuture,
      ]);
      final reception = results[0] as int;
      final updated = results[1] as int;
      final closed = results[2] as int;
      final open = await openFuture;
      return GosuHomeCounts(
        periodReception: reception,
        periodUpdated: updated,
        awaitingFollowUp: open.where(isGosuFollowUpOpen).length,
        activeFollowUp: open.where(isGosuActiveFollowUp).length,
        periodFollow: open
            .where(
              (r) => isGosuFollowDueInRange(
                r,
                fromYmd: fromYmd,
                toYmdInclusive: toYmdInclusive,
              ),
            )
            .length,
        closedCount: closed,
        scheduled: open.where(isGosuCalendarScheduled).length,
      );
    } catch (e) {
      throw ApiException('자동문의고수 현황을 불러오지 못했습니다. $e');
    }
  }

  Future<GosuListPage> fetchCallsPage({
    required GosuListMode mode,
    String? fromYmd,
    String? toYmdInclusive,
    int offset = 0,
    int? limit,
  }) async {
    final pageSize =
        limit ??
        switch (mode) {
          GosuListMode.todayReception ||
          GosuListMode.dateRange ||
          GosuListMode.todayUpdated ||
          GosuListMode.updatedRange ||
          GosuListMode.awaitingFollowUp ||
          GosuListMode.activeFollowUp ||
          GosuListMode.all => 1000,
          _ => listPageSize,
        };
    try {
      var query = _client.from('gosu_sales_calls').select(_listSelect);
      switch (mode) {
        case GosuListMode.todayReception:
        case GosuListMode.dateRange:
          final from = fromYmd ?? todayYmdSeoul();
          final to = toYmdInclusive ?? from;
          query = query.gte('call_date', from).lte('call_date', to);
        case GosuListMode.todayUpdated:
        case GosuListMode.updatedRange:
          final from = fromYmd ?? todayYmdSeoul();
          final to = toYmdInclusive ?? from;
          query = query
              .gte('updated_at', '${from}T00:00:00+09:00')
              .lt('updated_at', '${addDaysToYmd(to, 1)}T00:00:00+09:00');
        case GosuListMode.awaitingFollowUp:
        case GosuListMode.activeFollowUp:
          final open = await _fetchOpenCalls();
          final all = sortGosuByFollowDue(
            mode == GosuListMode.awaitingFollowUp
                ? open.where(isGosuFollowUpOpen)
                : open.where(isGosuActiveFollowUp),
          );
          final slice = all.skip(offset).take(pageSize).toList();
          return GosuListPage(
            items: slice,
            hasMore: offset + slice.length < all.length,
          );
        case GosuListMode.all:
          break;
        case GosuListMode.closed:
          query = query.eq('follow_up', kGosuProgressClosed);
        case GosuListMode.scheduled:
        case GosuListMode.followRange:
          query = _applyOpenFilter(
            query,
          ).not('next_scheduled_date', 'is', null);
          if (fromYmd != null) {
            query = query.gte('next_scheduled_date', fromYmd);
          }
          if (toYmdInclusive != null) {
            query = query.lte('next_scheduled_date', toYmdInclusive);
          }
      }

      final byDue =
          mode == GosuListMode.scheduled || mode == GosuListMode.followRange;
      final res =
          await (byDue
                  ? query
                        .order('next_scheduled_date', ascending: true)
                        .order('created_at', ascending: false)
                  : query.order('created_at', ascending: false))
              .range(offset, offset + pageSize - 1);
      final items = res
          .whereType<Map>()
          .map((e) => GosuSalesCall.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return GosuListPage(items: items, hasMore: items.length >= pageSize);
    } catch (e) {
      throw ApiException('자동문의고수 목록을 불러오지 못했습니다. $e');
    }
  }

  Future<List<GosuSalesCall>> fetchScheduledForCalendar({
    required String fromYmd,
    required String toYmdInclusive,
  }) async {
    final page = await fetchCallsPage(
      mode: GosuListMode.followRange,
      fromYmd: fromYmd,
      toYmdInclusive: toYmdInclusive,
      offset: 0,
      limit: 1000,
    );
    return page.items.where(isGosuCalendarScheduled).toList();
  }

  /// 예정일이 지났는데 아직 종료·재예약하지 않은 건 (오래된 순).
  Future<List<GosuSalesCall>> fetchOverdueFollowUps({String? todayYmd}) async {
    final today = todayYmd ?? todayYmdSeoul();
    final page = await fetchCallsPage(
      mode: GosuListMode.followRange,
      toYmdInclusive: addDaysToYmd(today, -1),
      offset: 0,
      limit: 1000,
    );
    return page.items
        .where((r) => gosuFollowDueOf(r, today) == GosuFollowDue.overdue)
        .toList();
  }

  /// 종료하지 않고 다음 팔로업 예정일만 옮긴다 (이력은 남기지 않음).
  Future<GosuSalesCall> rescheduleFollowUp({
    required String callId,
    required String nextScheduledDate,
  }) async {
    final ymd = nextScheduledDate.trim();
    if (ymd.isEmpty) throw ApiException('다음 팔로업 예정일을 선택하세요.');
    try {
      await _client
          .from('gosu_sales_calls')
          .update({'next_scheduled_date': ymd})
          .eq('id', callId);
      return await fetchById(callId);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('예정일 변경에 실패했습니다. $e');
    }
  }

  Future<GosuSalesCall> fetchById(String id) async {
    try {
      final results = await Future.wait<Object?>([
        _client.from('gosu_sales_calls').select().eq('id', id).maybeSingle(),
        _client
            .from('gosu_call_history')
            .select()
            .eq('gosu_sales_call_id', id)
            .order('call_stage', ascending: true),
      ]);
      final row = results[0] as Map<String, dynamic>?;
      final history = results[1];
      if (row == null) {
        throw ApiException('접수를 찾을 수 없습니다.');
      }
      final json = Map<String, dynamic>.from(row);
      json['call_history'] = history;
      return GosuSalesCall.fromJson(json);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('자동문의고수 상세를 불러오지 못했습니다. $e');
    }
  }

  /// 저장은 끝났는데 다시 읽기만 실패하면 [saved] 를 쓴다 — 저장 실패로 알리면 중복이 생긴다.
  Future<GosuSalesCall> _fetchSavedOr(String id, GosuSalesCall saved) async {
    try {
      return await fetchById(id);
    } catch (e) {
      debugPrint('gosu 저장 후 다시 읽기 실패: $e');
      return saved;
    }
  }

  Future<List<GosuSalesCall>> findByPhone(String phone, {int limit = 8}) async {
    final digits = normalizePhoneDigits(phone);
    if (digits.length < 8) return const [];
    try {
      final patterns = phoneSearchPatterns(digits);
      final orParts = <String>[
        for (final p in patterns) 'customer_phone.ilike.%$p%',
      ];
      final res = await _client
          .from('gosu_sales_calls')
          .select(_listSelect)
          .or(orParts.join(','))
          .order('created_at', ascending: false)
          .limit(limit);
      return res
          .whereType<Map>()
          .map((e) => GosuSalesCall.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (e) {
      throw ApiException('전화번호 검색에 실패했습니다. $e');
    }
  }

  /// 실패하면 예외를 던진다 — 빈 목록(담당자 없음)과 조회 실패를 화면에서 구분해야 한다.
  Future<List<String>> fetchAssignees() async {
    try {
      final groups = await _client
          .from('groups')
          .select('id, name')
          .eq('name', kGosuGroupName);
      final groupIds = groups
          .whereType<Map>()
          .map((e) => e['id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toList();
      if (groupIds.isEmpty) return const [];

      final names = <String>{};
      final byGroup = await _client
          .from('users')
          .select('name, is_active, group_id')
          .inFilter('group_id', groupIds)
          // 부서가 자동문의고수여도 인트라넷 관리자 화면에서 켠 사람만 나온다.
          .eq('gosu_reception_assignee', true);
      for (final u in byGroup.whereType<Map>()) {
        if (u['is_active'] == false) continue;
        final name = (u['name'] ?? '').toString().trim();
        if (name.isNotEmpty) names.add(name);
      }
      final list = names.toList()..sort((a, b) => a.compareTo(b));
      return list;
    } catch (e) {
      throw ApiException('담당자 목록을 불러오지 못했습니다. $e');
    }
  }

  Future<GosuSalesCall> createCall({
    required String customerName,
    required String customerPhone,
    required String inquiryContent,
    String? productCategoryName,
    int? productCategoryId,
    String? inquiryMethodName,
    int? inquiryMethodId,
    String? inquiryKind,
    int? regionId,
    String? regionSido,
    String? regionName,
    String? regionManager,
    String? regionBranchType,
    String? regionLabel,
    String? assignedTo,
    required String createdBy,
    List<String> images = const [],
    bool closeImmediately = false,
    String closeNote = '',

    /// 1차 팔로업 예정일 (yyyy-MM-dd). 간단 문의로 바로 종료할 때만 비울 수 있다.
    String? firstFollowUpDate,
  }) async {
    if (customerPhone.trim().isEmpty || inquiryContent.trim().isEmpty) {
      throw ApiException('연락처와 문의 내용은 필수입니다.');
    }
    if (closeImmediately && closeNote.trim().isEmpty) {
      throw ApiException('간단 문의로 종료할 때는 처리·안내 내용을 입력해주세요.');
    }
    final dateError = validateGosuFirstFollowUpDate(
      date: firstFollowUpDate,
      closeImmediately: closeImmediately,
      todayYmd: todayYmdSeoul(),
    );
    if (dateError != null) throw ApiException(dateError);
    final assigned = formatGosuAssignees(parseGosuAssignees(assignedTo));
    final assigneeError = validateGosuAssignees(assigned);
    if (assigneeError != null) throw ApiException(assigneeError);
    try {
      final parts = seoulNowCallDateTimeParts();
      final statusId = closeImmediately ? 4 : 1;
      final statusName = closeImmediately ? '단순문의' : '미결정';
      final row = await _client
          .from('gosu_sales_calls')
          .insert({
            'call_date': parts.ymd,
            'call_time': parts.hms,
            'product_category_id': productCategoryId,
            'product_category_name': productCategoryName,
            'customer_name': customerName.trim().isEmpty
                ? '상호없음'
                : customerName.trim(),
            'customer_phone': customerPhone.trim(),
            'region_id': regionId,
            'inquiry_method_id': inquiryMethodId,
            'inquiry_method_name': inquiryMethodName,
            'inquiry_kind': normalizeGosuInquiryKind(inquiryKind),
            'inquiry_content': inquiryContent.trim(),
            'status_id': statusId,
            'status_name': statusName,
            'assigned_to': assigned,
            'created_by': createdBy,
            if (images.isNotEmpty) 'images': images,
            'region_sido': regionSido,
            'region_name': regionName,
            'region_manager': regionManager,
            'region_branch_type': regionBranchType,
            'region_label': regionLabel,
            'follow_up': closeImmediately
                ? kGosuProgressClosed
                : kGosuProgressOpen,
            'follow_up_content': closeImmediately ? closeNote.trim() : null,
            'call_stage': closeImmediately ? 1 : 0,
            'next_scheduled_date': closeImmediately
                ? null
                : firstFollowUpDate!.trim(),
            'source': 'app',
          })
          .select()
          .single();

      if (closeImmediately) {
        try {
          await _client.from('gosu_call_history').insert({
            'gosu_sales_call_id': row['id'],
            'call_date': parts.ymd,
            'call_time': parts.hms,
            'call_stage': 1,
            'consultation_content': closeNote.trim(),
            'next_scheduled_date': null,
            'follow_result': kGosuProgressClosed,
            'created_by': createdBy,
          });
        } catch (e) {
          // 접수는 이미 저장됐고 종료 내용도 본건에 있다 — 실패로 알리면 두 번 접수한다.
          debugPrint('gosu createCall 종료 이력 저장 실패: $e');
        }
      }
      return await _fetchSavedOr(
        row['id'].toString(),
        GosuSalesCall.fromJson(Map<String, dynamic>.from(row)),
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('자동문의고수 접수에 실패했습니다. $e');
    }
  }

  Future<GosuSalesCall> updateCall(String id, Map<String, dynamic> body) async {
    try {
      final next = Map<String, dynamic>.from(body);
      if (next.containsKey('assigned_to')) {
        final assigned = formatGosuAssignees(
          parseGosuAssignees(next['assigned_to']?.toString()),
        );
        final assigneeError = validateGosuAssignees(assigned);
        if (assigneeError != null) throw ApiException(assigneeError);
        next['assigned_to'] = assigned;
      }
      if (next.containsKey('inquiry_kind')) {
        next['inquiry_kind'] = normalizeGosuInquiryKind(
          next['inquiry_kind']?.toString(),
        );
      }
      await _client.from('gosu_sales_calls').update(next).eq('id', id);
      return await fetchById(id);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('수정에 실패했습니다. $e');
    }
  }

  /// 상세 '기본 정보 수정' 전용 — 이 폼이 다루는 컬럼만 보낸다.
  /// follow_up·follow_up_content 등을 같이 보내면 그 사이 다른 사람이 남긴 종료·팔로업을 옛 값으로 되돌린다.
  Future<GosuSalesCall> updateBasicInfo(
    String id, {
    required String customerName,
    required String customerPhone,
    required String inquiryContent,
    required String? productCategoryName,
    required String? inquiryMethodName,
    required int? inquiryMethodId,
    required String? inquiryKind,
    required String? assignedTo,

    /// 제품군을 바꿨을 때만 예전 분류 id 를 비운다 (이름과 어긋나지 않게).
    bool productCategoryChanged = false,

    /// 문의방법을 바꿨을 때만 이름·id 를 보낸다.
    bool inquiryMethodChanged = false,
  }) {
    final name = customerName.trim();
    return updateCall(id, {
      'customer_name': name.isEmpty ? '상호없음' : name,
      'customer_phone': customerPhone.trim(),
      'inquiry_content': inquiryContent,
      'product_category_name': productCategoryName,
      if (productCategoryChanged) 'product_category_id': null,
      if (inquiryMethodChanged) ...{
        'inquiry_method_name': inquiryMethodName,
        'inquiry_method_id': inquiryMethodId,
      },
      'inquiry_kind': inquiryKind,
      'assigned_to': assignedTo,
    });
  }

  /// 서버 함수가 DB 에서 거절·실패했는지 (함수 없음 포함). 서버 함수는 한 트랜잭션이라
  /// 실패하면 아무것도 남지 않으므로, 이때는 예전 방식으로 다시 시도해도 중복이 생기지 않는다.
  /// 네트워크 오류(응답 자체가 없음)는 여기에 해당하지 않는다.
  bool _rpcMissing(Object e) {
    if (e is! PostgrestException) return false;
    debugPrint('gosu rpc 실패, 예전 방식으로 저장: ${e.code} ${e.message}');
    return true;
  }

  /// 접수와 팔로업 이력을 한 트랜잭션으로 지운다 (gosu_delete_call).
  Future<void> deleteCall(String id) async {
    try {
      try {
        await _client.rpc('gosu_delete_call', params: {'p_call_id': id});
        return;
      } catch (e) {
        if (!_rpcMissing(e)) rethrow;
      }
      // 서버 함수를 못 쓰면 예전처럼 두 번에 나눠 지운다.
      await _client
          .from('gosu_call_history')
          .delete()
          .eq('gosu_sales_call_id', id);
      await _client.from('gosu_sales_calls').delete().eq('id', id);
    } catch (e) {
      debugPrint('gosu deleteCall 실패: $e');
      throw ApiException('삭제에 실패했습니다. 네트워크를 확인하고 다시 시도해 주세요.');
    }
  }

  Future<GosuSalesCall> saveFollowUp({
    required GosuSalesCall current,
    required String consultationContent,
    required String followResult,
    String? nextScheduledDate,
    required String createdBy,
  }) async {
    final error = validateGosuFollowUpForm(
      consultationContent: consultationContent,
      nextScheduledDate: nextScheduledDate ?? '',
      followResult: followResult,
      todayYmd: todayYmdSeoul(),
    );
    if (error != null) throw ApiException(error);
    final callId = current.id;

    try {
      final parts = seoulNowCallDateTimeParts();
      final scheduled = followResult == kGosuProgressOpen
          ? (nextScheduledDate?.trim().isEmpty == true
                ? null
                : nextScheduledDate!.trim())
          : null;

      GosuSalesCall savedFrom(GosuSalesCall call, int stage) => call.copyWith(
        callStage: stage,
        nextScheduledDate: scheduled ?? '',
        followUp: followResult,
        followUpContent: consultationContent.trim(),
        callHistory: [
          ...call.callHistory,
          GosuCallHistory.fromJson({
            'gosu_sales_call_id': callId,
            'call_date': parts.ymd,
            'call_time': parts.hms,
            'call_stage': stage,
            'consultation_content': consultationContent.trim(),
            'next_scheduled_date': scheduled,
            'follow_result': followResult,
            'created_by': createdBy,
          }),
        ],
      );

      // 이력 추가 + 본건 갱신을 서버에서 한 번에 (차수도 서버가 센다).
      try {
        await _client.rpc(
          'gosu_save_follow_up',
          params: {
            'p_call_id': callId,
            'p_content': consultationContent.trim(),
            'p_result': followResult,
            'p_next_date': scheduled,
            'p_created_by': createdBy,
            'p_call_date': parts.ymd,
            'p_call_time': parts.hms,
          },
        );
        return await _fetchSavedOr(
          callId,
          savedFrom(
            current,
            getNextGosuFollowUpStage(
              current.callHistory.length,
              current.callStage,
            ),
          ),
        );
      } catch (e) {
        if (!_rpcMissing(e)) rethrow;
      }

      // 서버 함수를 못 쓰면 예전처럼 두 번에 나눠 저장한다.
      final call = await fetchById(callId);
      final nextStage = getNextGosuFollowUpStage(
        call.callHistory.length,
        call.callStage,
      );

      await _client.from('gosu_call_history').insert({
        'gosu_sales_call_id': callId,
        'call_date': parts.ymd,
        'call_time': parts.hms,
        'call_stage': nextStage,
        'consultation_content': consultationContent.trim(),
        'next_scheduled_date': scheduled,
        'follow_result': followResult,
        'created_by': createdBy,
      });

      await _client
          .from('gosu_sales_calls')
          .update({
            'call_stage': nextStage,
            'next_scheduled_date': scheduled,
            'follow_up': followResult,
            'follow_up_content': consultationContent.trim(),
          })
          .eq('id', callId);

      return await _fetchSavedOr(callId, savedFrom(call, nextStage));
    } catch (e) {
      if (e is ApiException) rethrow;
      debugPrint('gosu saveFollowUp 실패: $e');
      throw ApiException('팔로업 저장에 실패했습니다. 네트워크를 확인하고 다시 시도해 주세요.');
    }
  }
}
