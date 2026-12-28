import 'dart:async';

import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/services/home_widget_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_repository.dart';

class AuthController extends StateNotifier<AppUser?> {
  AuthController(this._repo) : super(_repo.user);

  final AuthRepository _repo;

  Future<void> login({required String id, required String password}) async {
    final u = await _repo.login(id: id, password: password);
    state = u;
    unawaited(HomeWidgetService.refresh(userName: u.name));
  }

  /// 앱을 다시 열 때 사용 중지된 계정이면 로그아웃하고 true.
  Future<bool> logoutIfDeactivated() async {
    final id = state?.id ?? '';
    if (id.isEmpty || !await _repo.isDeactivated(id)) return false;
    // 확인하는 사이 다른 계정으로 바뀌었으면 그대로 둔다.
    if (!mounted || state?.id != id) return false;
    await logout();
    return true;
  }

  Future<void> logout() async {
    await _repo.logout();
    state = null;
    unawaited(HomeWidgetService.showLoggedOut());
  }
}

final authControllerProvider = StateNotifierProvider<AuthController, AppUser?>((
  ref,
) {
  throw UnimplementedError('authControllerProvider must be overridden in main');
});
