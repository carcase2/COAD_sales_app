import 'dart:async';

import 'package:coad_customer_calls/core/constants/app_meta.dart';
import 'package:coad_customer_calls/core/utils/admin_permissions.dart';
import 'package:coad_customer_calls/features/assistant/assistant_sheet.dart';
import 'package:coad_customer_calls/core/utils/business_card_permissions.dart';
import 'package:coad_customer_calls/core/utils/mail_permissions.dart';
import 'package:coad_customer_calls/core/utils/support_permissions.dart';
import 'package:coad_customer_calls/core/utils/gosu_permissions.dart';
import 'package:coad_customer_calls/core/utils/work_permissions.dart';
import 'package:coad_customer_calls/features/work/work_requests_screen.dart';
import 'package:coad_customer_calls/features/work/work_tasks_screen.dart';
import 'package:coad_customer_calls/core/utils/mes_permissions.dart';
import 'package:coad_customer_calls/data/mes_repository.dart';
import 'package:coad_customer_calls/features/mes/mes_home_screen.dart';
import 'package:coad_customer_calls/features/mes/mes_calendar_screen.dart';
import 'package:coad_customer_calls/features/mes/mes_install_screen.dart';
import 'package:coad_customer_calls/features/mes/mes_payments_screen.dart';
import 'package:coad_customer_calls/features/mes/mes_order_screen.dart';
import 'package:coad_customer_calls/features/mail/mail_hub_screen.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/schedule_branch.dart';
import 'package:coad_customer_calls/core/utils/schedule_permissions.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/core/widgets/ux_onboarding_sheet.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_providers.dart';
import 'package:coad_customer_calls/features/general_schedule/general_schedule_screen.dart';
import 'package:coad_customer_calls/features/home/home_hub_screen.dart';
import 'package:coad_customer_calls/features/home/home_navigation.dart';
import 'package:coad_customer_calls/features/home/home_providers.dart';
import 'package:coad_customer_calls/features/home/sales_today_desk.dart';
import 'package:coad_customer_calls/features/issuance/issuance_helpers.dart';
import 'package:coad_customer_calls/features/issuance/issuance_request_provider.dart';
import 'package:coad_customer_calls/features/issuance/issuance_request_screen.dart';
import 'package:coad_customer_calls/features/issuance/issuance_theme.dart';
import 'package:coad_customer_calls/features/quoter/quoter_hub_screen.dart';
import 'package:coad_customer_calls/features/quoter/quoter_providers.dart';
import 'package:coad_customer_calls/features/business_cards/business_book_screen.dart';
import 'package:coad_customer_calls/features/customer_support/customer_support_hub_screen.dart';
import 'package:coad_customer_calls/features/customer_support/reception_create_host_screen.dart';
import 'package:coad_customer_calls/features/customer_support/reception_kind_sheet.dart';
import 'package:coad_customer_calls/features/customer_support/support_due_schedule.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_reminders.dart';
import 'package:coad_customer_calls/features/checksheet/checksheet_search_screen.dart';
import 'package:coad_customer_calls/data/checksheet_archive_repository.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_hub_screen.dart';
import 'package:coad_customer_calls/features/sales_calls/sales_call_list_screen.dart';
import 'package:coad_customer_calls/features/sales_calls/sales_call_search_delegate.dart';
import 'package:coad_customer_calls/features/settings/app_usage_hub_screen.dart';
import 'package:coad_customer_calls/features/settings/settings_screen.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:coad_customer_calls/navigation/app_menu.dart';
import 'package:coad_customer_calls/navigation/app_menu_drawer.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/providers/app_update_provider.dart';
import 'package:coad_customer_calls/services/app_update_service.dart';
import 'package:coad_customer_calls/services/home_widget_service.dart';
import 'package:coad_customer_calls/services/notification_service.dart';
import 'package:coad_customer_calls/services/usage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_calendar/table_calendar.dart';

class MainTabScreen extends ConsumerStatefulWidget {
  const MainTabScreen({super.key});

  @override
  ConsumerState<MainTabScreen> createState() => _MainTabScreenState();
}

