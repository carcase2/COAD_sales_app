import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:flutter/material.dart';

/// 고수 팔로업 예정일 고르기 — 날짜 선택 + 빠른 버튼(내일·3일 뒤 …).
/// 접수 등록(1차)과 팔로업 입력(다음 차수)이 같이 쓴다.
class GosuFollowDateField extends StatelessWidget {
  const GosuFollowDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;

  /// yyyy-MM-dd. 아직 고르지 않았으면 null.
  final String? value;
  final ValueChanged<String> onChanged;

  static const _quick = [
    ('내일', 1),
    ('3일 뒤', 3),
    ('1주 뒤', 7),
    ('2주 뒤', 14),
    ('한 달 뒤', 30),
  ];

  String _dueHint(String ymd) {
    final diff = dayDiffFromTodayYmd(ymd);
    if (diff == null) return '';
    if (diff < 0) return '이미 지난 날짜입니다';
    if (diff == 0) return '오늘';
    if (diff == 1) return '내일';
    return '$diff일 뒤';
  }

  Future<void> _pickDate(BuildContext context) async {
    final today = DateTime.tryParse(todayYmdSeoul()) ?? DateTime.now();
    final initial = DateTime.tryParse(value ?? '') ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(today) ? today : initial,
      firstDate: today,
      lastDate: DateTime(2035),
    );
    if (picked == null || !context.mounted) return;
    onChanged(
      '${picked.year.toString().padLeft(4, '0')}-'
      '${picked.month.toString().padLeft(2, '0')}-'
      '${picked.day.toString().padLeft(2, '0')}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ymd = value;
    final isPast = ymd != null && ymd.compareTo(todayYmdSeoul()) < 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          subtitle: Text(
            ymd == null
                ? '날짜를 선택하세요'
                : '${formatYmdFlowLabelKo(ymd)} · ${_dueHint(ymd)}',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: isPast ? scheme.error : null,
            ),
          ),
          trailing: const Icon(Icons.event_rounded),
          onTap: () => _pickDate(context),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (text, days) in _quick)
              ActionChip(
                label: Text(text),
                visualDensity: VisualDensity.compact,
                // 주말이면 다음 월요일로 민다.
                onPressed: () => onChanged(
                  ensureWorkdayForward(addDaysToYmd(todayYmdSeoul(), days)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '예정일은 팔로업 달력에 표시되고, 그날 9시부터 담당자에게 알림이 갑니다.',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
