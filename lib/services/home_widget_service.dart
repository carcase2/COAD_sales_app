import 'dart:async';

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/data/sales_call_consultation.dart';
import 'package:coad_customer_calls/features/home/home_providers.dart'
    show pendingUncalledLookbackDays;
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:home_widget/home_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 휴대폰 홈 화면 위젯 「내 담당 현장」 — 숫자를 구해 위젯에 넘긴다.
///
/// 숫자 기준 (위젯 네이티브 코드 `CoadStatsWidget`도 같은 조건으로 직접 센다):
/// - 진행 중: `status_id = 1`(미결정)인 내 담당 현장 전체 (접수일 무관)
/// - 미통화: 최근 [pendingUncalledLookbackDays]일 접수 중 초기 단계(null·0)·단순문의(4) 아님
/// - 금일 팔로우: 오늘 `next_scheduled_date`, 종료 상태 제외 (남은 건)
/// - 금일 접수: 오늘 `call_date`
///
/// 「내 담당」은 DB `assigned_to` = 로그인 이름. 내 담당 진행 중·미통화가 모두 0이면
/// (관리자·고객지원 등) 팀 전체 숫자를 보여 준다.
/// 임시 담당(`temp_manager_overrides`)은 화면 표시용이라 위젯 숫자에는 넣지 않는다.
class HomeWidgetService {
  HomeWidgetService._();

  /// iOS App Group — 앱과 위젯 확장이 숫자를 나눠 갖는 곳.
  static const String appGroupId = 'group.com.coad.coadCustomerCalls';

  /// iOS 위젯 `kind` (Swift `CoadStatsWidget.kind`).
  static const String iosWidgetKind = 'CoadStatsWidget';

  /// Android `AppWidgetProvider` 클래스 전체 이름.
  static const String androidProvider =
      'com.coad.customer_calls.CoadStatsWidgetProvider';

  /// 위젯을 눌러 앱이 열릴 때 오는 주소의 `target` 값 — 숫자마다 해당 목록.
  static const String targetOpen = 'open';
  static const String targetUncalled = 'uncalled';
  static const String targetFollow = 'follow';
  static const String targetIntake = 'intake';
  static const Set<String> listTargets = {
    targetOpen,
    targetUncalled,
    targetFollow,
    targetIntake,
  };

  static const String kLoggedIn = 'w_logged_in';
  static const String kUserName = 'w_user_name';
  static const String kScope = 'w_scope';
  static const String kOpenTotal = 'w_open_total';
  static const String kUncalled = 'w_uncalled';
  static const String kFollowToday = 'w_follow_today';
  static const String kIntakeToday = 'w_intake_today';
  static const String kUpdatedAt = 'w_updated_at';
  static const String kSupabaseUrl = 'w_sb_url';
  static const String kSupabaseKey = 'w_sb_key';

  static bool _initialized = false;
  static Future<void>? _inFlight;
  static DateTime? _lastPushAt;