class _MainTabScreenState extends ConsumerState<MainTabScreen>
    with WidgetsBindingObserver {
  // IndexedStack 본문 탭 (접수·더보기는 네비 전용)
  static const int _homeTabIndex = 0;
  static const int _issuanceTabIndex = 1;
  static const int _quoterTabIndex = 2;
  static const int _generalScheduleTabIndex = 3;
  static const int _daeguScheduleTabIndex = 4;

  // 하단 네비: 홈 · 접수 · 발급 · 견적 · (본사일반?) · (대구지사?) · 더보기
  // 일정 탭은 권한에 따라 동적으로 붙으며, 고정 인덱스는 0~3만 사용한다.
  static const int _navHomeIndex = 0;
  static const int _navReceptionIndex = 1;
  static const int _navIssuanceIndex = 2;
  static const int _navQuoterIndex = 3;
  static const int _navScheduleBaseIndex = 4;
  int _currentIndex = 0;
  int _navSelectedIndex = _navHomeIndex;
  final Set<int> _loadedIndices = {0}; // 초기에 로드할 인덱스 (홈)
  ScheduleBranch _lastScheduleBranch = ScheduleBranch.headOffice;

  /// 홈에서 연속 뒤로가기 시 앱 종료(스낵바 안내 후 2초 이내 재입력)
  DateTime? _lastBackExitHintAt;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  RealtimeChannel? _issuanceCompletionWatchChannel;
  Timer? _issuanceCompletionDebounce;
  StreamSubscription<Uri?>? _homeWidgetClickSub;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startHomeWidgetBridge();
    // 1. Handle deep link if app was opened via notification (Cold Start)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      unawaited(NotificationService.handleInitialMessage());
      await AppUpdateService.checkAndUpdateIfNeeded(
        context,
        promptOptionalUpdate: false,
      );
      if (mounted) {
        ref.invalidate(appUpdateStatusProvider);
        await ref.read(appUpdateStatusProvider.future);
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (!mounted) return;
        unawaited(showUxOnboardingIfNeeded(context, ref));
      });
    });

    // 흐름 프리페치 후 여유 있을 때 처리할 미통화·발급 감시 (첫 화면 네트워크 혼잡 완화)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (!mounted) return;
        unawaited(ref.read(hubPendingUncalledSummaryProvider.future));
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (!mounted) return;
        _startIssuanceCompletionWatcher();
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 홈 첫 조회와 겹치지 않게 — 알림 예약은 급하지 않다.
      Future<void>.delayed(const Duration(seconds: 5), () {
        if (!mounted) return;
        unawaited(refreshSupportDueReminders(ref));
        unawaited(refreshGosuSiteReminders(ref));
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (!mounted) return;
        ref.read(issuanceBadgeLoadEnabledProvider.notifier).state = true;
      });
    });

    // 유휴 시 견적 단가 프리페치 — 견적 탭 첫 진입 체감 단축.
    // 홈 첫 조회가 끝난 뒤로 미룬다 (동시 요청이 몰리면 홈 숫자가 늦게 뜬다).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(seconds: 6), () {
        if (!mounted) return;
        unawaited(ref.read(shutterPricesFutureProvider.future));
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(refreshPendingSyncCount(ref, autoSync: true));
    });

    // 2. Sync FCM token with Supabase for the current user
    final user = ref.read(authControllerProvider);
    if (user != null) {
      unawaited(NotificationService.updateTokenInSupabase(user.id));
      NotificationService.listenToTokenRefresh(user.id);
      _trackAppOpen(user);
    }
  }

  /// 휴대폰 홈 화면 위젯 — 눌러서 열렸는지 확인하고, 숫자를 다시 넘긴다.
  void _startHomeWidgetBridge() {
    unawaited(() async {
      await HomeWidgetService.init();
      try {
        final uri = await HomeWidget.initiallyLaunchedFromHomeWidget();
        _onHomeWidgetLaunch(uri);
      } catch (e) {
        debugPrint('홈 위젯 시작 주소 확인 실패: $e');
      }
    }());
    try {
      _homeWidgetClickSub = HomeWidget.widgetClicked.listen(
        _onHomeWidgetLaunch,
        onError: (Object e) => debugPrint('홈 위젯 클릭 수신 실패: $e'),
      );
    } catch (e) {
      debugPrint('홈 위젯 클릭 구독 실패: $e');
    }
    // 홈 첫 조회와 겹치지 않게 조금 뒤에 센다.
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      _refreshHomeWidget();
    });
  }

  void _refreshHomeWidget({Duration minInterval = Duration.zero}) {
    unawaited(
      HomeWidgetService.refresh(
        userName: ref.read(authControllerProvider)?.name,
        minInterval: minInterval,
      ),
    );
  }

  void _onHomeWidgetLaunch(Uri? uri) {
    if (uri == null || !mounted) return;
    final target = HomeWidgetService.targetFromUri(uri);
    // 「로그인 필요」 등 목록이 없는 곳을 누르면 앱만 연다.
    if (target == null || !HomeWidgetService.listTargets.contains(target)) {
      return;
    }
    ref.read(pendingHomeWidgetLaunchProvider.notifier).state = (
      target: target,
      mine: !HomeWidgetService.isTeamUri(uri),
    );
    ref.read(requestSelectHomeTabTickProvider.notifier).state++;
  }

  void _trackAppOpen(AppUser user) {
    unawaited(UsageService.recordAppOpen(userId: user.id, userName: user.name));
  }

  void _trackTab(AppUser? user, String tabKey) {
    if (user == null) return;
    unawaited(
      UsageService.recordTab(
        userId: user.id,
        userName: user.name,
        tabKey: tabKey,
      ),
    );
  }

  DateTime? _lastResumeRefreshAt;
  String _lastSeenTodayYmd = todayYmdSeoul();

  /// 앱을 켜 둔 채 날이 바뀌었으면 홈의 「금일」을 새 날짜로 옮긴다.
  /// 지난 날짜를 일부러 보고 있던 경우는 그대로 둔다.
  void _rollHomeToTodayIfDayChanged() {
    final today = todayYmdSeoul();
    final previous = _lastSeenTodayYmd;
    if (today == previous) return;
    _lastSeenTodayYmd = today;
    String anchorFor(String ymd) => switch (ref.read(homeHubNavStepProvider)) {
      HubNavStep.day => ymd,
      HubNavStep.week => seoulWeekRangeContaining(ymd).$1,
      HubNavStep.month => firstDayOfMonthYmd(ymd),
    };
    final anchor = ref.read(homeHubFlowAnchorYmdProvider.notifier);
    if (anchor.state == previous || anchor.state == anchorFor(previous)) {
      anchor.state = anchorFor(today);
    }
    invalidateHomeSalesCaches(ref.invalidate);
    ref.invalidate(salesTodayDeskProvider);
  }

  /// 일정 알림을 눌렀을 때 위에 열린 화면을 닫아 일정 탭이 보이게 한다.
  /// 작성 중일 수 있는 화면(뒤로가기 확인이 걸린 화면·접수 등록)은 닫지 않고 안내만 한다.
  void _revealMainTabForSchedule() {
    var blocked = false;
    Navigator.of(context).popUntil((route) {
      if (route.isFirst) return true;
      final name = route.settings.name;
      blocked =
          route.popDisposition == RoutePopDisposition.doNotPop ||
          name == kSalesCallCreateRouteName ||
          name == kGosuCallCreateRouteName ||
          name == kReceptionCreateRouteName;
      return blocked;
    });
    if (!blocked) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('열려 있는 화면을 닫으면 일정이 보입니다.')),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _rollHomeToTodayIfDayChanged();
      unawaited(NotificationService.onAppResumed());
      final user = ref.read(authControllerProvider);
      if (user != null) {
        unawaited(NotificationService.updateTokenInSupabase(user.id));
        _trackAppOpen(user);
      }
      unawaited(refreshPendingSyncCount(ref, autoSync: true));
      // 고객 전화 때마다 앱을 오가므로, 아래 조회는 2분에 한 번만 한다.
      final now = DateTime.now();
      final last = _lastResumeRefreshAt;
      if (last != null && now.difference(last) < const Duration(minutes: 2)) {
        return;
      }
      _lastResumeRefreshAt = now;
      unawaited(refreshSupportDueReminders(ref));
      unawaited(refreshGosuSiteReminders(ref));
      _refreshHomeWidget(minInterval: const Duration(minutes: 1));
      ref.invalidate(appUpdateStatusProvider);
      if (mounted) {
        unawaited(() async {
          await ref.read(appUpdateStatusProvider.future);
          if (!mounted) return;
          await AppUpdateService.checkWhileInUse(context);
        }());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _homeWidgetClickSub?.cancel();
    _issuanceCompletionDebounce?.cancel();
    final channel = _issuanceCompletionWatchChannel;
    if (channel != null) {
      Supabase.instance.client.removeChannel(channel);
      _issuanceCompletionWatchChannel = null;
    }
    super.dispose();
  }

  /// 시작 시에는 실시간 구독만 건다. 발급 1년치 전체 조회(수백 KB)는 발급 탭을
  /// 처음 열 때 한 번 — 다른 탭에서는 배지만, 알림은 원격 푸시가 맡는다.
  void _startIssuanceCompletionWatcher() {
    _issuanceCompletionWatchChannel?.unsubscribe();
    _issuanceCompletionWatchChannel = Supabase.instance.client
        .channel('issuance-completion-watch')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'tax_invoices',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'tax_invoices',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'performance_bonds',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'performance_bonds',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'tax_invoice_issues',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'tax_invoice_issues',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'performance_bond_issues',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'performance_bond_issues',
          callback: (_) => _scheduleIssuanceWatchCheck(),
        )
        .subscribe();
  }

  void _scheduleIssuanceWatchCheck() {
    _issuanceCompletionDebounce?.cancel();
    // 연속 DB 이벤트 배치 — 500ms보다 길게 잡아 전체 refetch 폭주 완화.
    _issuanceCompletionDebounce = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      unawaited(_runIssuanceWatchCheck());
    });
  }

  Future<void> _runIssuanceWatchCheck() async {
    final onIssuanceTab = _currentIndex == _issuanceTabIndex;
    if (onIssuanceTab) {
      // 발급 탭: 캐시 무효화만 — 구독 중 위젯이 한 번 재조회. 강제 이중 fetch 없음.
      invalidateIssuanceCore(ref);
      await _checkIssuanceRequestAndNotify();
    } else {
      // 다른 탭: 경량 배지만. 전체 목록 refetch·로컬 알림 스캔은 생략
      // (원격 푸시/FCM이 알림 담당, 배지로 건수 반영).
      invalidateIssuanceBadgeOnly(ref);
    }
  }

  Future<void> _checkIssuanceRequestAndNotify() async {
    try {
      final prefs = ref.read(appDependenciesProvider).prefs;
      const initKey = 'issuance_request_watch_initialized_v1';
      const seenKey = 'issuance_request_seen_keys_v1';

      final pending = await Future.wait([
        ref.read(issuanceRequestRowsProvider(IssuanceDomain.taxInvoice).future),
        ref.read(
          issuanceRequestRowsProvider(IssuanceDomain.performanceBond).future,
        ),
      ]);
      final allPending = [...pending[0], ...pending[1]];

      String rowKey(IssuanceRequestRow row) {
        final masterId = (row.master['id'] ?? '').toString();
        final issueId = (row.issue?['id'] ?? '').toString();
        return '${row.domain.name}:$masterId:$issueId';
      }

      final currentKeys = allPending.map(rowKey).toSet();
      final seenKeys = (prefs.getStringList(seenKey) ?? const <String>[])
          .toSet();
      final initialized = prefs.getBool(initKey) ?? false;

      if (!initialized) {
        await prefs.setBool(initKey, true);
        await prefs.setStringList(seenKey, currentKeys.toList());
        return;
      }

      final newKeys = currentKeys.difference(seenKeys);
      if (newKeys.isEmpty) return;

      final user = ref.read(authControllerProvider);
      final isAdmin = isAppAdmin(user);

      for (final row in allPending) {
        final key = rowKey(row);
        if (!newKeys.contains(key)) continue;
        if (!isAdmin && !issuanceIsOwnRequest(row, user?.name)) continue;
        final isTax = row.domain == IssuanceDomain.taxInvoice;
        final isUrgent = isTax && (row.issue?['is_urgent'] ?? false) == true;
        final statusRaw = (row.master['status'] ?? '').toString().toLowerCase();
        final isPartialFollowUp =
            isTax && statusRaw == 'in_progress' && row.issue != null;
        final issuePct = row.issue?['percentage'];
        final pct = issuePct is num
            ? issuePct.toDouble()
            : double.tryParse('$issuePct');
        final name = isTax
            ? (row.master['customer_name'] ?? '요청 건').toString()
            : (row.master['company_name'] ?? row.master['bond_type'] ?? '요청 건')
                  .toString();
        final urgentPrefix = isUrgent ? '🚨 [긴급] ' : '';
        final partialLabel = isPartialFollowUp ? ' 부분' : '';
        final title =
            '$urgentPrefix${isTax ? '세금계산서' : '이행증권'}$partialLabel 발급요청';
        final body = isPartialFollowUp && pct != null
            ? '$name · ${pct.round()}% 발급요청이 등록되었습니다.'
            : '$name 건의 발급요청이 등록되었습니다.';
        await NotificationService.showIssuanceRequestAlert(
          title: title,
          body: body,
          domain: row.domain,
          masterId: (row.master['id'] ?? '').toString(),
          issueId: (row.issue?['id'] ?? '').toString(),
        );
      }

      final merged = seenKeys.union(currentKeys).toList();
      await prefs.setStringList(seenKey, merged);
    } catch (_) {
      // 감시 실패 시 UI 영향 없이 다음 주기에 재시도
    }
  }

  void _openHomeFlowToday() {
    ref.read(homeHubFlowResetTickProvider.notifier).state++;
    requestHomeHubSection(ref, HomeHubSection.flow);
    _selectHomeTab();
  }

  void _selectHomeTab() {
    if (_navSelectedIndex == _navHomeIndex && _currentIndex == _homeTabIndex) {
      return;
    }
    if (_currentIndex != _homeTabIndex) {
      ref.read(homeHubFlowResetTickProvider.notifier).state++;
    }
    setState(() {
      _navSelectedIndex = _navHomeIndex;
      _currentIndex = _homeTabIndex;
    });
    _trackTab(ref.read(authControllerProvider), 'home');
  }

  /// 홈 탭만 연다. 흐름 리셋은 호출 쪽에서 한 번만 한다.
  void _ensureHomeTabVisible() {
    if (_navSelectedIndex == _navHomeIndex && _currentIndex == _homeTabIndex) {
      return;
    }
    setState(() {
      _navSelectedIndex = _navHomeIndex;
      _currentIndex = _homeTabIndex;
    });
    _trackTab(ref.read(authControllerProvider), 'home');
  }

  void _selectIssuanceTab() {
    ref.read(issuanceBadgeLoadEnabledProvider.notifier).state = true;
    // 발급 탭 첫 진입 — 탭이 어차피 읽는 목록으로 새 발급요청 알림을 맞춘다.
    if (_loadedIndices.add(_issuanceTabIndex)) {
      unawaited(_checkIssuanceRequestAndNotify());
    }
    if (_navSelectedIndex == _navIssuanceIndex &&
        _currentIndex == _issuanceTabIndex) {
      return;
    }
    setState(() {
      _navSelectedIndex = _navIssuanceIndex;
      _currentIndex = _issuanceTabIndex;
      _loadedIndices.add(_issuanceTabIndex);
      _lastBackExitHintAt = null;
    });
    _trackTab(ref.read(authControllerProvider), 'issuance');
  }

  void _selectQuoterTab() {
    HapticFeedback.selectionClick();
    _loadedIndices.add(_quoterTabIndex);
    if (_navSelectedIndex == _navQuoterIndex &&
        _currentIndex == _quoterTabIndex) {
      return;
    }
    setState(() {
      _navSelectedIndex = _navQuoterIndex;
      _currentIndex = _quoterTabIndex;
      _loadedIndices.add(_quoterTabIndex);
      _lastBackExitHintAt = null;
    });
    _trackTab(ref.read(authControllerProvider), 'quoter');
  }

  bool _showGeneralScheduleInNav(AppUser? user) =>
      user != null && canAccessGeneralSchedule(user);

  bool _showDaeguScheduleInNav(AppUser? user) =>
      user != null && canAccessDaeguSchedule(user);

  /// 본사일반·대구지사는 하단 네비 「일정」 한 칸을 같이 쓴다.
  bool _showScheduleInNav(AppUser? user) =>
      _showGeneralScheduleInNav(user) || _showDaeguScheduleInNav(user);

  /// 홈(0) 접수(1) 발급(2) 견적(3) [일정] 더보기
  int _navMenuIndexFor(AppUser? user) =>
      _navScheduleBaseIndex + (_showScheduleInNav(user) ? 1 : 0);

  int? _navGeneralScheduleIndex(AppUser? user) {
    if (!_showGeneralScheduleInNav(user)) return null;
    return _navScheduleBaseIndex;
  }

  int? _navDaeguScheduleIndex(AppUser? user) {
    if (!_showDaeguScheduleInNav(user)) return null;
    return _navScheduleBaseIndex;
  }

  /// 「일정」 탭 — 마지막에 본 지사로 연다. 처음은 본사일반.
  void _selectScheduleTab() {
    final user = ref.read(authControllerProvider);
    final daegu =
        !_showGeneralScheduleInNav(user) ||
        (_lastScheduleBranch == ScheduleBranch.daegu &&
            _showDaeguScheduleInNav(user));
    if (daegu) {
      _selectDaeguScheduleTab();
    } else {
      _selectGeneralScheduleTab();
    }
  }

  void _syncNavFromCurrentTab() {
    final user = ref.read(authControllerProvider);
    setState(() {
      final generalNav = _navGeneralScheduleIndex(user);
      final daeguNav = _navDaeguScheduleIndex(user);
      _navSelectedIndex = switch (_currentIndex) {
        _issuanceTabIndex => _navIssuanceIndex,
        _quoterTabIndex => _navQuoterIndex,
        _generalScheduleTabIndex => generalNav ?? _navHomeIndex,
        _daeguScheduleTabIndex => daeguNav ?? _navHomeIndex,
        _ => _navHomeIndex,
      };
      if (_currentIndex == _generalScheduleTabIndex && generalNav == null) {
        _navSelectedIndex = _navHomeIndex;
        _currentIndex = _homeTabIndex;
      } else if (_currentIndex == _daeguScheduleTabIndex && daeguNav == null) {
        _navSelectedIndex = _navHomeIndex;
        _currentIndex = _homeTabIndex;
      }
    });
  }

  void _openMenuDrawer() {
    HapticFeedback.lightImpact();
    final user = ref.read(authControllerProvider);
    _trackTab(user, 'menu');
    setState(() => _navSelectedIndex = _navMenuIndexFor(user));
    _scaffoldKey.currentState?.openDrawer();
  }

  void _selectGeneralScheduleTab() {
    final user = ref.read(authControllerProvider);
    final navIndex = _navGeneralScheduleIndex(user);
    if (navIndex == null) {
      _selectHomeTab();
      return;
    }
    HapticFeedback.lightImpact();
    if (_navSelectedIndex == navIndex &&
        _currentIndex == _generalScheduleTabIndex) {
      return;
    }
    setState(() {
      _navSelectedIndex = navIndex;
      _currentIndex = _generalScheduleTabIndex;
      _loadedIndices.add(_generalScheduleTabIndex);
      _lastScheduleBranch = ScheduleBranch.headOffice;
      _lastBackExitHintAt = null;
    });
    _trackTab(user, ScheduleBranch.headOffice.usageTabKey);
  }

  void _selectDaeguScheduleTab() {
    final user = ref.read(authControllerProvider);
    final navIndex = _navDaeguScheduleIndex(user);
    if (navIndex == null) {
      _selectHomeTab();
      return;
    }
    HapticFeedback.lightImpact();
    if (_navSelectedIndex == navIndex &&
        _currentIndex == _daeguScheduleTabIndex) {
      return;
    }
    setState(() {
      _navSelectedIndex = navIndex;
      _currentIndex = _daeguScheduleTabIndex;
      _loadedIndices.add(_daeguScheduleTabIndex);
      _lastScheduleBranch = ScheduleBranch.daegu;
      _lastBackExitHintAt = null;
    });
    _trackTab(user, ScheduleBranch.daegu.usageTabKey);
  }

  void _onNavDestinationSelected(int navIndex) {
    final user = ref.read(authControllerProvider);
    final menuIndex = _navMenuIndexFor(user);
    if (navIndex == menuIndex) {
      _openMenuDrawer();
      return;
    }
    if (_showScheduleInNav(user) && navIndex == _navScheduleBaseIndex) {
      _selectScheduleTab();
      return;
    }
    if (navIndex == _navQuoterIndex) {
      _selectQuoterTab();
      return;
    }
    if (navIndex == _navReceptionIndex) {
      // 탭 = 새 접수(현장 1차 액션). 목록은 롱프레스 퀵메뉴.
      _trackTab(user, 'reception');
      unawaited(_openReceptionCreate());
      return;
    }
    if (navIndex == _navHomeIndex) {
      // 홈 재탭 시 금일 흐름으로 빠르게 복귀
      if (_currentIndex == _homeTabIndex &&
          _navSelectedIndex == _navHomeIndex) {
        _openHomeFlowToday();
        return;
      }
      _selectHomeTab();
    } else if (navIndex == _navIssuanceIndex) {
      _selectIssuanceTab();
    }
  }

  Future<void> _openReceptionCreate() async {
    await openReceptionCreateHost(context, ref);
  }

  /// 접수 롱프레스 — 목록 바로가기(탭은 등록으로 직행).
  Future<void> _openReceptionQuickActions() async {
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      // 기본 half-sheet 제약이 타이트해 Column overflow가 나기 쉬움 →
      // 콘텐츠 높이만큼만 쓰고, 넘치면 스크롤.
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + bottomInset),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '접수 바로가기',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '탭: 지금 홈 부서로 접수 · 접수창에서 유형 전환 · 길게: 이 메뉴',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop('as'),
                  icon: const Icon(Icons.handyman_outlined),
                  label: const Text('A/S 접수 (테스트중)'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppTokens.primaryCtaHeight,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).pop('sales'),
                  icon: const Icon(Icons.phone_in_talk_outlined),
                  label: const Text('영업 접수'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppTokens.primaryCtaHeight,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).pop('gosu'),
                  icon: const Icon(Icons.support_agent_outlined),
                  label: const Text('자동문의고수 접수'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppTokens.primaryCtaHeight,
                    ),
                    backgroundColor: AppTokens.gosuAccent(
                      scheme,
                    ).withValues(alpha: 0.16),
                    foregroundColor: AppTokens.gosuAccent(scheme),
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  minVerticalPadding: 12,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(Icons.list_alt_rounded, color: scheme.primary),
                  title: const Text(
                    '오늘 접수 목록',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Text('금일 접수 건 조회'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).pop('today'),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  minVerticalPadding: 12,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    Icons.phone_missed_rounded,
                    color: scheme.error,
                  ),
                  title: const Text(
                    '오늘 미통화 목록',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Text('금일 미통화 건 조회'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).pop('incomplete'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'as':
        unawaited(
          openReceptionCreateHost(
            context,
            ref,
            initialKind: ReceptionKind.afterSales,
          ),
        );
      case 'sales':
        unawaited(
          openReceptionCreateHost(
            context,
            ref,
            initialKind: ReceptionKind.sales,
          ),
        );
      case 'gosu':
        unawaited(
          openReceptionCreateHost(
            context,
            ref,
            initialKind: ReceptionKind.gosu,
          ),
        );
      case 'today':
        await _openTodayReceptionList();
      case 'incomplete':
        await _openTodayIncompleteList();
    }
  }

  Future<void> _openTodayReceptionList() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SalesCallListScreen(
          mode: ListQueryMode.today,
          date: todayYmdSeoul(),
        ),
      ),
    );
  }

  Future<void> _openPendingUncalledList() async {
    final today = todayYmdSeoul();
    final loginName = ref.read(authControllerProvider)?.name.trim();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SalesCallListScreen(
          mode: ListQueryMode.pendingUncalled,
          date: pendingUncalledFromYmd(today),
          initialAssignee: loginName != null && loginName.isNotEmpty
              ? loginName
              : null,
        ),
      ),
    );
  }

  Future<void> _openTodayIncompleteList() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SalesCallListScreen(
          mode: ListQueryMode.incomplete,
          date: todayYmdSeoul(),
        ),
      ),
    );
  }

  List<Widget> _buildScreens() => [
    const HomeHubScreen(),
    _loadedIndices.contains(_issuanceTabIndex)
        ? const IssuanceRequestScreen()
        : const AppLoading(message: '발급 화면 준비 중…'),
    _loadedIndices.contains(_quoterTabIndex)
        ? const QuoterHubScreen(showAppBar: true)
        : const AppLoading(message: '견적 화면 준비 중…'),
    _loadedIndices.contains(_generalScheduleTabIndex)
        ? const GeneralScheduleScreen(
            embedded: true,
            branch: ScheduleBranch.headOffice,
          )
        : const SizedBox.shrink(),
    _loadedIndices.contains(_daeguScheduleTabIndex)
        ? const GeneralScheduleScreen(
            embedded: true,
            branch: ScheduleBranch.daegu,
          )
        : const SizedBox.shrink(),
  ];

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingConsultationLaunchProvider, (prev, next) {
      if (next == null) return;
      _ensureHomeTabVisible();
    });
    ref.listen(requestSelectHomeTabTickProvider, (prev, next) {
      if (prev == next) return;
      _ensureHomeTabVisible();
    });
    ref.listen(pendingIssuanceLaunchProvider, (prev, next) {
      if (next == null || !context.mounted) return;
      _selectIssuanceTab();
    });
    ref.listen(pendingGeneralScheduleLaunchProvider, (prev, next) {
      if (next != true || !context.mounted) return;
      ref.read(pendingGeneralScheduleLaunchProvider.notifier).state = false;
      NotificationService.clearPendingGeneralScheduleNavigation();
      _selectGeneralScheduleTab();
      _revealMainTabForSchedule();
    });
    ref.listen(pendingDaeguScheduleLaunchProvider, (prev, next) {
      if (next != true || !context.mounted) return;
      ref.read(pendingDaeguScheduleLaunchProvider.notifier).state = false;
      NotificationService.clearPendingDaeguScheduleNavigation();
      _selectDaeguScheduleTab();
      _revealMainTabForSchedule();
    });
    ref.listen(pendingQuoterLaunchProvider, (prev, next) {
      if (next != true || !context.mounted) return;
      ref.read(pendingQuoterLaunchProvider.notifier).state = false;
      _selectQuoterTab();
    });

    final scheme = Theme.of(context).colorScheme;
    final tabAccent = scheme.primary;
    final appBarBg = Color.lerp(
      scheme.primary,
      Colors.black,
      scheme.brightness == Brightness.dark ? 0.28 : 0.12,
    )!;
    final scaffoldKey = _scaffoldKey;
    final showGeneralSchedule = ref.watch(
      authControllerProvider.select(
        (u) => u != null && canAccessGeneralSchedule(u),
      ),
    );
    final showDaeguSchedule = ref.watch(
      authControllerProvider.select(
        (u) => u != null && canAccessDaeguSchedule(u),
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;

        final sm = scaffoldKey.currentState;
        if (sm != null && sm.isDrawerOpen) {
          sm.closeDrawer();
          return;
        }

        if (_currentIndex != _homeTabIndex) {
          _selectHomeTab();
          return;
        }

        final nav = Navigator.of(context);
        if (nav.canPop()) {
          nav.pop();
          return;
        }

        final now = DateTime.now();
        const exitWindow = Duration(seconds: 2);
        if (_lastBackExitHintAt != null &&
            now.difference(_lastBackExitHintAt!) < exitWindow) {
          SystemNavigator.pop();
          return;
        }
        _lastBackExitHintAt = now;
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('뒤로가기를 한 번 더 누르면 앱이 종료됩니다.'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      },
      child: Scaffold(
        key: scaffoldKey,
        onDrawerChanged: (isOpen) {
          if (!isOpen) {
            final user = ref.read(authControllerProvider);
            if (_navSelectedIndex == _navMenuIndexFor(user)) {
              _syncNavFromCurrentTab();
            }
          }
        },
        drawer: Consumer(
          builder: (context, ref, _) {
            final user = ref.watch(authControllerProvider);
            final updateStatus = ref.watch(appUpdateStatusProvider).valueOrNull;
            return _buildAppMenuDrawer(context, user, scheme, updateStatus);
          },
        ),
        // 일정·견적은 자체 AppBar를 쓰므로 메인 AppBar를 숨긴다.
        appBar:
            (_currentIndex == _generalScheduleTabIndex ||
                _currentIndex == _daeguScheduleTabIndex ||
                _currentIndex == _quoterTabIndex)
            ? null
            : AppBar(
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _openHomeFlowToday,
                      child: _buildBrandTitle(),
                    ),
                    Consumer(
                      builder: (context, ref, _) {
                        final updateStatus = ref
                            .watch(appUpdateStatusProvider)
                            .valueOrNull;
                        if (updateStatus?.hasUpdate != true) {
                          return const SizedBox.shrink();
                        }
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(width: 8),
                            _buildLogoUpdateChip(
                              latestVersion: updateStatus?.latestVersion,
                              forceUpdate: updateStatus?.forceUpdate == true,
                              onTap: () =>
                                  AppUpdateService.checkAndUpdateIfNeeded(
                                    context,
                                    forceRecheck: true,
                                  ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
                centerTitle: true,
                backgroundColor: appBarBg,
                foregroundColor: Colors.white,
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.search_rounded),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      final repository = ref.read(salesCallsRepositoryProvider);
                      final calls =
                          ref.read(todayCallsContentProvider).value ?? [];
                      showSearch(
                        context: context,
                        delegate: SalesCallSearchDelegate(
                          initialItems: calls,
                          repository: repository,
                        ),
                      );
                    },
                    tooltip: '통합 검색',
                  ),
                  const SizedBox(width: 8),
                ],
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: AnimatedContainer(
                    duration: AppTokens.fast,
                    curve: Curves.easeOutCubic,
                    height: 3,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          tabAccent.withValues(alpha: 0.35),
                          tabAccent,
                          tabAccent.withValues(alpha: 0.35),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        // 업데이트 안내는 AppBar 칩 단일 진입점.
        // 오프라인 대기는 전 탭 공통 상단 배너.
        body: Column(
          children: [
            Consumer(
              builder: (context, ref, _) {
                final pending = ref.watch(pendingSyncCountProvider);
                if (pending <= 0) return const SizedBox.shrink();
                return _PendingSyncBanner(
                  count: pending,
                  onSync: () async {
                    final result = await refreshPendingSyncCount(
                      ref,
                      autoSync: true,
                    );
                    if (!context.mounted) return;
                    if (result.synced > 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('미전송 ${result.synced}건이 동기화되었습니다.'),
                        ),
                      );
                    } else if (result.count > 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('아직 전송되지 않은 항목이 있습니다. 네트워크를 확인해 주세요.'),
                        ),
                      );
                    }
                  },
                );
              },
            ),
            Expanded(
              child: Builder(
                builder: (context) {
                  final screens = _buildScreens();
                  // 비활성 탭 애니메이션 정지 + 리페인트 분리 → 탭 전환·스크롤 체감 개선
                  return IndexedStack(
                    index: _currentIndex,
                    children: [
                      for (var i = 0; i < screens.length; i++)
                        TickerMode(
                          enabled: i == _currentIndex,
                          child: RepaintBoundary(child: screens[i]),
                        ),
                    ],
                  );
                },
              ),
            ),
            // 일정 탭 하나에 두 지사 — 둘 다 볼 수 있으면 아래에서 바꾼다.
            if (showGeneralSchedule &&
                showDaeguSchedule &&
                (_currentIndex == _generalScheduleTabIndex ||
                    _currentIndex == _daeguScheduleTabIndex))
              _HideWhileKeyboardOpen(
                child: _ScheduleBranchSwitch(
                  branch: _currentIndex == _daeguScheduleTabIndex
                      ? ScheduleBranch.daegu
                      : ScheduleBranch.headOffice,
                  onChanged: (branch) => branch == ScheduleBranch.daegu
                      ? _selectDaeguScheduleTab()
                      : _selectGeneralScheduleTab(),
                ),
              ),
          ],
        ),
        // AI 비서 — 홈에서 한 번에 눌러 말로 묻는다.
        floatingActionButton: _currentIndex == _homeTabIndex
            ? FloatingActionButton.extended(
                heroTag: 'ai_assistant_fab',
                onPressed: () => unawaited(showAssistantSheet(context)),
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('AI'),
                tooltip: 'AI 비서',
              )
            : null,
        // 키보드 올라오면 하단 네비 숨김 — 견적 규격 입력 등이 가려지지 않게.
        // 키보드 높이 의존은 이 작은 위젯 안에만 둬서, 키보드 애니메이션
        // 매 프레임마다 메인 화면 전체가 다시 빌드되지 않게 한다.
        bottomNavigationBar: _HideWhileKeyboardOpen(
          child: Consumer(
            builder: (context, ref, _) => RepaintBoundary(
              child: _MainBottomNavBar(
                selectedIndex: _navSelectedIndex,
                showSchedule: showGeneralSchedule || showDaeguSchedule,
                issuanceBadgeAsync: ref.watch(
                  issuanceRequestBadgeCountVisibleProvider,
                ),
                onTapHome: () => _onNavDestinationSelected(_navHomeIndex),
                onLongPressHome: _openHomeFlowToday,
                onTapReception: () =>
                    _onNavDestinationSelected(_navReceptionIndex),
                onLongPressReception: _openReceptionQuickActions,
                onTapIssuance: () =>
                    _onNavDestinationSelected(_navIssuanceIndex),
                onTapQuoter: () => _onNavDestinationSelected(_navQuoterIndex),
                onTapSchedule: () =>
                    _onNavDestinationSelected(_navScheduleBaseIndex),
                onTapMenu: () => _onNavDestinationSelected(
                  _navMenuIndexFor(ref.read(authControllerProvider)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  AppMenuCatalog _buildMenuCatalog(
    BuildContext context,
    AppUpdateStatus? updateStatus,
    AppUser? user,
  ) {
    // 드로어 context로 닫은 뒤, 호스트(메인) context로 push 해야 unmounted 오류가 없다.
    final hostContext = this.context;
    void closeDrawerThen(VoidCallback action) {
      Navigator.pop(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        action();
      });
    }

    return AppMenuCatalog(
      sections: const [
        AppMenuSection(id: 'tools', title: '업무 도구'),
        AppMenuSection(id: 'shortcuts', title: '오늘'),
        AppMenuSection(id: 'account', title: '계정'),
      ],
      entries: [
        if (canAccessWorkTasks(user))
          AppMenuEntry(
            id: 'work_tasks',
            sectionId: 'tools',
            icon: Icons.assignment_turned_in_outlined,
            title: '업무관리',
            subtitle: '남은 업무 · 시작 · 완료 · 보류',
            quickAccess: true,
            quickLabel: '업무',
            keywords: const ['업무', '업무관리', '할일', '연구소', '남은업무', '마감'],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'work_tasks');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const WorkTasksScreen(),
                  settings: const RouteSettings(
                    name: WorkTasksScreen.routeName,
                  ),
                ),
              );
            }),
          ),
        if (user != null)
          AppMenuEntry(
            id: 'work_requests',
            sectionId: 'tools',
            icon: Icons.forward_to_inbox_outlined,
            title: '부서 요청',
            subtitle: '다른 부서에 일 맡기기 · 받은 요청 처리',
            keywords: const ['요청', '부서요청', '업무요청', '협조', '타부서', '부탁'],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'work_requests');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const WorkRequestsScreen(),
                  settings: const RouteSettings(
                    name: WorkRequestsScreen.routeName,
                  ),
                ),
              );
            }),
          ),
        if (canAccessCustomerSupport(user))
          AppMenuEntry(
            id: 'customer_support',
            sectionId: 'tools',
            icon: Icons.support_agent_rounded,
            title: '고객지원팀',
            subtitle: 'AS 접수 · 단가표 · 수금 · 견적',
            quickAccess: true,
            quickLabel: '고객지원',
            keywords: const [
              '고객지원',
              '지원팀',
              'AS',
              'A/S',
              '단가표',
              '현장검색',
              '수금',
              'FAQ',
            ],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'customer_support');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CustomerSupportHubScreen(),
                ),
              );
            }),
          ),
        if (canAccessGosuCalls(user))
          AppMenuEntry(
            id: 'gosu_calls',
            sectionId: 'tools',
            icon: Icons.headset_mic_rounded,
            title: '자동문의고수',
            subtitle: '고수 문의 접수 · 팔로업',
            quickAccess: true,
            quickLabel: '고수',
            keywords: const ['자동문의고수', '고수', 'gosu', '팔로업'],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'gosu_calls');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(builder: (_) => const GosuHubScreen()),
              );
            }),
          ),
        if (canAccessMail(user))
          AppMenuEntry(
            id: 'mail',
            sectionId: 'tools',
            icon: Icons.mail_outline_rounded,
            title: '메일 발송',
            subtitle: '등록된 자료 선택 발송 (COAD_home과 동일)',
            quickAccess: true,
            quickLabel: '메일',
            keywords: const ['메일', '이메일', '발송', '첨부', 'mail', '자료실'],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'mail');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(builder: (_) => const MailHubScreen()),
              );
            }),
          ),
        AppMenuEntry(
          id: 'shutter_quoter',
          sectionId: 'tools',
          icon: Icons.calculate_rounded,
          title: '셔터 견적기',
          subtitle: '견적 탭 · 셔터 · 표준단가 · 견적서',
          quickAccess: true,
          quickLabel: '견적',
          keywords: const ['견적', '셔터', '견적기', 'estimator', '단가', '모터', '슬라트'],
          onTap: () => closeDrawerThen(_selectQuoterTab),
        ),
        if (canAccessBusinessCards(user))
          AppMenuEntry(
            id: 'business_cards',
            sectionId: 'tools',
            icon: Icons.contact_page_outlined,
            title: '명함 수첩',
            subtitle: '명함 · 사업자등록증 · 촬영 인식 · 검색',
            quickAccess: true,
            quickLabel: '명함',
            keywords: const [
              '명함',
              '명함수첩',
              '연락처',
              'OCR',
              '카드',
              '고객',
              '사업자등록증',
              '사업자',
            ],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'business_cards');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BusinessBookScreen(),
                ),
              );
            }),
          ),
        if (canAccessMes(user) && mesApiUrl.isNotEmpty)
          AppMenuEntry(
            id: 'mes_home',
            sectionId: 'tools',
            icon: Icons.precision_manufacturing_outlined,
            title: 'MES 홈',
            subtitle: '권한별 홈 스와이프',
            quickAccess: true,
            quickLabel: 'MES',
            keywords: const ['MES', '제조', '시공', '수금', '달력'],
            onTap: () => closeDrawerThen(() {
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(builder: (_) => const MesHomeScreen()),
              );
            }),
          ),
        if (canMes(user, 'mes.orders.create') && mesApiUrl.isNotEmpty)
          AppMenuEntry(
            id: 'mes_order',
            sectionId: 'tools',
            icon: Icons.add_business_outlined,
            title: 'MES 영업 등록',
            keywords: const ['MES', '영업', '수주', '등록'],
            onTap: () => closeDrawerThen(() {
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(builder: (_) => const MesOrderScreen()),
              );
            }),
          ),
        if (canMes(user, 'mes.calendar') && mesApiUrl.isNotEmpty)
          AppMenuEntry(
            id: 'mes_calendar',
            sectionId: 'tools',
            icon: Icons.event_available_outlined,
            title: 'MES 달력',
            keywords: const ['MES', '달력', '제조', '시공'],
            onTap: () => closeDrawerThen(() {
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MesCalendarScreen(),
                ),
              );
            }),
          ),
        if (canMes(user, 'mes.installation.view') && mesApiUrl.isNotEmpty)
          AppMenuEntry(
            id: 'mes_install',
            sectionId: 'tools',
            icon: Icons.handyman_outlined,
            title: '시공완료 확인',
            keywords: const ['시공', '완료', 'MES'],
            onTap: () => closeDrawerThen(() {
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MesInstallScreen(),
                ),
              );
            }),
          ),
        if (canMes(user, 'mes.payments.view') && mesApiUrl.isNotEmpty)
          AppMenuEntry(
            id: 'mes_pay',
            sectionId: 'tools',
            icon: Icons.payments_outlined,
            title: 'MES 수금',
            keywords: const ['수금', '입금', '연체', 'MES'],
            onTap: () => closeDrawerThen(() {
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MesPaymentsScreen(),
                ),
              );
            }),
          ),
        if (isAppAdmin(user) ||
            (user?.permissions.contains('mes_images_checksheet') ?? false))
          AppMenuEntry(
            id: 'checksheet_search',
            sectionId: 'tools',
            icon: Icons.fact_check_outlined,
            title: '체크시트 검색',
            subtitle: '현장명·연월로 체크시트 조회 · 시공사진 탭 함께',
            quickAccess: true,
            quickLabel: '체크시트',
            keywords: const ['체크시트', '체크', 'TP1', '아카이브', '현장', '사진', 'MES'],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'checksheet');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ChecksheetSearchScreen(),
                ),
              );
            }),
          ),
        if (isAppAdmin(user) ||
            (user?.permissions.contains('mes_images_site') ?? false))
          AppMenuEntry(
            id: 'install_after_photos',
            sectionId: 'tools',
            icon: Icons.photo_library_outlined,
            title: '시공 사진',
            subtitle: '모델·현장명으로 시공후 사진 조회 · 체크시트 탭 함께',
            quickAccess: true,
            quickLabel: '시공사진',
            keywords: const [
              '시공후',
              '시공',
              '사진',
              'TP3',
              '아카이브',
              '현장',
              '모델',
              'MES',
            ],
            onTap: () => closeDrawerThen(() {
              _trackTab(user, 'install_after_photos');
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ChecksheetSearchScreen(
                    kind: MesArchiveKind.installAfter,
                  ),
                ),
              );
            }),
          ),
        AppMenuEntry(
          id: 'home_pending_uncalled',
          sectionId: 'shortcuts',
          icon: Icons.phone_missed_rounded,
          title: '처리할 미통화',
          keywords: const ['미통화', '미결', '콜', '홈', '처리'],
          onTap: () => closeDrawerThen(() {
            _selectHomeTab();
            unawaited(_openPendingUncalledList());
          }),
        ),
        AppMenuEntry(
          id: 'home_calendar',
          sectionId: 'shortcuts',
          icon: Icons.calendar_month_rounded,
          title: '상담 달력',
          quickAccess: true,
          quickLabel: '달력',
          keywords: const ['달력', '일정', '팔로우', '오늘'],
          onTap: () => closeDrawerThen(() {
            _selectHomeTab();
            requestHomeHubSection(
              ref,
              HomeHubSection.calendar,
              calendarFormat: CalendarFormat.week,
            );
          }),
        ),
        AppMenuEntry(
          id: 'reception_today',
          sectionId: 'shortcuts',
          icon: Icons.list_alt_rounded,
          title: '오늘 접수 목록',
          keywords: const ['목록', '오늘', '접수', '금일'],
          onTap: () =>
              closeDrawerThen(() => unawaited(_openTodayReceptionList())),
        ),
        AppMenuEntry(
          id: 'reception_incomplete_today',
          sectionId: 'shortcuts',
          icon: Icons.phone_callback_rounded,
          title: '오늘 미통화 목록',
          keywords: const ['미통화', '목록', '금일'],
          onTap: () =>
              closeDrawerThen(() => unawaited(_openTodayIncompleteList())),
        ),
        AppMenuEntry(
          id: 'ai_assistant',
          sectionId: 'shortcuts',
          icon: Icons.auto_awesome_rounded,
          title: 'AI 비서',
          subtitle: '말로 물어보면 미통화·팔로우·명함·체크시트 등을 찾아 줘요',
          keywords: const ['AI', '비서', '음성', '말로', '질문', '찾기', '체크시트'],
          onTap: () =>
              closeDrawerThen(() => unawaited(showAssistantSheet(hostContext))),
        ),
        AppMenuEntry(
          id: 'search',
          sectionId: 'shortcuts',
          icon: Icons.search_rounded,
          title: '통합 검색',
          quickAccess: true,
          quickLabel: '검색',
          keywords: const ['검색', '고객', '찾기'],
          onTap: () => closeDrawerThen(() {
            final repository = ref.read(salesCallsRepositoryProvider);
            final calls = ref.read(todayCallsContentProvider).value ?? [];
            showSearch(
              context: hostContext,
              delegate: SalesCallSearchDelegate(
                initialItems: calls,
                repository: repository,
              ),
            );
          }),
        ),
        if (isAdminGroup(user))
          AppMenuEntry(
            id: 'app_usage',
            sectionId: 'account',
            icon: Icons.bar_chart_rounded,
            title: '앱 사용량',
            subtitle: '앱 · 체크시트 · 시공사진 · 견적 · 명함',
            keywords: const [
              '사용량',
              '통계',
              '관리',
              '체크시트',
              '시공',
              '사진',
              '검색',
              '견적',
              '견적기',
              '셔터',
              '명함',
              '표준단가',
            ],
            onTap: () => closeDrawerThen(() {
              Navigator.of(hostContext).push(
                MaterialPageRoute<void>(builder: (_) => const AppUsageScreen()),
              );
            }),
          ),
        AppMenuEntry(
          id: 'settings',
          sectionId: 'account',
          icon: Icons.settings_outlined,
          title: '설정',
          badge: updateStatus?.hasUpdate == true ? '업데이트' : null,
          keywords: const ['환경', '업데이트', '미통화 안내'],
          onTap: () => closeDrawerThen(() {
            _trackTab(user, 'settings');
            Navigator.of(hostContext).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            );
          }),
        ),
        AppMenuEntry(
          id: 'logout',
          sectionId: 'account',
          icon: Icons.logout,
          title: '로그아웃',
          keywords: const ['로그아웃', '종료'],
          onTap: () {
            Navigator.pop(context);
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!mounted) return;
              final confirm = await showDialog<bool>(
                context: hostContext,
                builder: (ctx) => AlertDialog(
                  title: const Text('로그아웃'),
                  content: const Text('정말 로그아웃 하시겠습니까?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('취소'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('로그아웃'),
                    ),
                  ],
                ),
              );
              if (confirm == true && mounted) {
                await ref.read(authControllerProvider.notifier).logout();
              }
            });
          },
        ),
      ],
    );
  }

  Widget _buildAppMenuDrawer(
    BuildContext context,
    AppUser? user,
    ColorScheme scheme,
    AppUpdateStatus? updateStatus,
  ) {
    return AppMenuDrawer(
      catalog: _buildMenuCatalog(context, updateStatus, user),
      accountName: '${user?.name ?? '사용자'}님',
      accountSubtitle: user?.branchTitleLabel ?? '지사 미지정, 팀원',
      headerDecoration: BoxDecoration(
        color: scheme.primary,
        // 외부 텍스처 URL 제거 — 오프라인·지연 방지, 단색 + 은은한 그라데이션.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary,
            Color.lerp(scheme.primary, scheme.primaryContainer, 0.35)!,
          ],
        ),
      ),
    );
  }

  /// 업데이트 단일 진입점 — AppBar 칩 (필수·선택 공통).
  Widget _buildLogoUpdateChip({
    required String? latestVersion,
    required bool forceUpdate,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final bg = forceUpdate
        ? AppTokens.updateForceBg(scheme)
        : AppTokens.updateOptionalBg(scheme);
    final fg = forceUpdate
        ? AppTokens.updateForceFg(scheme)
        : AppTokens.updateOptionalFg(scheme);
    final border = forceUpdate
        ? scheme.onError.withValues(alpha: 0.35)
        : scheme.onPrimary.withValues(alpha: 0.35);
    final label = forceUpdate
        ? '업데이트 필요'
        : (latestVersion != null ? 'v$latestVersion' : '업데이트');

    return Semantics(
      button: true,
      label: forceUpdate
          ? '필수 업데이트 ${latestVersion ?? ''}'
          : '새 버전 ${latestVersion ?? ''} 업데이트',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          child: Tooltip(
            message: forceUpdate
                ? '필수 업데이트: ${latestVersion ?? '최신'} 설치'
                : latestVersion != null
                ? '새 버전 v$latestVersion · 탭하여 업데이트'
                : '새 버전 · 탭하여 업데이트',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                border: Border.all(color: border),
                boxShadow: [
                  BoxShadow(
                    color: scheme.shadow.withValues(alpha: 0.18),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.system_update_alt_rounded, size: 14, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrandTitle() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          ),
          child: const Icon(
            Icons.phone_in_talk_rounded,
            size: 14,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 8),
        const Text(
          'COAD 영업부',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.3,
          ),
        ),
      ],
    );
  }
}

