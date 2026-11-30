import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:flutter/material.dart';

/// 자동문의고수 목록을 열 때 담당자를 어떻게 고를지 (영업부 흐름 카드와 같은 규칙).
enum GosuAssigneeStart {
  /// 전체 그대로.
  all,

  /// 로그인한 사람 이름으로 된 건이 있으면 그 이름, 없으면 담당자 선택 시트.
  mine,

  /// 항상 담당자 선택 시트.
  pick,
}

const kGosuAllAssignees = '전체';
const kGosuNoAssignee = '미지정';

/// `assigned_to`·고수 '담당' 값 → 담당자별 건수. 여러 명이면 각자에 1건씩.
/// [kGosuAllAssignees]에는 전체 건수.
Map<String, int> gosuAssigneeCounts(Iterable<String?> values) {
  var total = 0;
  final counts = <String, int>{};
  for (final v in values) {
    total++;
    final names = parseGosuAssignees(v);
    if (names.isEmpty) {
      counts[kGosuNoAssignee] = (counts[kGosuNoAssignee] ?? 0) + 1;
    }
    for (final n in names) {
      counts[n] = (counts[n] ?? 0) + 1;
    }
  }
  return {kGosuAllAssignees: total, ...counts};
}

/// [assignee]가 null 또는 '전체'면 모두 통과.
bool gosuMatchesAssignee(String? value, String? assignee) {
  if (assignee == null || assignee == kGosuAllAssignees) return true;
  final names = parseGosuAssignees(value);
  if (assignee == kGosuNoAssignee) return names.isEmpty;
  return names.contains(assignee);
}

/// 로그인 이름으로 된 건이 있으면 그 이름, 없으면 '전체'.
String gosuDefaultAssignee(String? loginName, Map<String, int> counts) {
  final name = loginName?.trim() ?? '';
  if (name.isNotEmpty && (counts[name] ?? 0) > 0) return name;
  return kGosuAllAssignees;
}

/// 전체 → 내 이름 → 건수 많은 순 → 이름순.
List<String> gosuSortedAssignees(Map<String, int> counts, String first) {
  return counts.keys.toList()..sort((a, b) {
    if (a == kGosuAllAssignees) return -1;
    if (b == kGosuAllAssignees) return 1;
    if (a == first) return -1;
    if (b == first) return 1;
    if (a == kGosuNoAssignee) return 1;
    if (b == kGosuNoAssignee) return -1;
    final c = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
    return c != 0 ? c : a.compareTo(b);
  });
}

/// 담당자 선택 바텀시트. 고르지 않고 닫으면 null.
Future<String?> showGosuAssigneeSheet(
  BuildContext context, {
  required String title,
  required Map<String, int> counts,
  String? loginName,
  String? current,
}) {
  final mine = gosuDefaultAssignee(loginName, counts);
  final assignees = gosuSortedAssignees(counts, mine);
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).pop(mine),
                  icon: const Icon(Icons.check_circle_rounded),
                  label: Text('기본 선택: $mine'),
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: assignees.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                  itemBuilder: (context, i) {
                    final a = assignees[i];
                    final selected = a == (current ?? kGosuAllAssignees);
                    return ListTile(
                      onTap: () => Navigator.of(context).pop(a),
                      selected: selected,
                      leading: Icon(
                        a == kGosuAllAssignees
                            ? Icons.people_alt_rounded
                            : Icons.person_rounded,
                        color: scheme.primary,
                      ),
                      title: Text(
                        a,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: a == mine && a != kGosuAllAssignees
                          ? Text(
                              '로그인 기본 담당자',
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            )
                          : null,
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${counts[a] ?? 0}건',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 목록 위 '담당: 홍길동 3건 ▾' 칩 — 누르면 시트로 바꿈.
class GosuAssigneeChip extends StatelessWidget {
  const GosuAssigneeChip({
    super.key,
    required this.assignee,
    required this.count,
    required this.onTap,
  });

  final String assignee;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: ActionChip(
        avatar: Icon(
          assignee == kGosuAllAssignees
              ? Icons.people_alt_rounded
              : Icons.person_rounded,
          size: 18,
        ),
        label: Text('담당: $assignee · $count건  ▾'),
        onPressed: onTap,
      ),
    );
  }
}
