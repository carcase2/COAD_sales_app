import 'package:coad_customer_calls/core/constants/gosu_appsheet.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/utils/gosu_calls_utils.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/features/home/home_navigation.dart';
import 'package:coad_customer_calls/models/gosu_sales_call.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<GosuSalesCall?> showGosuFollowUpSheet({
  required BuildContext context,
  required WidgetRef ref,
  required GosuSalesCall row,
}) {
  return showModalBottomSheet<GosuSalesCall>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // 끌어내려 닫기는 확인 없이 바로 닫혀 입력하던 내용이 사라진다 —
    // 끄고, 바깥 탭·뒤로가기·닫기 버튼은 시트 안 PopScope 에서 확인받는다.
    enableDrag: false,
    builder: (ctx) => _GosuFollowUpSheet(row: row),
  );
}

class _GosuFollowUpSheet extends ConsumerStatefulWidget {
  const _GosuFollowUpSheet({required this.row});

  final GosuSalesCall row;

  @override
  ConsumerState<_GosuFollowUpSheet> createState() => _GosuFollowUpSheetState();
}

class _GosuFollowUpSheetState extends ConsumerState<_GosuFollowUpSheet> {
  final _contentCtrl = TextEditingController();
  String _followResult = kGosuProgressOpen;
  String? _nextDate;

  /// 직접 고른 날짜는 늦게 온 상세 조회가 덮어쓰지 않는다.
  bool _dateTouched = false;
  bool _saving = false;
  String? _error;
  GosuSalesCall? _resolved;

  /// 이전 팔로업은 최근 2건만 먼저 보여 준다 (입력란까지 길게 스크롤하지 않게).
  bool _showAllHistory = false;
  bool _hasContent = false;
  static const int _recentHistoryCount = 2;

  GosuSalesCall get _row => _resolved ?? widget.row;

  @override
  void initState() {
    super.initState();
    // 지난 예정일은 채워 두지 않는다 — 그대로 저장하면 기록을 남겨도 계속 '지연'으로 남는다.
    final due = widget.row.followCalendarDateKey;
    _nextDate = due.isEmpty || due.compareTo(todayYmdSeoul()) < 0 ? null : due;
    _contentCtrl.addListener(_onContentChanged);
    _loadDetail();
  }

  void _onContentChanged() {
    final has = _contentCtrl.text.trim().isNotEmpty;
    if (has != _hasContent) setState(() => _hasContent = has);
  }

