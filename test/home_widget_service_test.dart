import 'package:coad_customer_calls/services/home_widget_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HomeWidgetService.targetFromUri', () {
    test('위젯 주소의 target 을 읽는다', () {
      expect(
        HomeWidgetService.targetFromUri(
          Uri.parse('coadwidget://open?homeWidget&target=uncalled'),
        ),
        HomeWidgetService.targetUncalled,
      );
      expect(
        HomeWidgetService.targetFromUri(
          Uri.parse('coadwidget://open?homeWidget&target=home'),
        ),
        'home',
      );
    });

    test('target 이 없으면 host, 주소가 없으면 null', () {
      expect(
        HomeWidgetService.targetFromUri(Uri.parse('coadwidget://uncalled')),
        'uncalled',
      );
      expect(HomeWidgetService.targetFromUri(null), isNull);
      expect(HomeWidgetService.targetFromUri(Uri()), isNull);
    });
  });

  test('scope=team 이면 팀 전체로 연다', () {
    expect(
      HomeWidgetService.isTeamUri(
        Uri.parse('coadwidget://open?homeWidget&target=open&scope=team'),
      ),
      isTrue,
    );
    expect(
      HomeWidgetService.isTeamUri(
        Uri.parse('coadwidget://open?homeWidget&target=open&scope=mine'),
      ),
      isFalse,
    );
    expect(
      HomeWidgetService.listTargets,
      containsAll(<String>['open', 'uncalled', 'follow', 'intake']),
    );
    expect(HomeWidgetService.listTargets.contains('home'), isFalse);
  });

  test('withScope 는 숫자를 그대로 두고 범위만 바꾼다', () {
    const s = HomeWidgetStats(
      scope: HomeWidgetScope.mine,
      openTotal: 10,
      uncalled: 2,
      followToday: 3,
      intakeToday: 4,
    );
    final t = s.withScope(HomeWidgetScope.team);
    expect(t.scope, HomeWidgetScope.team);
    expect(
      [t.openTotal, t.uncalled, t.followToday, t.intakeToday],
      [10, 2, 3, 4],
    );
  });
}
