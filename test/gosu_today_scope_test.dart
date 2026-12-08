import 'package:coad_customer_calls/features/home/gosu_today_desk.dart';
import 'package:coad_customer_calls/features/home/home_today_action_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('오늘 조치 범위: 고른 적 없으면 내 담당 건이 있을 때만 「내 담당」', () {
    expect(
      resolveGosuTodayScope(saved: null, mineCount: 3),
      GosuTodayScope.mine,
    );
    // 담당 건이 없는 사람(관리자 등)은 빈 목록 대신 전체
    expect(resolveGosuTodayScope(saved: null, mineCount: 0), GosuTodayScope.all);
  });

  test('오늘 조치 범위: 고른 쪽을 그대로 따른다', () {
    expect(
      resolveGosuTodayScope(saved: GosuTodayScope.all, mineCount: 3),
      GosuTodayScope.all,
    );
    expect(
      resolveGosuTodayScope(saved: GosuTodayScope.mine, mineCount: 0),
      GosuTodayScope.mine,
    );
  });

  testWidgets('오늘 조치 목록: 비어 있어도 전환 칸과 안내가 보인다 (좁은 화면)', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeTodayActionList(
            items: const [],
            onTapItem: (_) {},
            onTapAction: (_) {},
            emptyMessage: '내 담당 오늘 팔로업·일정이 없습니다',
            emptyHint: '「전체」를 누르면 다른 담당자 건 41건을 볼 수 있습니다.',
            trailing: const Text('내 담당 0 전체 41'),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('내 담당 0 전체 41'), findsOneWidget);
    expect(find.textContaining('다른 담당자 건 41건'), findsOneWidget);
  });
}