/// 전 탭 공통 — 오프라인 접수·상담 대기 건수.
class _PendingSyncBanner extends StatelessWidget {
  const _PendingSyncBanner({required this.count, required this.onSync});

  final int count;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 20,
                color: scheme.onSecondaryContainer,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '전송 대기 $count건 · 연결되면 자동 또는 수동 전송',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
              FilledButton.tonal(
                onPressed: onSync,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('지금 전송'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IssuanceNavIcon extends StatelessWidget {
  const _IssuanceNavIcon({
    required this.badgeAsync,
    this.selected = false,
    this.selectedColor,
  });

  final AsyncValue<int> badgeAsync;
  final bool selected;
  final Color? selectedColor;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      selected ? Icons.receipt_long_rounded : Icons.receipt_long_outlined,
      color: selected ? selectedColor : null,
    );
    final count = badgeAsync.valueOrNull ?? 0;
    if (count <= 0) return icon;
    return Badge(label: Text(count > 99 ? '99+' : '$count'), child: icon);
  }
}

class _MainBottomNavBar extends StatelessWidget {
  const _MainBottomNavBar({
    required this.selectedIndex,
    required this.showSchedule,
    required this.issuanceBadgeAsync,
    required this.onTapHome,
    required this.onLongPressHome,
    required this.onTapReception,
    required this.onLongPressReception,
    required this.onTapIssuance,
    required this.onTapQuoter,
    required this.onTapSchedule,
    required this.onTapMenu,
  });

