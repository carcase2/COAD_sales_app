import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/admin_permissions.dart';
import 'package:coad_customer_calls/core/utils/business_card_permissions.dart';
import 'package:coad_customer_calls/core/utils/search_words.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/business_license.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

export 'package:coad_customer_calls/models/business_license.dart';

/// 사업자등록증 보관함 권한은 명함 수첩과 같다.
bool canAccessBusinessLicenses(AppUser? user) => canAccessBusinessCards(user);

bool canViewBusinessLicense(AppUser? user, BusinessLicense l) {
  if (user == null) return false;
  if (isAppAdmin(user) || l.createdBy == user.id) return true;
  return !l.isPrivate;
}

bool canEditBusinessLicense(AppUser? user, BusinessLicense l) {
  if (user == null) return false;
  return isAppAdmin(user) || l.createdBy == user.id;
}

class BusinessLicenseRepository {
  BusinessLicenseRepository({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;
  static const pageSize = 30;
  static const _table = 'business_licenses';

  void _assertAccess(AppUser user) {
    if (!canAccessBusinessLicenses(user)) {
      throw ApiException('사업자등록증 보관함 권한이 없습니다.');
    }
  }

  dynamic _filters(
    dynamic q, {
    required AppUser user,
    required BusinessLicenseListFilter filter,
    required String query,
  }) {
    var r = q.isFilter('deleted_at', null);
    if (!isAppAdmin(user)) {
      r = r.or('visibility.eq.team,created_by.eq.${user.id}');
    }
    if (filter == BusinessLicenseListFilter.mine) {
      r = r.eq('created_by', user.id);
    }
    if (filter == BusinessLicenseListFilter.inactive) {
      r = r.inFilter('nts_status', const ['suspended', 'closed']);
    }
    final words = searchQueryWords(query)
        .map((w) => w.toLowerCase().replaceAll(RegExp(r'[,()%]'), ''))
        .where((w) => w.isNotEmpty);
    for (final w in words) {
      r = r.ilike('search_text', '%$w%');
    }
    return r;
  }

  Future<({List<BusinessLicense> items, bool hasMore})> list({
    required AppUser user,
    String query = '',
    BusinessLicenseListFilter filter = BusinessLicenseListFilter.all,
    int offset = 0,
    int limit = pageSize,
  }) async {
    _assertAccess(user);
    final rows = await (_filters(
      _client.from(_table).select(),
      user: user,
      filter: filter,
      query: query,
    )).order('updated_at', ascending: false).range(offset, offset + limit - 1);
    final list = List<Map<String, dynamic>>.from(rows as List);
    return (
      items: [
        for (final r in list)
          if (canViewBusinessLicense(user, BusinessLicense.fromJson(r)))
            BusinessLicense.fromJson(r),
      ],
      hasMore: list.length >= limit,
    );
  }

  Future<Map<BusinessLicenseListFilter, int>> countByFilter({
    required AppUser user,
    String query = '',
  }) async {
    if (!canAccessBusinessLicenses(user)) return const {};
    final out = <BusinessLicenseListFilter, int>{};
    await Future.wait([
      for (final f in BusinessLicenseListFilter.values)
        () async {
          try {
            out[f] =
                await (_filters(
                      _client.from(_table).count(CountOption.exact),
                      user: user,
                      filter: f,
                      query: query,
                    ))
                    as int;
          } catch (_) {}
        }(),
    ]);
    return out;
  }

  Future<BusinessLicense> getById({
    required AppUser user,
    required String id,
  }) async {
    _assertAccess(user);
    final row = await _client
        .from(_table)
        .select()
        .eq('id', id)
        .isFilter('deleted_at', null)
        .maybeSingle();
    if (row == null) throw ApiException('사업자등록증을 찾지 못했습니다.');
    final l = BusinessLicense.fromJson(row);
    if (!canViewBusinessLicense(user, l)) {
      throw ApiException('이 사업자등록증을 볼 권한이 없습니다.');
    }
    return l;
  }

  /// 같은 사업자등록번호로 이미 저장된 것 (지운 것 제외)
  Future<BusinessLicense?> findByBizNo(String bizNo) async {
    final d = licenseBizNoDigits(bizNo);
    if (d.length != 10) return null;
    final row = await _client
        .from(_table)
        .select()
        .eq('biz_no', d)
        .isFilter('deleted_at', null)
        .maybeSingle();
    return row == null ? null : BusinessLicense.fromJson(row);
  }

  Future<BusinessLicense> create({
    required AppUser user,
    required BusinessLicense draft,
  }) async {
    _assertAccess(user);
    final row = await _client
        .from(_table)
        .insert(draft.toInsertJson(userId: user.id, userName: user.name))
        .select()
        .single();
    return BusinessLicense.fromJson(row);
  }

  Future<BusinessLicense> update({
    required AppUser user,
    required BusinessLicense license,
  }) async {
    final current = await getById(user: user, id: license.id);
    if (!canEditBusinessLicense(user, current)) {
      throw ApiException('이 사업자등록증을 고칠 권한이 없습니다.');
    }
    final row = await _client
        .from(_table)
        .update(license.toUpdateJson(userId: user.id, userName: user.name))
        .eq('id', license.id)
        .isFilter('deleted_at', null)
        .select()
        .single();
    return BusinessLicense.fromJson(row);
  }

  /// 국세청에 지금 다시 조회해 저장하고, 결과를 반영한 것을 돌려준다.
  /// (새로 넣거나 번호를 바꾸면 서버가 자동으로 조회하고, 매주 월요일에도 전체를 다시 본다)
  Future<BusinessLicense> recheckNts(BusinessLicense license) async {
    if (license.id.isEmpty || licenseBizNoDigits(license.bizNo).length != 10) {
      throw ApiException('사업자등록번호 10자리가 있어야 조회할 수 있습니다.');
    }
    final res = await _client.functions.invoke(
      'check-business-status',
      body: {
        'ids': [license.id],
      },
    );
    final data = res.data;
    final items = data is Map ? data['items'] : null;
    if (items is! List || items.isEmpty) {
      final err = data is Map ? data['error'] : null;
      throw ApiException(err == null ? '국세청 조회 결과가 없습니다.' : '국세청 조회 실패: $err');
    }
    return license.withNts(Map<String, dynamic>.from(items.first as Map));
  }

  Future<void> softDelete({
    required AppUser user,
    required BusinessLicense license,
  }) async {
    final current = await getById(user: user, id: license.id);
    if (!canEditBusinessLicense(user, current)) {
      throw ApiException('이 사업자등록증을 지울 권한이 없습니다.');
    }
    await _client
        .from(_table)
        .update({
          'deleted_at': DateTime.now().toUtc().toIso8601String(),
          'updated_by': user.id,
          'updated_by_name': user.name,
        })
        .eq('id', license.id);
  }
}
