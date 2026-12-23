import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/data/app_dependencies.dart';
import 'package:coad_customer_calls/data/local/database_helper.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/phone_validation.dart';
import 'package:coad_customer_calls/models/master_data.dart';
import 'package:coad_customer_calls/models/region.dart';
import 'package:coad_customer_calls/data/sales_call_consultation.dart';
import 'package:coad_customer_calls/models/sales_call.dart';
import 'package:coad_customer_calls/models/sales_call_draft.dart';
import 'package:coad_customer_calls/models/temp_manager_override.dart';
import 'package:coad_customer_calls/data/temp_manager_logic.dart';
import 'package:coad_customer_calls/models/today_stats.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';

/// **1층: 메타데이터·URL** — 웹 `supabaseClient`와 동일한 **메인** Supabase 프로젝트
class SalesCallsRepository {
  SalesCallsRepository(this._deps);

  final AppDependencies _deps;
  final SupabaseClient _client = Supabase.instance.client;
  final DatabaseHelper _db = DatabaseHelper.instance;

  static const Duration _revertExpiredThrottle = Duration(minutes: 10);
  static const Duration _tempOverridesCacheTtl = Duration(minutes: 2);

  DateTime? _lastRevertExpiredAt;
  Future<int>? _revertInFlight;
  List<TempManagerOverride>? _cachedOverrides;
  DateTime? _overridesCachedAt;
  Future<List<TempManagerOverride>>? _overridesInFlight;

  /// 접수 저장·동기화 후 임시 담당 캐시를 비웁니다.
  void invalidateTempManagerCache({bool forceRevertOnNextFetch = false}) {
    _cachedOverrides = null;
    _overridesCachedAt = null;
    if (forceRevertOnNextFetch) {
      _lastRevertExpiredAt = null;
    }
  }

