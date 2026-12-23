import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:flutter/material.dart';

/// MES 화면 공통 — 요청 중 두 번 눌리지 않게 막고, 실패하면 이유를 알려 준다.
mixin MesActionMixin<T extends StatefulWidget> on State<T> {
  bool mesBusy = false;

  Future<void> runMesAction(Future<void> Function() action) async {
    if (mesBusy) return;
    setState(() => mesBusy = true);
    await guardMes(action);
    if (mounted) setState(() => mesBusy = false);
  }

  Future<void> guardMes(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(koreanErrorMessage(e))));
    }
  }

  /// 처리는 끝났는데 목록만 못 받은 경우 — 실패로 보여 다시 누르지 않게 따로 알린다.
  Future<void> reloadMes(Future<void> Function() load) async {
    try {
      await load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('처리했습니다. 목록은 다시 불러오지 못했으니 화면을 다시 열어 주세요.'),
        ),
      );
    }
  }
}