  /// 입력한 내용이 있는데 닫으려 할 때.
  Future<void> _confirmClose() async {
    if (_saving) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('팔로업 입력 닫기'),
        content: const Text('입력한 내용이 저장되지 않습니다. 닫을까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('계속 입력'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  Future<void> _loadDetail() async {
    try {
      final detailed = await ref
          .read(gosuSalesCallsRepositoryProvider)
          .fetchById(widget.row.id);
      if (!mounted) return;
      setState(() {
        _resolved = detailed;
        final due = detailed.followCalendarDateKey;
        if (!_dateTouched &&
            due.isNotEmpty &&
            due.compareTo(todayYmdSeoul()) >= 0) {
          _nextDate = due;
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _contentCtrl.dispose();
    super.dispose();
  }

  bool get _nextDateIsPast =>
      _nextDate != null && _nextDate!.compareTo(todayYmdSeoul()) < 0;

  String _nextDueHint() {
    final diff = dayDiffFromTodayYmd(_nextDate ?? '');
    if (diff == null) return '';
    if (diff < 0) return '이미 지난 날짜입니다';
    if (diff == 0) return '오늘';
    if (diff == 1) return '내일';
    return '$diff일 뒤';
  }

  int get _nextStage =>
      getNextGosuFollowUpStage(_row.callHistory.length, _row.callStage);

  Future<void> _pickDate() async {
    final today = DateTime.tryParse(todayYmdSeoul()) ?? DateTime.now();
    final initial = DateTime.tryParse(_nextDate ?? todayYmdSeoul()) ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(today) ? today : initial,
      firstDate: today,
      lastDate: DateTime(2035),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _dateTouched = true;
      _nextDate =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    });
  }

  /// 오늘부터 [days]일 뒤. 주말이면 다음 월요일로 민다.
  void _pickQuick(int days) {
    setState(() {
      _dateTouched = true;
      _nextDate = ensureWorkdayForward(addDaysToYmd(todayYmdSeoul(), days));
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final user = ref.read(authControllerProvider);
      final saved = await ref
          .read(gosuSalesCallsRepositoryProvider)
          .saveFollowUp(
            current: _row,
            consultationContent: _contentCtrl.text,
            followResult: _followResult,
            nextScheduledDate: _nextDate,
            createdBy: user?.name ?? '시스템',
          );
      invalidateHomeSalesCaches(ref.invalidate);
      if (!mounted) return;
      Navigator.pop(context, saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = koreanErrorMessage(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final history = _row.callHistory;
    final hiddenCount = history.length > _recentHistoryCount
        ? history.length - _recentHistoryCount
        : 0;
    final shownHistory = _showAllHistory || hiddenCount == 0
        ? history
        : history.sublist(hiddenCount);
    return PopScope(
      canPop: !_hasContent && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirmClose();
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottom),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${gosuStageLabel(_nextStage)} 입력',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '닫기',
                    onPressed: _saving
                        ? null
                        : () => Navigator.maybePop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                '${_row.displayName} · ${_row.displayPhone}',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '문의 내용',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: accent,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _row.inquiryContent?.trim().isNotEmpty == true
                          ? _row.inquiryContent!.trim()
                          : '문의 내용 없음',
                    ),
                  ],
                ),
              ),
              if (history.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '이전 팔로업 (${history.length}회)',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (hiddenCount > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () =>
                          setState(() => _showAllHistory = !_showAllHistory),
                      icon: Icon(
                        _showAllHistory
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _showAllHistory
                            ? '이전 기록 접기'
                            : '이전 기록 $hiddenCount건 더 보기',
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 8),
                for (final h in shownHistory)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        border: Border.all(color: scheme.outlineVariant),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                gosuStageLabel(h.callStage),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  h.followResult,
                                  textAlign: TextAlign.end,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: h.followResult == kGosuProgressClosed
                                        ? scheme.onSurfaceVariant
                                        : const Color(0xFFB45309),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(h.consultationContent),
                        ],
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _contentCtrl,
                minLines: 4,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: '${gosuStageLabel(_nextStage)} 내용 *',
                  hintText: '통화·처리 내용을 입력하세요.',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                '처리 결과',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _ResultChip(
                      label: '진행중',
                      selected: _followResult == kGosuProgressOpen,
                      color: const Color(0xFFF59E0B),
                      onTap: () =>
                          setState(() => _followResult = kGosuProgressOpen),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ResultChip(
                      label: '종료',
                      selected: _followResult == kGosuProgressClosed,
                      color: const Color(0xFF334155),
                      onTap: () =>
                          setState(() => _followResult = kGosuProgressClosed),
                    ),
                  ),
                ],
              ),
              if (_followResult == kGosuProgressOpen) ...[
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    '다음 팔로업 예정일 *',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    _nextDate == null
                        ? '날짜를 선택하세요'
                        : '${formatYmdFlowLabelKo(_nextDate!)} · ${_nextDueHint()}',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _nextDateIsPast ? scheme.error : null,
                    ),
                  ),
                  trailing: const Icon(Icons.event_rounded),
                  onTap: _pickDate,
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final q in const [
                      ('내일', 1),
                      ('3일 뒤', 3),
                      ('1주 뒤', 7),
                      ('2주 뒤', 14),
                      ('한 달 뒤', 30),
                    ])
                      ActionChip(
                        label: Text(q.$1),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _pickQuick(q.$2),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '예정일은 팔로업 달력에 표시되고, 그날 9시부터 담당자에게 알림이 갑니다.',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: scheme.error)),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  minimumSize: const Size.fromHeight(
                    AppTokens.primaryCtaHeight,
                  ),
                ),
                child: Text(_saving ? '저장 중…' : '$_nextStage차 저장'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultChip extends StatelessWidget {
  const _ResultChip({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? color : color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: selected ? Colors.white : color,
            ),
          ),
        ),
      ),
    );
  }
}
