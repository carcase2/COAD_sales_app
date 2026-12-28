import 'dart:async';

import 'package:coad_customer_calls/features/auth/login_screen.dart';
import 'package:coad_customer_calls/features/main/main_tab_screen.dart';
import 'package:coad_customer_calls/services/notification_service.dart';
import 'package:coad_customer_calls/theme/app_motion.dart';
import 'package:coad_customer_calls/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/providers/theme_mode_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CoadCustomerCallsApp extends ConsumerWidget {
  const CoadCustomerCallsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'COAD 영업부',
      navigatorKey: NotificationService.navigatorKey,
      debugShowCheckedModeBanner: false,
      scrollBehavior: const AppScrollBehavior(),
      locale: const Locale('ko', 'KR'),
      supportedLocales: const [
        Locale('ko', 'KR'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final clampedScale = media.textScaler.clamp(
          minScaleFactor: 0.9,
          maxScaleFactor: 1.4,
        );
        // 전역 스크롤·텍스트 스케일 + 부드러운 터치 피드백
        return MediaQuery(
          data: media.copyWith(textScaler: clampedScale),
          // 입력 칸 밖 빈 곳을 누르면 키보드를 내린다. 버튼·목록 등 다른 터치 대상이
          // 탭을 가져가면 여기까지 오지 않으므로 기존 동작은 그대로다.
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const _AuthGate(),
    );
  }
}

class _AuthGate extends ConsumerStatefulWidget {
  const _AuthGate();

  @override
  ConsumerState<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<_AuthGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_checkDeactivated()),
    );
  }

  /// 저장된 로그인으로 열린 계정이 그 사이 사용 중지됐으면 로그인 화면으로 보낸다.
  Future<void> _checkDeactivated() async {
    final out = await ref
        .read(authControllerProvider.notifier)
        .logoutIfDeactivated();
    if (!out) return;
    final nav = NotificationService.navigatorKey.currentState;
    if (nav == null || !nav.mounted) return;
    nav.popUntil((route) => route.isFirst);
    await showDialog<void>(
      context: nav.context,
      builder: (ctx) => AlertDialog(
        title: const Text('로그아웃되었습니다'),
        content: const Text('사용이 중지된 계정입니다. 관리자에게 문의하세요.'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = ref.watch(
      authControllerProvider.select((user) => user != null),
    );
    return loggedIn ? const MainTabScreen() : const LoginScreen();
  }
}
