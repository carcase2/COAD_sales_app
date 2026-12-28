import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/data/auth_repository.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_call_create_screen.dart';
import 'package:coad_customer_calls/features/sales_calls/master_data_provider.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/models/master_data.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthRepo extends Fake implements AuthRepository {
  @override
  AppUser? get user =>
      AppUser(id: '1', name: '홍길동', role: 'user', permissions: const []);
}

class _FakeGosuRepo extends Fake implements GosuSalesCallsRepository {
  final saved = <({bool close, String? date})>[];

  @override
  Future<List<String>> fetchAssignees() async => ['홍길동'];

  @override
  Future<List<GosuSalesCall>> findByPhone(String phone, {int limit = 8}) async =>
      const [];

  @override
  Future<GosuSalesCall> createCall({
    required String customerName,
    required String customerPhone,
    required String inquiryContent,
    String? productCategoryName,
    int? productCategoryId,
    String? inquiryMethodName,
    int? inquiryMethodId,
    String? inquiryKind,
    int? regionId,
    String? regionSido,
    String? regionName,
    String? regionManager,
    String? regionBranchType,
    String? regionLabel,
    String? assignedTo,
    required String createdBy,
    List<String> images = const [],
    bool closeImmediately = false,
    String closeNote = '',
    String? firstFollowUpDate,
  }) async {
    saved.add((close: closeImmediately, date: firstFollowUpDate));
    // 저장 뒤 상세 화면·푸시까지 가지 않게 여기서 멈춘다.
    throw Exception('test');
  }
}

Future<_FakeGosuRepo> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _FakeGosuRepo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith(
          (_) => AuthController(_FakeAuthRepo()),
        ),
        gosuSalesCallsRepositoryProvider.overrideWithValue(repo),
        salesCallCreateMasterDataProvider.overrideWith(
          (_) async => MasterDataBundle(
            productCategories: const [],
            inquiryMethods: const [],
            regions: const [],
          ),
        ),
      ],
      child: const MaterialApp(home: GosuCallCreateScreen()),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(
    find.widgetWithText(TextFormField, '연락처 *'),
    '01012345678',
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, '문의 내용 *'),
    '자동문 문의',
  );
  await tester.pumpAndSettle(const Duration(seconds: 1));
  return repo;
}

Future<void> _submit(WidgetTester tester) async {
  await tester.tap(find.text('접수 등록'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('1차 팔로업 예정일이 비면 저장하지 않고 알린다', (tester) async {
    final repo = await _open(tester);
    await _submit(tester);
    expect(repo.saved, isEmpty);
    expect(find.text('1차 팔로업 예정일을 입력해주세요.'), findsOneWidget);
  });

  testWidgets('예정일을 고르면 그 날짜로 저장한다', (tester) async {
    final repo = await _open(tester);
    await tester.tap(find.text('1주 뒤'));
    await tester.pump();
    await _submit(tester);
    expect(repo.saved, [
      (
        close: false,
        date: ensureWorkdayForward(addDaysToYmd(todayYmdSeoul(), 7)),
      ),
    ]);
  });

  testWidgets('간단 문의를 켜면 예정일 칸이 사라지고 날짜 없이 저장한다', (tester) async {
    final repo = await _open(tester);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('1차 팔로업 예정일 *'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, '처리·안내 내용 *'),
      '안내함',
    );
    await _submit(tester);
    expect(repo.saved, [(close: true, date: null)]);
  });
}
