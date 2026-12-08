import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coad_customer_calls/features/contract/contract_request_page.dart';

void main() {
  testWidgets('계약서 작성 화면: 미리보기·요청하기가 아래에 고정되고 구역 바로 가기가 있다', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ContractRequestFormPage()),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 맨 위에서도 아래 버튼이 보인다 (스크롤하지 않아도)
    expect(find.text('미리보기'), findsOneWidget);
    expect(find.text('요청하기'), findsOneWidget);
    final bottom = tester.getRect(find.text('요청하기'));
    expect(bottom.bottom, lessThanOrEqualTo(640));

    // 「6 발송 · 메모」를 누르면 그 구역으로 내려간다
    await tester.drag(find.text('1 첨부 서류'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6 발송 · 메모'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.text('6. 발송 · 메모'));
    expect(title.top, greaterThan(0));
    expect(title.bottom, lessThan(640));
    // 내려가도 버튼은 그대로
    expect(find.text('요청하기').hitTestable(), findsOneWidget);

    // 빠른 입력 칩이 칸을 채운다
    await tester.ensureVisible(find.text('하드웨어 1년'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('하드웨어 1년'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '하드웨어 1년'), findsOneWidget);
  });
}
