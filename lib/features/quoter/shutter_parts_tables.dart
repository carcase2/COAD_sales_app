import 'package:coad_customer_calls/features/quoter/shutter_calculator.dart';
import 'package:flutter/material.dart';

String _comma(num v) => v.toStringAsFixed(0).replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]},',
);

/// 같은 크기에서 일반·단열 22mm·단열 20mm 에 들어가는 부품을 나란히 보여 준다 (인트라넷과 같은 표).
class ShutterPartsComparisonTable extends StatelessWidget {
  const ShutterPartsComparisonTable({
    super.key,
    required this.widthMm,
    required this.heightMm,
    required this.isInsulated,
    required this.slatMm,
  });

  final double widthMm;
  final double heightMm;

  /// 지금 견적의 스라트 — 그 칸을 색으로 표시한다.
  final bool isInsulated;
  final int slatMm;

  @override
  Widget build(BuildContext context) {
    final specs = ShutterCalculator.partsComparison(widthMm, heightMm);
    final active = specs.indexWhere(
      (s) => s.isInsulated == isInsulated && (!isInsulated || s.slatMm == slatMm),
    );
    return _CriteriaTable(
      title: '일반·단열 부품 비교',
      subtitle: '같은 크기에서 스라트별로 들어가는 부품입니다. 색칠된 칸이 현재 견적입니다.',
      headers: ['부품', for (final s in specs) '${s.label}\n${s.maker}'],
      rows: [
        ['추정 무게', for (final s in specs) '${s.weightKg.toStringAsFixed(1)} kg'],
        ['롤파이프', for (final s in specs) s.rollPipe],
        ['모터', for (final s in specs) s.motor],
        ['소비전력', for (final s in specs) s.power],
        ['셔터박스', for (final s in specs) s.boxSize],
        ['브라켓', for (final s in specs) s.bracket],
      ],
      highlightColumn: active < 0 ? null : active + 1,
    );
  }
}

/// 셔터 부품 선정 기준표 — 인트라넷 견적기의 「선정 기준표」와 같은 내용.
Future<void> showShutterCriteriaSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * 0.85,
      child: const ShutterCriteriaView(),
    ),
  );
}

class ShutterCriteriaView extends StatelessWidget {
  const ShutterCriteriaView({super.key});

  static List<List<String>> get _rollPipeRows {
    const byWidth = ShutterCalculator.rollPipeInchByWidth;
    const byWeight = ShutterCalculator.rollPipeInchByWeight;
    return [
      for (final (width, inch) in byWidth)
        [
          '$inch인치',
          '${_comma(width)} 이하',
          '${_comma(byWeight.firstWhere((e) => e.$2 == inch).$1)} 이하',
        ],
      [
        '별도 문의',
        '${_comma(byWidth.last.$1)} 초과',
        '${_comma(byWeight.last.$1)} 초과',
      ],
    ];
  }