  Future<void> _maybeRevertExpired({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastRevertExpiredAt != null &&
        now.difference(_lastRevertExpiredAt!) < _revertExpiredThrottle) {
      return;
    }
    if (_revertInFlight != null) {
      await _revertInFlight;
      return;
    }
    final future = revertExpiredTempManagerCalls().then((reverted) {
      _lastRevertExpiredAt = DateTime.now();
      if (reverted > 0) {
        invalidateTempManagerCache();
      }
      return reverted;
    });
    _revertInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_revertInFlight, future)) {
        _revertInFlight = null;
      }
    }
  }

  Future<List<TempManagerOverride>> _fetchTempOverridesRemote() async {
    final res = await _client
        .from('temp_manager_overrides')
        .select(
          'id,region_name,original_manager,temp_manager,start_date,end_date,memo,is_active,created_at,updated_at',
        )
        .order('updated_at', ascending: false);
    return res
        .whereType<Map>()
        .map((e) => TempManagerOverride.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<TempManagerOverride>> _getOverridesCached({
    bool force = false,
  }) async {
    final now = DateTime.now();
    if (!force &&
        _cachedOverrides != null &&
        _overridesCachedAt != null &&
        now.difference(_overridesCachedAt!) < _tempOverridesCacheTtl) {
      return _cachedOverrides!;
    }
    if (_overridesInFlight != null) {
      return _overridesInFlight!;
    }
    final future = _fetchTempOverridesRemote().then((rows) {
      _cachedOverrides = rows;
      _overridesCachedAt = DateTime.now();
      return rows;
    });
    _overridesInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_overridesInFlight, future)) {
        _overridesInFlight = null;
      }
    }
  }

  /// 목록·검색 조회 전 — 만료 원복(스로틀) + 오버라이드 캐시 1회.
  /// 원복은 목록을 막지 않고 뒤에서 돈다 — 대상은 대개 0건이고, 있으면 다음
  /// 조회부터 반영된다. 강제 새로고침만 원복을 기다린다.
  Future<List<TempManagerOverride>> _prepareListFetchContext({
    bool force = false,
  }) async {
    if (force) {
      await _maybeRevertExpired(force: true);
    } else {
      _revertExpiredInBackground();
    }
    return _getOverridesCached(force: force);
  }

  void _revertExpiredInBackground() {
    unawaited(
      _maybeRevertExpired().catchError(
        (Object e) => debugPrint('임시 담당 원복 실패: $e'),
      ),
    );
  }

  /// PostgREST/Supabase `api.max_rows` (see `supabase/config.toml`).
  static const int postgrestMaxPageSize = 1000;

  /// [fetchCallsAllPages]가 두 번째 페이지부터 한 번에 요청하는 페이지 수.
  static const int _parallelPageFetches = 3;

  /// 목록·홈 집계 기본 페이지 크기 — UI 「더 보기」와 동일.
  static const int listPageSize = 50;

  static const String _regionSelect = 'id,sido,region,manager,branch_type';
  static const String _callHistorySelect =
      'id,sales_call_id,call_stage,consultation_content,next_scheduled_date,unsuccessful_reason,status,status_id,created_at,created_by';

  /// 품질 지표(첫 응답 시간)용 — 전체 상담 이력 대신 `created_at`만 조인.
  static const String _callHistoryQualitySelect = 'created_at';

  /// 목록/집계용 — `images` 등 대용량 컬럼 제외, 화면 표시에 필요한 필드만.
  static const String _listSelect =
      '''
        id, call_date, call_time, customer_name, customer_phone, inquiry_content,
        product_category_id, inquiry_method_id, region_id, status_id, assigned_to,
        created_by, call_stage, next_scheduled_date, region_sido, region_name,
        region_manager, region_branch_type, created_at, updated_at,
        product_categories(name),
        inquiry_methods(name),
        call_statuses(name),
        regions($_regionSelect)
      ''';

  /// 상세 조회용 — 첨부 이미지 포함.
  static const String _detailSelect =
      '''
        *,
        product_categories(name),
        inquiry_methods(name),
        call_statuses(name),
        regions($_regionSelect)
      ''';

  Future<MasterDataBundle> fetchMasterData() async {
    final cached = await _db.getMasterData('master_bundle');
    if (cached != null) {
      _syncMasterDataInBackground();
      return MasterDataBundle.fromJson(cached);
    }

    try {
      final data = await _fetchMasterDataFromRemote();
      await _db.saveMasterData('master_bundle', data);
      return MasterDataBundle.fromJson(data);
    } catch (e) {
      throw ApiException('마스터 데이터를 불러오는데 실패했습니다: $e');
    }
  }

  Future<Map<String, dynamic>> _fetchMasterDataFromRemote() async {
    // 서로 독립인 세 조회 — 차례로 기다리지 않고 동시에 보낸다.
    final pcFuture = _client.from('product_categories').select();
    final imFuture = _client.from('inquiry_methods').select();
    final regionsFuture = fetchRegions();
    final pc = await pcFuture;
    final im = await imFuture;
    final regionsRaw = await regionsFuture;
    final regions = regionsRaw.map((e) => e.toMasterRowJson()).toList();

    return {
      'product_categories': pc,
      'inquiry_methods': im,
      'regions': regions,
    };
  }

  void _syncMasterDataInBackground() async {
    try {
      final data = await _fetchMasterDataFromRemote();
      await _db.saveMasterData('master_bundle', data);
    } catch (_) {}
  }

  Future<List<Region>> fetchRegions() async {
    final res = await _client
        .from('regions')
        .select('id,sido,region,manager,branch_type,user_id');
    return res
        .whereType<Map>()
        .map((e) => Region.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<TempManagerOverride>> fetchTempOverrides({
    bool force = false,
  }) => _prepareListFetchContext(force: force);

  /// 기간 만료된 임시 담당 접수 건을 original_manager로 DB 원복 (웹 revert-expired API와 동일).
  /// BASE_URL이 있으면 Next API를 우선 호출하고, 없으면 Supabase로 직접 원복한다.
  Future<int> revertExpiredTempManagerCalls() async {
    final base = _deps.effectiveBaseUrl;
    if (base.isNotEmpty) {
      try {
        final res = await _deps.transport.request(
          baseUrl: base,
          method: 'POST',
          path: '/api/temp-manager/revert-expired',
        );
        if (res.statusCode >= 200 && res.statusCode < 300) {
          if (res.body.isNotEmpty) {
            final decoded = jsonDecode(res.body);
            if (decoded is Map<String, dynamic>) {
              return (decoded['revertedCount'] as num?)?.toInt() ?? 0;
            }
          }
          return 0;
        }
      } catch (_) {
        // API 실패 시 Supabase 직접 원복으로 폴백
      }
    }
    return _revertExpiredViaSupabase();
  }

  Future<int> _revertExpiredViaSupabase() async {
    final todayYmd = todayYmdSeoul();
    final overrides = await _getOverridesCached();
    final expired = overrides
        .where((o) => isTempOverrideExpired(o, todayYmd))
        .toList();
    if (expired.isEmpty) return 0;

    // 지역별로 묶어 접수 1건당 그 지역 오버라이드만 본다 (접수 × 전체 오버라이드 X).
    final expiredByRegion = <String, List<TempManagerOverride>>{};
    for (final o in expired) {
      final region = o.regionName.trim();
      if (region.isEmpty) continue;
      expiredByRegion.putIfAbsent(region, () => []).add(o);
    }
    // 원래 비교는 앞뒤 공백을 무시하므로 저장된 값 그대로도 같이 넣는다.
    final tempManagers = {
      for (final o in expired)
        if (o.tempManager.trim().isNotEmpty) ...[
          o.tempManager.trim(),
          o.tempManager,
        ],
    }.toList();
    if (expiredByRegion.isEmpty || tempManagers.isEmpty) return 0;

    // 접수일이 만료 오버라이드 기간들 안에 있어야 대상 — 시간대 차이로 하루씩 여유.
    final starts = [for (final o in expired) o.startDate?.trim() ?? ''];
    final ends = [for (final o in expired) o.endDate?.trim() ?? ''];
    final fromYmd = starts.any((s) => s.isEmpty)
        ? null
        : addDaysToYmd((starts..sort()).first, -1);
    final toYmd = addDaysToYmd((ends..sort()).last, 1);

    // 원복 대상은 임시 담당 명의 접수뿐 — 서버에서 거르고, 1000건 넘으면 이어 받는다.
    final rows = <Map<String, dynamic>>[];
    var offset = 0;
    while (true) {
      var query = _client
          .from('sales_calls')
          .select('id, assigned_to, call_date, created_at, region_name')
          .inFilter('region_name', expiredByRegion.keys.toList())
          .inFilter('assigned_to', tempManagers);
      // 접수일이 비면 created_at으로 판단하므로 그런 건은 남긴다.
      query = query.or(
        fromYmd == null
            ? 'call_date.is.null,call_date.lte.$toYmd 23:59:59'
            : 'call_date.is.null,and(call_date.gte.$fromYmd 00:00:00,'
                  'call_date.lte.$toYmd 23:59:59)',
      );
      final page = await query
          .order('id')
          .range(offset, offset + postgrestMaxPageSize - 1);
      rows.addAll(page.map((e) => Map<String, dynamic>.from(e)));
      if (page.length < postgrestMaxPageSize) break;
      offset += postgrestMaxPageSize;
    }

    final revertTargets = <String, String>{};
    for (final row in rows) {
      final call = SalesCall.fromJson(row);
      final candidates = expiredByRegion[(call.regionName ?? '').trim()];
      if (candidates == null) continue;
      for (final o in candidates) {
        if (shouldRevertCallToOriginal(call, o, todayYmd)) {
          revertTargets[call.id] = o.originalManager.trim();
          break;
        }
      }
    }
    if (revertTargets.isEmpty) return 0;

    final byManager = <String, List<String>>{};
    for (final e in revertTargets.entries) {
      byManager.putIfAbsent(e.value, () => []).add(e.key);
    }

    final now = DateTime.now().toUtc().toIso8601String();
    for (final entry in byManager.entries) {
      await _client
          .from('sales_calls')
          .update({'assigned_to': entry.key, 'updated_at': now})
          .inFilter('id', entry.value);
    }
    return revertTargets.length;
  }

  static List<Region> buildEffectiveRegions(
    List<Region> regions,
    List<TempManagerOverride> overrides,
    DateTime nowKst,
  ) {
    final todayYmd = ymdSeoulFromDateTime(nowKst);

    bool isOverrideActive(TempManagerOverride o) {
      if (!o.isActive) return false;
      return isYmdWithinInclusiveRange(
        todayYmd,
        startYmd: o.startDate,
        endYmd: o.endDate,
      );
    }

    return regions.map((r) {
      final original = r.manager.trim();
      final regionName = r.region.trim();
      TempManagerOverride? matched;
      for (final o in overrides) {
        if (!isOverrideActive(o)) continue;
        if (o.regionName != regionName) continue;
        if (o.originalManager != original) continue;
        matched = o;
        break;
      }
      if (matched == null) {
        return r.copyWith(
          originalManager: original,
          effectiveManager: original,
          isManagerOverridden: false,
        );
      }
      return r.copyWith(
        originalManager: original,
        effectiveManager: matched.tempManager,
        isManagerOverridden: true,
      );
    }).toList();
  }

  /// 로컬 DB에서 캐시된 목록 조회
  /// [incompleteOnly]: 미통화는 `status_id=1`이 아니라 **isMissed**(초기 단계·단순문의 제외)와
  /// `fetchCalls(uncalledOnly: true)`·홈 `fetchTodayStats`와 동일 기준이어야 함.
  Future<List<SalesCall>> fetchCachedCalls({
    String? date,
    bool? incompleteOnly,
  }) async {
    final res = await _db.getSalesCalls(date: date, statusId: null, limit: 200);
    var parsed = parseSalesCallList(res);
    if (incompleteOnly == true) {
      parsed = parsed.where((c) => c.isMissed).toList();
    }
    return parsed;
  }

  /// [followDate] `yyyy-MM-dd` — `next_scheduled_date`가 해당 날짜인 건만 (날짜 팔로우).
  /// [followRangeStart]·[followRangeEndInclusive] — 팔로우 날짜 **구간**(양끝 포함, `next_scheduled_date` 기준).
  /// [dateRangeStart]·[dateRangeEndInclusive] — 접수일 `call_date` **구간**(양끝 포함).
  /// [updatedAtRangeStartYmd]·[updatedAtRangeEndInclusiveYmd] — `updated_at` 서울 일자 구간(양끝 포함).
  /// [date]가 함께 넘어오면 [followDate]가 우선이며, 접수일(`call_date`) 필터는 적용하지 않음.
  Future<List<SalesCall>> fetchCalls({
    String? date,
    String? followDate,
    String? followRangeStart,
    String? followRangeEndInclusive,
    String? dateRangeStart,
    String? dateRangeEndInclusive,
    String? updatedAtRangeStartYmd,
    String? updatedAtRangeEndInclusiveYmd,
    String? fromDate,
    int? limit,
    int? offset,
    bool includeCallHistory = true,
    bool callHistoryQualityOnly = false,
    bool? incompleteOnly,
    bool? uncalledOnly,
    bool? completedOnly,
    bool excludeSimpleInquiries = false,
    bool calendarFull = false,
    bool cacheLocally = true,
  }) async {
    final batch = await _fetchCallsBatch(
      date: date,
      followDate: followDate,
      followRangeStart: followRangeStart,
      followRangeEndInclusive: followRangeEndInclusive,
      dateRangeStart: dateRangeStart,
      dateRangeEndInclusive: dateRangeEndInclusive,
      updatedAtRangeStartYmd: updatedAtRangeStartYmd,
      updatedAtRangeEndInclusiveYmd: updatedAtRangeEndInclusiveYmd,
      fromDate: fromDate,
      limit: limit,
      offset: offset,
      includeCallHistory: includeCallHistory,
      callHistoryQualityOnly: callHistoryQualityOnly,
      incompleteOnly: incompleteOnly,
      uncalledOnly: uncalledOnly,
      completedOnly: completedOnly,
      excludeSimpleInquiries: excludeSimpleInquiries,
      calendarFull: calendarFull,
      cacheLocally: cacheLocally,
    );
    return batch.items;
  }

  /// 한 페이지 조회 — 목록 화면 초기 로드·「더 보기」용.
  /// [hasMore]는 **서버 raw 행 수** 기준(클라이언트 후처리 전).
  Future<({List<SalesCall> items, bool hasMore, int rawRowCount})>
  fetchCallsPage({
    String? date,
    String? followDate,
    String? followRangeStart,
    String? followRangeEndInclusive,
    String? dateRangeStart,
    String? dateRangeEndInclusive,
    String? updatedAtRangeStartYmd,
    String? updatedAtRangeEndInclusiveYmd,
    String? fromDate,
    int limit = listPageSize,
    int offset = 0,
    bool includeCallHistory = false,
    bool callHistoryQualityOnly = false,
    bool? incompleteOnly,
    bool? uncalledOnly,
    bool? completedOnly,
    bool excludeSimpleInquiries = false,
    bool calendarFull = false,
    bool cacheLocally = true,
    bool fullDetail = false,
    String? assignedTo,
  }) async {
    final batch = await _fetchCallsBatch(
      date: date,
      followDate: followDate,
      followRangeStart: followRangeStart,
      followRangeEndInclusive: followRangeEndInclusive,
      dateRangeStart: dateRangeStart,
      dateRangeEndInclusive: dateRangeEndInclusive,
      updatedAtRangeStartYmd: updatedAtRangeStartYmd,
      updatedAtRangeEndInclusiveYmd: updatedAtRangeEndInclusiveYmd,
      fromDate: fromDate,
      limit: limit,
      offset: offset,
      includeCallHistory: includeCallHistory,
      callHistoryQualityOnly: callHistoryQualityOnly,
      incompleteOnly: incompleteOnly,
      uncalledOnly: uncalledOnly,
      completedOnly: completedOnly,
      excludeSimpleInquiries: excludeSimpleInquiries,
      calendarFull: calendarFull,
      cacheLocally: cacheLocally,
      fullDetail: fullDetail,
      assignedTo: assignedTo,
    );
    return (
      items: batch.items,
      hasMore: batch.rawRowCount >= limit,
      rawRowCount: batch.rawRowCount,
    );
  }

  /// [fetchCalls]와 동일 조건으로 PostgREST 페이지를 반복 조회해 전체를 합칩니다.
  /// `uncalledOnly` 등 클라이언트 후처리가 있어도, 다음 페이지 여부는 **서버 raw 행 수**로 판단합니다.
  /// 홈 집계·배지 등 **전체 기간 합계가 필요한 경우**에만 사용하세요. 목록 UI는 [fetchCallsPage] 권장.
  Future<List<SalesCall>> fetchCallsAllPages({
    String? date,
    String? followDate,
    String? followRangeStart,
    String? followRangeEndInclusive,
    String? dateRangeStart,
    String? dateRangeEndInclusive,
    String? updatedAtRangeStartYmd,
    String? updatedAtRangeEndInclusiveYmd,
    String? fromDate,
    bool includeCallHistory = true,
    bool callHistoryQualityOnly = false,
    bool? incompleteOnly,
    bool? uncalledOnly,
    bool? completedOnly,
    bool excludeSimpleInquiries = false,
    bool calendarFull = false,
    bool cacheLocally = true,
    int pageSize = postgrestMaxPageSize,
    bool fullDetail = false,
  }) async {
    final overrides = await _prepareListFetchContext();
    Future<({List<SalesCall> items, int rawRowCount})> fetchPage(
      int pageOffset,
    ) => _fetchCallsBatch(
        date: date,
        followDate: followDate,
        followRangeStart: followRangeStart,
        followRangeEndInclusive: followRangeEndInclusive,
        dateRangeStart: dateRangeStart,
        dateRangeEndInclusive: dateRangeEndInclusive,
        updatedAtRangeStartYmd: updatedAtRangeStartYmd,
        updatedAtRangeEndInclusiveYmd: updatedAtRangeEndInclusiveYmd,
        fromDate: fromDate,
        limit: pageSize,
        offset: pageOffset,
        includeCallHistory: includeCallHistory,
        callHistoryQualityOnly: callHistoryQualityOnly,
        incompleteOnly: incompleteOnly,
        uncalledOnly: uncalledOnly,
        completedOnly: completedOnly,
        excludeSimpleInquiries: excludeSimpleInquiries,
        calendarFull: calendarFull,
        cacheLocally: cacheLocally,
        overrides: overrides,
        fullDetail: fullDetail,
      );

    // 첫 페이지가 가득 찼을 때만 다음 페이지들을 동시에 요청 — 월 단위 등
    // 대량 구간에서 왕복을 줄인다. 요청 순서대로 합쳐 정렬을 유지한다.
    final merged = <SalesCall>[];
    final first = await fetchPage(0);
    merged.addAll(first.items);
    if (first.rawRowCount < pageSize) return merged;

    var offset = pageSize;
    while (true) {
      final batches = await Future.wait([
        for (var i = 0; i < _parallelPageFetches; i++)
          fetchPage(offset + i * pageSize),
      ]);
      for (final batch in batches) {
        merged.addAll(batch.items);
        if (batch.rawRowCount < pageSize) return merged;
      }
      offset += _parallelPageFetches * pageSize;
    }
  }

  Future<({List<SalesCall> items, int rawRowCount})> _fetchCallsBatch({
    String? date,
    String? followDate,
    String? followRangeStart,
    String? followRangeEndInclusive,
    String? dateRangeStart,
    String? dateRangeEndInclusive,
    String? updatedAtRangeStartYmd,
    String? updatedAtRangeEndInclusiveYmd,
    String? fromDate,
    int? limit,
    int? offset,
    bool includeCallHistory = true,
    bool callHistoryQualityOnly = false,
    bool? incompleteOnly,
    bool? uncalledOnly,
    bool? completedOnly,
    bool excludeSimpleInquiries = false,
    bool calendarFull = false,
    bool cacheLocally = true,
    bool fullDetail = false,
    List<TempManagerOverride>? overrides,
    /// DB `assigned_to` 가 이 이름인 건만 (서버에서 거른다).
    String? assignedTo,
  }) async {
    try {
      final resolvedOverrides = overrides ?? await _prepareListFetchContext();

      // 목록·집계는 images 등 대용량 필드 제외. 상세만 fullDetail.
      var selectStr = fullDetail ? _detailSelect : _listSelect;

      if (includeCallHistory) {
        final historyCols = callHistoryQualityOnly
            ? _callHistoryQualitySelect
            : _callHistorySelect;
        selectStr += ', call_history($historyCols)';
      }

      PostgrestFilterBuilder<List<Map<String, dynamic>>> queryBuilder = _client
          .from('sales_calls')
          .select(selectStr);
      final assignee = assignedTo?.trim() ?? '';
      if (assignee.isNotEmpty) {
        queryBuilder = queryBuilder.eq('assigned_to', assignee);
      }

      final updatedStartYmd = updatedAtRangeStartYmd;
      if (followDate != null) {
        final endExclusive = _ymdPlusOneDay(followDate);
        queryBuilder = queryBuilder
            .gte('next_scheduled_date', followDate)
            .lt('next_scheduled_date', endExclusive);
      } else if (followRangeStart != null && followRangeEndInclusive != null) {
        final endExclusive = _ymdPlusOneDay(followRangeEndInclusive);
        queryBuilder = queryBuilder
            .gte('next_scheduled_date', followRangeStart)
            .lt('next_scheduled_date', endExclusive);
      } else if (updatedStartYmd != null) {
        // 서울 일자 경계 — coad_home 금일 업데이트와 동일(updated_at 기준).
        final endYmd = updatedAtRangeEndInclusiveYmd ?? updatedStartYmd;
        final startIso = '${updatedStartYmd}T00:00:00+09:00';
        final endExclusiveIso = '${_ymdPlusOneDay(endYmd)}T00:00:00+09:00';
        queryBuilder = queryBuilder
            .gte('updated_at', startIso)
            .lt('updated_at', endExclusiveIso);
      } else if (date != null) {
        queryBuilder = queryBuilder
            .gte('call_date', '$date 00:00:00')
            .lte('call_date', '$date 23:59:59');
      } else if (dateRangeStart != null && dateRangeEndInclusive != null) {
        queryBuilder = queryBuilder
            .gte('call_date', '$dateRangeStart 00:00:00')
            .lte('call_date', '$dateRangeEndInclusive 23:59:59');
      }
      if (fromDate != null) {
        queryBuilder = queryBuilder.gte('call_date', '$fromDate 00:00:00');
      }
      if (incompleteOnly == true) {
        // 미종료: 미결정만. 수주·미수주·단순문의·설계문의·기타는 팔로우 제외.
        queryBuilder = queryBuilder.not(
          'status_id',
          'in',
          kFollowClosedStatusIdsSql,
        );
      }
      if (uncalledOnly == true) {
        // 미통화: 단순문의 제외하고 단계가 초기인 건.
        // 단계도 서버에서 거른다 — 최근 50건이 모두 처리됐어도 예전 미통화가 첫 페이지에 나온다.
        queryBuilder = queryBuilder
            .neq('status_id', 4)
            .or('call_stage.is.null,call_stage.eq.0');
      }
      PostgrestTransformBuilder<List<Map<String, dynamic>>> transformBuilder =
          queryBuilder.order(
            updatedStartYmd != null ? 'updated_at' : 'created_at',
            ascending: false,
          )
          // 같은 시각 행이 페이지 경계에서 빠지거나 겹치지 않도록 보조 정렬.
          .order('id', ascending: false);

      if (limit != null) {
        int rTop = (offset ?? 0) + limit - 1;
        transformBuilder = transformBuilder.range(offset ?? 0, rTop);
      }

      final res = await transformBuilder;
      final rawRowCount = res.length;

      // 로컬 DB 동기화 (Upsert) — 달력 등 일회성 목록은 생략 가능.
      if (cacheLocally && res.isNotEmpty) {
        await _db.saveSalesCalls(res);
      }

      List<SalesCall> parsed = parseSalesCallList(res);

      if (uncalledOnly == true) {
        // 미통화: (초기 단계) && (단순문의 아님)
        parsed = parsed.where((c) => c.isMissed).toList();
      }

      if (completedOnly == true) {
        // 완료(처리됨): !(미통화) => (단계 진행됨) || (단순문의)
        parsed = parsed.where((c) => !c.isMissed).toList();
      }

      if (incompleteOnly == true) {
        parsed = parsed.where((c) => !isClosedForFollow(c.statusId)).toList();
      }

      if (excludeSimpleInquiries) {
        parsed = parsed.where((c) => c.statusId != 4).toList();
      }
      return (
        items: applyCallDisplayOverrides(
          parsed,
          resolvedOverrides,
          DateTime.now(),
        ),
        rawRowCount: rawRowCount,
      );
    } catch (e) {
      throw ApiException('통화 목록을 불러오는데 실패했습니다: $e');
    }
  }

  Future<SalesCall> fetchCallById(String id) async {
    try {
      final overrides = await _prepareListFetchContext();

      final res = await _client
          .from('sales_calls')
          .select('''
        $_detailSelect,
        call_history($_callHistorySelect)
      ''')
          .eq('id', id)
          .maybeSingle();

      if (res == null) {
        throw ApiException('통화를 찾을 수 없습니다.', statusCode: 404);
      }

      // 개별 상세 조회 시에도 캐시 업데이트
      await _db.saveSalesCalls([res]);

      final call = SalesCall.fromJson(res);
      return applyCallDisplayOverrides([call], overrides, DateTime.now()).first;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('통화 상세 정보를 가져오는데 실패했습니다: $e');
    }
  }

  Future<SalesCall> createCall(Map<String, dynamic> body) async {
    final Map<String, dynamic> res;
    try {
      // 저장하면서 상세 항목까지 한 번에 받는다 — 저장 뒤 다시 조회하지 않는다.
      res = await _client
          .from('sales_calls')
          .insert(body)
          .select('''
        $_detailSelect,
        call_history($_callHistorySelect)
      ''')
          .single();
    } catch (e) {
      if (e is SocketException ||
          e.toString().contains('SocketException') ||
          e.toString().contains('Failed host lookup')) {
        await _db.savePendingCall(body);
        throw OfflineException();
      }
      throw ApiException('등록에 실패했습니다: $e');
    }
    // 여기부터는 이미 서버에 등록된 뒤 — 뒷작업이 실패해도 다시 등록되지 않게 성공으로 돌려준다.
    final call = SalesCall.fromJson(res);
    try {
      await _db.saveSalesCalls([res]);
      final overrides = await _prepareListFetchContext();
      return applyCallDisplayOverrides([call], overrides, DateTime.now()).first;
    } catch (_) {
      return call;
    }
  }

  Future<SalesCall> createSalesCall(SalesCallDraft draft) {
    return createCall(draft.toInsertJson());
  }

  /// 오프라인 중 등록된 접수·상담을 서버로 동기화.
  /// 여러 화면이 동시에 불러도 한 번만 보낸다 (같은 접수가 두 번 등록되지 않게).
  Future<int> syncPendingCalls() {
    return _pendingSyncInFlight ??= _syncPendingCallsOnce().whenComplete(() {
      _pendingSyncInFlight = null;
    });
  }

  Future<int>? _pendingSyncInFlight;

  Future<int> _syncPendingCallsOnce() async {
    final pendings = await _db.getPendingCalls();

    int successCount = 0;
    for (var item in pendings) {
      final id = item['id'] as int;
      final data = item['data'] as Map<String, dynamic>;

      try {
        await _client.from('sales_calls').insert(data);
        await _db.deletePendingCall(id);
        successCount++;
      } catch (_) {
        // 네트워크가 여전히 안 좋거나 데이터 오류면 다음 기회에
      }
    }
    successCount += await syncPendingConsultations();
    return successCount;
  }

  /// 동기화 대기 총 건수 — 오프라인 접수 + 오프라인 상담.
  Future<int> getPendingCount() async {
    final calls = await _db.getPendingCalls();
    final consultations = await _db.getPendingConsultations();
    return calls.length + consultations.length;
  }

  Future<SalesCall> updateCall(String id, Map<String, dynamic> body) async {
    try {
      await _client.from('sales_calls').update(body).eq('id', id);
      return await fetchCallById(id);
    } catch (e) {
      throw ApiException('수정에 실패했습니다: $e');
    }
  }

  Future<void> deleteCall(String id) async {
    try {
      await _client.from('call_history').delete().eq('sales_call_id', id);
      await _client.from('sales_calls').delete().eq('id', id);
      await _db.deleteSalesCall(id);
      invalidateTempManagerCache(forceRevertOnNextFetch: true);
    } catch (e) {
      throw ApiException('삭제에 실패했습니다: $e');
    }
  }

  Future<void> addCallHistory(
    String callId,
    Map<String, dynamic> historyData,
  ) async {
    try {
      await _client.from('call_history').insert({
        ...historyData,
        'sales_call_id': callId,
      });
    } catch (e) {
      throw ApiException('상담 이력 저장에 실패했습니다: $e');
    }
  }

  /// 상담 저장: history INSERT 후 sales_calls UPDATE (웹과 동일 순서)
  /// 네트워크 오류면 로컬 큐(`pending_consultations`)에 저장 후 [OfflineException].
  Future<void> _patchLocalSalesCallFromBody(
    String callId,
    Map<String, dynamic> salesCallBody,
  ) async {
    final cached = await _db.getSalesCallById(callId);
    if (cached == null) return;
    final merged = Map<String, dynamic>.from(cached)..addAll(salesCallBody);
    await _db.saveSalesCalls([merged]);
  }

  Future<SalesCall> saveConsultationRound({
    required String callId,
    required Map<String, dynamic> historyData,
    required Map<String, dynamic> salesCallBody,
  }) async {
    try {
      await addCallHistory(callId, historyData);
    } catch (e) {
      if (isNetworkConnectivityError(e)) {
        await _db.savePendingConsultation(
          callId: callId,
          historyData: historyData,
          salesCallBody: salesCallBody,
          includeHistory: true,
        );
        await _patchLocalSalesCallFromBody(callId, salesCallBody);
        throw OfflineException('오프라인 — 상담 내용이 저장되어 연결 시 자동 전송됩니다.');
      }
      rethrow;
    }
    try {
      return await updateCall(callId, salesCallBody);
    } catch (e) {
      if (isNetworkConnectivityError(e)) {
        // 이력은 이미 서버에 들어감 — 상태 업데이트만 큐잉.
        await _db.savePendingConsultation(
          callId: callId,
          historyData: historyData,
          salesCallBody: salesCallBody,
          includeHistory: false,
        );
        await _patchLocalSalesCallFromBody(callId, salesCallBody);
        throw OfflineException('오프라인 — 상담 내용이 저장되어 연결 시 자동 전송됩니다.');
      }
      rethrow;
    }
  }

  /// 오프라인 큐의 상담 저장분을 서버로 재전송.
  Future<int> syncPendingConsultations() async {
    final pendings = await _db.getPendingConsultations();
    if (pendings.isEmpty) return 0;

    var successCount = 0;
    for (final item in pendings) {
      final id = item['id'] as int;
      final callId = item['call_id'] as String;
      final historyData = item['history_data'] as Map<String, dynamic>;
      final body = item['sales_call_body'] as Map<String, dynamic>;
      final includeHistory = item['include_history'] as bool;
      try {
        if (includeHistory) {
          await addCallHistory(callId, historyData);
          // 다음 단계가 실패해 다시 보낼 때 이력이 또 쌓이지 않게 표시해 둔다.
          await _db.markPendingConsultationHistorySent(id);
        }
        await _client.from('sales_calls').update(body).eq('id', callId);
        await _db.deletePendingConsultation(id);
        successCount++;
      } catch (_) {
        // 여전히 오프라인이거나 데이터 오류 — 다음 동기화 때 재시도.
      }
    }
    return successCount;
  }

  /// 해당 일자(`next_scheduled_date`)에 이미 잡혀 있는 미종료 팔로우 건수.
  /// 홈 달력·날짜 팔로우와 동일하게 수주·미수주·단순문의·설계문의·기타는 제외한다.
  Future<int> countFollowUpsOnDate({
    required String ymd,
    String? excludeId,
  }) async {
    final endExclusive = _ymdPlusOneDay(ymd);
    try {
      var query = _client
          .from('sales_calls')
          .select('id')
          .gte('next_scheduled_date', ymd)
          .lt('next_scheduled_date', endExclusive)
          .not('status_id', 'in', kFollowClosedStatusIdsSql);
      final trimmedExclude = excludeId?.trim() ?? '';
      if (trimmedExclude.isNotEmpty) {
        query = query.neq('id', trimmedExclude);
      }
      final res = await query;
      return res.length;
    } catch (e) {
      if (isNetworkConnectivityError(e)) {
        throw ApiException('예정 건수를 확인하지 못했습니다. 네트워크 연결을 확인해 주세요.');
      }
      throw ApiException('예정 건수를 확인하지 못했습니다: $e');
    }
  }

  Future<TodayStats> fetchTodayStats() => fetchStatsForDate(todayYmdSeoul());

  Future<TodayStats> fetchStatsForDate(String ymdSeoul) async {
    return fetchStatsForDateRange(ymdSeoul, ymdSeoul);
  }

  Future<TodayStats> fetchStatsForDateRange(
    String fromYmd,
    String toYmdInclusive,
  ) async {
    try {
      // 행을 내려받아 세지 않고 서버에서 개수만 받는다 —
      // 한 번에 받는 행 수 제한(1,000행)에 걸려 숫자가 잘리지 않는다.
      PostgrestFilterBuilder<PostgrestList> inRange() => _client
          .from('sales_calls')
          .select('id')
          .gte('call_date', '$fromYmd 00:00:00')
          .lte('call_date', '$toYmdInclusive 23:59:59');
      final totalFuture = inRange().count(CountOption.exact);
      // 미완료 = 초기 단계(null·0)이면서 단순문의(4)가 아닌 건.
      final incompleteFuture = inRange()
          .or('call_stage.is.null,call_stage.eq.0')
          .or('status_id.is.null,status_id.neq.4')
          .count(CountOption.exact);
      final total = (await totalFuture).count;
      final incomplete = (await incompleteFuture).count;
      return TodayStats.fromJson({
        'today_count': total,
        'incomplete_count': incomplete,
        'completed_today': total - incomplete,
      });
    } catch (e) {
      if (e is ApiException) rethrow;
      if (isNetworkConnectivityError(e)) {
        throw ApiException('통계를 불러오지 못했습니다. 네트워크 연결을 확인해 주세요.');
      }
      throw ApiException('통계 데이터를 불러오는데 실패했습니다: $e');
    }
  }

  /// 홈 미통화 배지·담당자 집계용 **경량** 조회 — 요약에 필요한 컬럼만.
  /// 조인·call_history·로컬 DB upsert 없음. `isMissed` 판정 컬럼과
  /// 접수일([call_date]·[call_time]·[created_at]), 담당 표시([assigned_to]·[region_name])만 내려받는다.
  Future<List<SalesCall>> fetchPendingUncalledLite({
    required String fromYmd,
  }) async {
    const cols =
        'id, call_date, call_time, created_at, status_id, call_stage, '
        'assigned_to, region_name';
    try {
      final merged = <SalesCall>[];
      var offset = 0;
      while (true) {
        final res = await _client
            .from('sales_calls')
            .select(cols)
            .gte('call_date', '$fromYmd 00:00:00')
            .neq('status_id', 4)
            // isMissed의 초기 단계만 — 60일치 전체 대신 미통화만 받는다.
            // call_stage는 정수 칸이라 초기 단계는 null·0 뿐이다 ('' 비교는 22P02 오류).
            .or('call_stage.is.null,call_stage.eq.0')
            .order('created_at', ascending: false)
            .range(offset, offset + postgrestMaxPageSize - 1);
        merged.addAll(parseSalesCallList(res).where((c) => c.isMissed));
        if (res.length < postgrestMaxPageSize) break;
        offset += postgrestMaxPageSize;
      }
      return merged;
    } catch (e) {
      if (isNetworkConnectivityError(e)) {
        throw ApiException('미통화 현황을 불러오지 못했습니다. 네트워크 연결을 확인해 주세요.');
      }
      throw ApiException('미통화 현황을 불러오는데 실패했습니다: $e');
    }
  }

  /// 같은 번호로 이미 접수된 최근 건.
  Future<List<SalesCall>> findCallsByPhone(
    String phone, {
    int limit = 5,
  }) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 8) return const [];
    return searchCalls(digits, limit: limit);
  }

  Future<List<SalesCall>> searchCalls(String query, {int limit = 50}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];

    try {
      // 「(주)대한」처럼 괄호·쉼표가 든 검색어도 되도록 값을 따옴표로 감싼다.
      String like(String value) {
        final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
        return '"%$escaped%"';
      }

      final q = like(trimmed);
      final orParts = <String>[
        'customer_name.ilike.$q',
        'inquiry_content.ilike.$q',
        'region_sido.ilike.$q',
        'region_name.ilike.$q',
      ];
      for (final phonePattern in phoneSearchPatterns(trimmed)) {
        orParts.add('customer_phone.ilike.${like(phonePattern)}');
      }

      final res = await _client
          .from('sales_calls')
          .select(_listSelect)
          .or(orParts.join(','))
          .order('created_at', ascending: false)
          .limit(limit);

      final overrides = await _prepareListFetchContext();
      final parsed = parseSalesCallList(res);
      return applyCallDisplayOverrides(parsed, overrides, DateTime.now());
    } catch (e) {
      throw ApiException('검색 중 오류가 발생했습니다: $e');
    }
  }
}

String _ymdPlusOneDay(String ymd) {
  final parts = ymd.split('-');
  if (parts.length != 3) return ymd;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return ymd;
  final next = DateTime(y, m, d).add(const Duration(days: 1));
  return '${next.year}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
}