  final int selectedIndex;

  /// 본사일반·대구지사 중 하나라도 볼 수 있으면 「일정」 한 칸.
  final bool showSchedule;
  final AsyncValue<int> issuanceBadgeAsync;
  final VoidCallback onTapHome;
  final VoidCallback onLongPressHome;
  final VoidCallback onTapReception;
  final VoidCallback onLongPressReception;
  final VoidCallback onTapIssuance;
  final VoidCallback onTapQuoter;
  final VoidCallback onTapSchedule;
  final VoidCallback onTapMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final homeAccent = scheme.primary;
    final receptionAccent = AppTokens.receptionAccent(scheme);
    final issuanceAccent = IssuanceVisual.navAccent(scheme);
    // 견적 탭 — 접수 다음으로 눈에 띄는 틸/그린 톤
    final quoterAccent = Color.lerp(
      const Color(0xFF0D9488),
      scheme.primary,
      0.15,
    )!;
    final scheduleAccent = AppTokens.generalScheduleAccent(scheme);
    // 홈0 접수1 발급2 견적3 [일정?] 더보기
    const scheduleIndex = 4;
    final menuIndex = showSchedule ? 5 : 4;
    final quoterSelected = selectedIndex == 3;
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(
            top: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: scheme.shadow.withValues(alpha: 0.06),
              blurRadius: 12,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: _BottomNavItem(
                label: '홈',
                selected: selectedIndex == 0,
                selectedIcon: Icons.home_rounded,
                unselectedIcon: Icons.home_outlined,
                accentColor: homeAccent,
                onTap: onTapHome,
                onLongPress: onLongPressHome,
              ),
            ),
            // 접수: 다른 탭과 동일 크기 (탭=새 접수, 길게=목록)
            Expanded(
              child: _BottomNavItem(
                label: '접수',
                selected: false,
                selectedIcon: Icons.add_ic_call_rounded,
                unselectedIcon: Icons.add_ic_call_outlined,
                accentColor: receptionAccent,
                onTap: onTapReception,
                onLongPress: onLongPressReception,
              ),
            ),
            Expanded(
              child: _BottomNavItem(
                label: '발급',
                selected: selectedIndex == 2,
                customIcon: _IssuanceNavIcon(
                  badgeAsync: issuanceBadgeAsync,
                  selected: selectedIndex == 2,
                  selectedColor: issuanceAccent,
                ),
                accentColor: issuanceAccent,
                onTap: onTapIssuance,
              ),
            ),
            Expanded(
              child: _BottomNavItem(
                label: '견적',
                selected: quoterSelected,
                selectedIcon: Icons.calculate_rounded,
                unselectedIcon: Icons.calculate_outlined,
                accentColor: quoterAccent,
                onTap: onTapQuoter,
              ),
            ),
            if (showSchedule)
              Expanded(
                child: _BottomNavItem(
                  label: '일정',
                  selected: selectedIndex == scheduleIndex,
                  selectedIcon: Icons.engineering_rounded,
                  unselectedIcon: Icons.engineering_outlined,
                  accentColor: scheduleAccent,
                  onTap: onTapSchedule,
                ),
              ),
            Expanded(
              child: _BottomNavItem(
                label: '더보기',
                selected: selectedIndex == menuIndex,
                selectedIcon: Icons.menu_rounded,
                unselectedIcon: Icons.menu_open_rounded,
                accentColor: scheme.secondary,
                onTap: onTapMenu,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「일정」 탭 하단 본사일반 · 대구지사 전환.
class _ScheduleBranchSwitch extends StatelessWidget {
  const _ScheduleBranchSwitch({required this.branch, required this.onChanged});

  final ScheduleBranch branch;
  final ValueChanged<ScheduleBranch> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surface,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: SegmentedButton<ScheduleBranch>(
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          selectedBackgroundColor: AppTokens.generalScheduleAccent(
            scheme,
          ).withValues(alpha: 0.16),
        ),
        segments: const [
          ButtonSegment(
            value: ScheduleBranch.headOffice,
            icon: Icon(Icons.engineering_rounded, size: 18),
            label: Text('본사일반'),
          ),
          ButtonSegment(
            value: ScheduleBranch.daegu,
            icon: Icon(Icons.apartment_rounded, size: 18),
            label: Text('영남지사'),
          ),
        ],
        selected: {branch},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;
          onChanged(selection.first);
        },
      ),
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  const _BottomNavItem({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.selectedIcon,
    this.unselectedIcon,
    this.customIcon,
    this.accentColor,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final IconData? selectedIcon;
  final IconData? unselectedIcon;
  final Widget? customIcon;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected
        ? (accentColor ?? scheme.primary)
        : scheme.onSurfaceVariant.withValues(alpha: 0.9);
    final bg = selected
        ? (accentColor ?? scheme.primary).withValues(alpha: 0.22)
        : Colors.transparent;

    final semanticsHint = onLongPress == null
        ? null
        : (label == '접수' ? '길게 누르면 오늘 목록 메뉴' : '길게 누르면 추가 동작');

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      hint: semanticsHint,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          onLongPress: onLongPress,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(vertical: 6),
            constraints: const BoxConstraints(
              minHeight: AppTokens.minTouchTarget,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  height: 2,
                  width: selected ? 18 : 0,
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: fg,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                customIcon ??
                    Icon(
                      selected ? selectedIcon : unselectedIcon,
                      color: fg,
                      size: selected ? 24 : 22,
                    ),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.visible,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: selected
                            ? FontWeight.w900
                            : FontWeight.w600,
                        color: fg,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 키보드가 열려 있으면 자식을 숨긴다. 키보드 높이 의존을 이 위젯에 가둬
/// 부모 화면이 키보드 애니메이션마다 재빌드되지 않게 한다.
class _HideWhileKeyboardOpen extends StatelessWidget {
  const _HideWhileKeyboardOpen({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return keyboardOpen ? const SizedBox.shrink() : child;
  }
}
