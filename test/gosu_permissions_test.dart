import 'package:coad_customer_calls/core/utils/gosu_permissions.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:flutter_test/flutter_test.dart';

AppUser _user(String name, {String role = 'user'}) =>
    AppUser(id: '1', name: name, role: role, permissions: const []);

GosuSalesCall _call({String? createdBy, String? assignedTo}) =>
    GosuSalesCall.fromJson({
      'id': 'c1',
      'created_by': createdBy,
      'assigned_to': assignedTo,
    });

void main() {
  test('전화 접수 삭제: 관리자·접수자·담당자만', () {
    final row = _call(createdBy: '김접수', assignedTo: '박담당, 이담당');
    expect(canDeleteGosuCall(_user('아무개', role: 'admin'), row), isTrue);
    expect(canDeleteGosuCall(_user('김접수'), row), isTrue);
    expect(canDeleteGosuCall(_user('이담당'), row), isTrue);
    expect(canDeleteGosuCall(_user('남의건'), row), isFalse);
    expect(canDeleteGosuCall(null, row), isFalse);
  });

  test('전화 접수 삭제: 담당·접수자가 비어 있으면 관리자만', () {
    final row = _call();
    expect(canDeleteGosuCall(_user(''), row), isFalse);
    expect(canDeleteGosuCall(_user('김접수'), row), isFalse);
    expect(canDeleteGosuCall(_user('관리', role: 'admin'), row), isTrue);
  });
}