  /// 앱 시작 직후 한 번.
  static Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    if (!_supported) return;
    try {
      await HomeWidget.setAppGroupId(appGroupId);
    } catch (e) {
      debugPrint('홈 위젯 App Group 설정 실패: $e');
    }
  }

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// 로그인 사용자 기준 숫자를 다시 세어 위젯에 넘긴다.
  /// [minInterval] 안에 이미 넘겼으면 건너뛴다 (앱 복귀가 잦을 때 네트워크 절약).
  static Future<void> refresh({
    required String? userName,
    Duration minInterval = Duration.zero,
  }) {
    if (!_supported) return Future.value();
    final last = _lastPushAt;
    if (minInterval > Duration.zero &&
        last != null &&
        DateTime.now().difference(last) < minInterval) {
      return Future.value();
    }
    return _inFlight ??= _refresh(userName).whenComplete(() {
      _inFlight = null;
    });
  }

  static Future<void> _refresh(String? userName) async {
    await init();
    final name = userName?.trim() ?? '';
    if (name.isEmpty) {
      await showLoggedOut();
      return;
    }
    try {
      final stats = await fetchStats(Supabase.instance.client, name);
      await _save({
        kLoggedIn: true,
        kUserName: name,
        kScope: stats.scope.name,
        kOpenTotal: '${stats.openTotal}',
        kUncalled: '${stats.uncalled}',
        kFollowToday: '${stats.followToday}',
        kIntakeToday: '${stats.intakeToday}',
        kUpdatedAt: '${DateTime.now().millisecondsSinceEpoch}',
        // 위젯이 앱 없이 스스로 다시 셀 때 쓴다 (앱에 이미 들어 있는 공개 anon 키).
        kSupabaseUrl: _supabaseUrl,
        kSupabaseKey: _supabaseKey,
      });
      _lastPushAt = DateTime.now();
      await _updateWidget();
    } catch (e) {
      // 네트워크 오류면 이전 숫자를 그대로 둔다.
      debugPrint('홈 위젯 숫자 갱신 실패: $e');
    }
  }

  /// 로그아웃 — 위젯에 「로그인 필요」.
  static Future<void> showLoggedOut() async {
    if (!_supported) return;
    await init();
    try {
      await _save({
        kLoggedIn: false,
        kUserName: '',
        kOpenTotal: '',
        kUncalled: '',
        kFollowToday: '',
        kIntakeToday: '',
        kUpdatedAt: '',
      });
      _lastPushAt = null;
      await _updateWidget();
    } catch (e) {
      debugPrint('홈 위젯 로그아웃 표시 실패: $e');
    }
  }

  static Future<void> _save(Map<String, Object> values) async {
    for (final e in values.entries) {
      await HomeWidget.saveWidgetData<Object>(e.key, e.value);
    }
  }

  static Future<void> _updateWidget() async {
    await HomeWidget.updateWidget(
      iOSName: iosWidgetKind,
      qualifiedAndroidName: androidProvider,
    );
  }

  static String get _supabaseUrl =>
      dotenv.env['NEXT_PUBLIC_SUPABASE_URL'] ??
      dotenv.env['SUPABASE_URL'] ??
      '';

  static String get _supabaseKey =>
      dotenv.env['NEXT_PUBLIC_SUPABASE_ANON_KEY'] ??
      dotenv.env['NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY'] ??
      dotenv.env['SUPABASE_ANON_KEY'] ??
      '';

  /// 서버에서 개수만 받아 센다 (행을 내려받지 않음).
  static Future<HomeWidgetStats> fetchStats(
    SupabaseClient client,
    String userName, {
    String? todayYmd,
  }) async {
    final today = todayYmd ?? todayYmdSeoul();
    final mine = await _countAll(client, today, assignee: userName);
    if (mine.openTotal > 0 || mine.uncalled > 0) {
      return mine.withScope(HomeWidgetScope.mine);
    }
    final team = await _countAll(client, today);
    return team.withScope(HomeWidgetScope.team);
  }

  static Future<HomeWidgetStats> _countAll(
    SupabaseClient client,
    String today, {
    String? assignee,
  }) async {
    PostgrestFilterBuilder<PostgrestList> base() {
      final q = client.from('sales_calls').select('id');
      return assignee == null ? q : q.eq('assigned_to', assignee);
    }

    final tomorrow = addDaysToYmd(today, 1);
    final uncalledFrom = addDaysToYmd(today, -pendingUncalledLookbackDays);
    final results = await Future.wait([
      base().eq('status_id', 1).count(CountOption.exact),
      base()
          .gte('call_date', uncalledFrom)
          .neq('status_id', 4)
          .or('call_stage.is.null,call_stage.eq.0')
          .count(CountOption.exact),
      base()
          .gte('next_scheduled_date', today)
          .lt('next_scheduled_date', tomorrow)
          .not('status_id', 'in', kFollowClosedStatusIdsSql)
          .count(CountOption.exact),
      base()
          .gte('call_date', today)
          .lt('call_date', tomorrow)
          .count(CountOption.exact),
    ]);
    return HomeWidgetStats(
      scope: HomeWidgetScope.mine,
      openTotal: results[0].count,
      uncalled: results[1].count,
      followToday: results[2].count,
      intakeToday: results[3].count,
    );
  }

  /// 위젯 주소의 `scope=team` — 팀 전체 숫자를 보고 누른 것.
  static bool isTeamUri(Uri? uri) => uri?.queryParameters['scope'] == 'team';

  /// 위젯을 눌러 앱이 열렸을 때 — `target` 값 (없으면 null).
  static String? targetFromUri(Uri? uri) {
    if (uri == null) return null;
    final t = uri.queryParameters['target']?.trim();
    if (t != null && t.isNotEmpty) return t;
    if (uri.host.isNotEmpty) return uri.host;
    return null;
  }
}

enum HomeWidgetScope { mine, team }

@immutable
class HomeWidgetStats {
  const HomeWidgetStats({
    required this.scope,
    required this.openTotal,
    required this.uncalled,
    required this.followToday,
    required this.intakeToday,
  });

  final HomeWidgetScope scope;
  final int openTotal;
  final int uncalled;
  final int followToday;
  final int intakeToday;

  HomeWidgetStats withScope(HomeWidgetScope s) => HomeWidgetStats(
    scope: s,
    openTotal: openTotal,
    uncalled: uncalled,
    followToday: followToday,
    intakeToday: intakeToday,
  );
}
