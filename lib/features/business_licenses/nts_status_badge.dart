import 'package:coad_customer_calls/models/business_license.dart';
import 'package:flutter/material.dart';

/// 국세청 상태 색 (영업중 초록 · 휴업 주황 · 폐업 빨강 · 미등록 회색)
Color ntsStatusColor(NtsBizStatus s) => switch (s) {
  NtsBizStatus.active => const Color(0xFF15803D),
  NtsBizStatus.suspended => const Color(0xFFD97706),
  NtsBizStatus.closed => const Color(0xFFDC2626),
  NtsBizStatus.unregistered => const Color(0xFF64748B),
};

/// "폐업 2026.11.11" 처럼 상태 + 폐업일
String ntsStatusText(BusinessLicense l) {
  final s = l.ntsStatus;
  if (s == null) return '조회 전';
  final d = l.ntsClosedOn;
  if (s == NtsBizStatus.closed && d != null) {
    return '${s.label} ${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
  }
  return s.label;
}

/// 사업자등록증 국세청 상태 배지. 조회 전이면 아무것도 그리지 않는다.
class NtsStatusBadge extends StatelessWidget {
  const NtsStatusBadge({super.key, required this.license, this.dense = false});

  final BusinessLicense license;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final s = license.ntsStatus;
    if (s == null) return const SizedBox.shrink();
    final color = ntsStatusColor(s);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 6 : 8,
        vertical: dense ? 1 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        dense ? s.label : ntsStatusText(license),
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w800,
          fontSize: dense ? 11 : 12,
        ),
      ),
    );
  }
}