  static List<List<String>> get _motorRows {
    const motors = ShutterCalculator.motorByWeight;
    return [
      for (final (max, model) in motors)
        ['${_comma(max)} 이하', model, ShutterCalculator.motorPowerByModel(model)],
      ['${_comma(motors.last.$1)} 초과', '별도 문의', '-'],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final note = TextStyle(
      fontSize: 12.5,
      height: 1.5,
      fontWeight: FontWeight.w600,
      color: scheme.onSurfaceVariant,
    );
    const gap = SizedBox(height: 14);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        const Text(
          '셔터 부품 선정 기준표',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        Text(
          '브라켓·셔터박스는 높이로, 롤파이프는 폭과 무게로, 모터는 무게로 정합니다.',
          style: note,
        ),
        gap,
        const _CriteriaTable(
          title: '1. 단열 — 높이별 브라켓·셔터박스',
          headers: ['22mm 높이', '20mm 높이\n(명진)', '브라켓', '셔터박스'],
          rows: [
            ['2,000 이하', '2,300 이하', 'KEM-300, KEM-400', '650×505'],
            ['3,500 이하', '3,800 이하', 'KEM-500, KEM-600, 주문형', '700×555'],
            [
              '5,500 이하',
              '5,800 이하',
              'KEM-500B 또는 KEM-800 ※',
              '700×555 / 800×655 ※',
            ],
            ['8,000 이하', '8,300 이하', 'KEM-800', '800×655'],
            ['9,000 이하', '9,300 이하', 'KEM-1000', '855×700'],
            ['9,000 초과', '9,300 초과', '해당 없음', '905×750'],
          ],
        ),
        gap,
        const _CriteriaTable(
          title: '2. 일반 — 높이별 브라켓·셔터박스 (제조사 공통)',
          headers: ['높이 (mm)', '브라켓', '셔터박스'],
          rows: [
            ['2,000 이하', 'KEM-150', '650×505'],
            ['2,500 이하', 'KEM-300, KEM-400', '650×505'],
            ['3,000 이하', 'KEM-300, KEM-400, 주문형', '650×505'],
            ['5,000 이하', 'KEM-500, 주문형', '700×555'],
            ['9,000 미만', 'KEM-500B 또는 KEM-800 ※', '700×555 / 800×655 ※'],
            ['9,000 이상', '해당 없음', '855×700'],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '※ 모터에 따라 하나로 정해집니다.\n'
          '· 모터가 KEM-800보다 작으면 KEM-500B 브라켓, 700×555 박스\n'
          '· 모터가 KEM-800 이상이면 KEM-800 브라켓, 800×655 박스\n'
          '· 모터가 KEM-1000 이상이면 높이와 상관없이 셔터박스는 별도 문의',
          style: note,
        ),
        gap,
        _CriteriaTable(
          title: '3. 롤파이프 — 폭·무게 중 큰 인치',
          headers: const ['롤파이프', '폭 (mm)', '추정 무게 (kg)'],
          rows: _rollPipeRows,
        ),
        gap,
        _CriteriaTable(
          title: '4. 모터 — 추정 무게별 (안전 마진 10% 적용)',
          headers: const ['추정 무게 (kg)', '모터', '소비전력'],
          rows: _motorRows,
        ),
        const SizedBox(height: 8),
        Text(
          '· 롤파이프가 8인치 이상이면 모터를 한 단계 올립니다.\n'
          '· 추정 무게(kg) = (폭 + 100) × (높이 + 500) × ㎡당 무게 ÷ 1,000,000\n'
          '· ㎡당 무게: 일반 10kg, 단열 22mm(비와이메탈·그 외) 15kg, 단열 20mm(명진) 17kg\n'
          '· 셔터박스 크기는 Deep × Height(mm)입니다.\n'
          '· 철제방화·스크린방화는 브라켓·셔터박스 선정 대상이 아닙니다.',
          style: note,
        ),
      ],
    );
  }
}

class _CriteriaTable extends StatelessWidget {
  const _CriteriaTable({
    required this.title,
    required this.headers,
    required this.rows,
    this.subtitle,
    this.highlightColumn,
  });

  final String title;
  final String? subtitle;
  final List<String> headers;
  final List<List<String>> rows;
  final int? highlightColumn;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget cell(String text, int column, {required bool header}) => Container(
      color: column == highlightColumn
          ? scheme.primaryContainer.withValues(alpha: 0.55)
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.3,
          fontWeight: header ? FontWeight.w800 : FontWeight.w600,
          color: header ? scheme.onSurfaceVariant : scheme.onSurface,
        ),
      ),
    );

    TableRow row(List<String> cells, {required bool header}) => TableRow(
      children: [
        for (final (i, text) in cells.indexed)
          TableCell(
            verticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
            child: cell(text, i, header: header),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
        ),
        if (subtitle case final text?) ...[
          const SizedBox(height: 2),
          Text(
            text,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 6),
        Table(
          border: TableBorder.all(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
          children: [
            row(headers, header: true),
            for (final r in rows) row(r, header: false),
          ],
        ),
      ],
    );
  }
}
