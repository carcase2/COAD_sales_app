import 'package:coad_customer_calls/core/utils/admin_permissions.dart';
import 'package:coad_customer_calls/core/utils/call_permissions.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/support_permissions.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';

/// 자동문의고수 메뉴 접근.
/// 웹 `gosu_calls` 권한 + 영업부·고객지원팀에서도 열 수 있게 한다.
bool canAccessGosuCalls(AppUser? user) {
  if (user == null) return false;
  if (isAppAdmin(user)) return true;
  final group = user.groupName?.trim();
  if (group == '자동문의고수') return true;
  final p = user.permissions;
  if (p.contains('all') || p.contains('gosu_calls')) return true;
  if (canAccessCustomerSupport(user)) return true;
  return canAccessSalesCalls(user);
}

/// 전화 접수 삭제: 관리자 · 접수한 사람 · 담당자만.
/// 삭제하면 팔로업 이력까지 사라지고 되돌릴 수 없어, 메뉴에 들어올 수 있는 아무나 지우지 못하게 한다.
/// (로그인이 커스텀 users 테이블이라 DB 에서는 막을 수 없다 — 앱에서 거른다.)
bool canDeleteGosuCall(AppUser? user, GosuSalesCall row) {
  if (user == null) return false;
  if (isAppAdmin(user)) return true;
  final name = user.name.trim();
  if (name.isEmpty) return false;
  if ((row.createdBy ?? '').trim() == name) return true;
  return parseGosuAssignees(row.assignedTo).contains(name);
}
