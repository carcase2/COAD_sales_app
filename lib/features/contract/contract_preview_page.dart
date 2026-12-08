import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'package:coad_customer_calls/features/contract/contract_document.dart';
import 'package:coad_customer_calls/features/contract/contract_request_model.dart';
import 'package:coad_customer_calls/features/contract/contract_request_repository.dart';
import 'package:coad_customer_calls/providers.dart';

/// A4 (pt). 페이지를 이 크기로 그려 사진으로 찍은 뒤 PDF 쪽으로 넣는다.
const double _pageW = 595;
const double _pageH = 842;
const double _marginX = 40;
const double _marginTop = 40;
const double _marginBottom = 46;
const double _termsTitleH = 38;
const double _blockGap = 7;
const _ink = Color(0xFF111111);
const _line = Color(0xFF444444);

/// 계약서 미리보기 (요청 내용 → 엑셀 양식과 같은 모양). PDF 로 저장·공유할 수 있다.
class ContractPreviewPage extends ConsumerStatefulWidget {
  const ContractPreviewPage({super.key, required this.fields});

  final ContractFields fields;

  @override
  ConsumerState<ContractPreviewPage> createState() =>
      _ContractPreviewPageState();
}

class _ContractPreviewPageState extends ConsumerState<ContractPreviewPage> {
  ContractTerms? _terms;
  bool _busy = false;
  final List<GlobalKey> _keys = [];
  late final ContractPaperData _data = ContractPaperData.from(widget.fields);

  @override
  void initState() {
    super.initState();
    unawaited(_loadTerms());
  }

  Future<void> _loadTerms() async {
    final uid = ref.read(authControllerProvider)?.id ?? '';
    final t = await ref.read(contractRequestRepositoryProvider).terms(uid);
    if (mounted) setState(() => _terms = t);
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<File> _buildPdf() async {
    await WidgetsBinding.instance.endOfFrame;
    final doc = pw.Document(title: '코아드 자동문 공사계약서', author: '㈜코아드');
    for (final k in _keys) {
      final boundary =
          k.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) continue;
      final image = await boundary.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png == null) continue;
      final img = pw.MemoryImage(png.buffer.asUint8List());
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(img, fit: pw.BoxFit.fill),
        ),
      );
    }
    final bytes = await doc.save();
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/${contractPdfFileName(widget.fields)}');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  Future<void> _run(Future<void> Function(File pdf) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(await _buildPdf());
    } catch (e) {
      if (mounted) {
        _snack(
          'PDF를 만들지 못했습니다: ${e.toString().replaceFirst('Exception: ', '')}',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(File pdf) async {
    final name = pdf.uri.pathSegments.last;
    await FileSaver.instance.saveFile(
      name: name.replaceAll(RegExp(r'\.pdf$'), ''),
      bytes: await pdf.readAsBytes(),
      fileExtension: 'pdf',
      mimeType: MimeType.pdf,
    );
    if (mounted) _snack('PDF를 저장했습니다 (다운로드 폴더): $name');
  }

  Future<void> _share(File pdf) async {
    final name = pdf.uri.pathSegments.last;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(pdf.path, mimeType: 'application/pdf', name: name)],
        subject: name.replaceAll(RegExp(r'\.pdf$'), ''),
      ),
    );
  }

  /// 한 쪽을 화면 가득 띄워 두 손가락으로 키워 본다 (폰에서는 글자가 작다)
  void _zoom(Widget page, int no, int total) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (c) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Text(
                '$no / $total쪽',
                style: const TextStyle(color: Colors.white),
              ),
            ),
            body: InteractiveViewer(
              minScale: 1,
              maxScale: 6,
              child: Center(
                child: FittedBox(
                  child: MediaQuery(
                    data: MediaQuery.of(
                      c,
                    ).copyWith(textScaler: TextScaler.noScaling),
                    child: Container(
                      width: _pageW,
                      height: _pageH,
                      color: Colors.white,
                      child: page,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 화면에 그릴 때와 쪽 나눌 때 같은 글꼴·줄 간격·언어로 재야 넘치지 않는다
    // 이 context 는 Scaffold 바깥이라 DefaultTextStyle 을 쓰면 Flutter 의 「글꼴 없음」
    // 표시용 스타일(노란 밑줄·아주 굵은 글씨)이 그대로 종이에 찍힌다. 테마 글꼴을 쓴다.
    final base = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .merge(
          const TextStyle(
            color: _ink,
            height: 1.4,
            fontSize: 9.5,
            letterSpacing: 0,
            wordSpacing: 0,
            fontWeight: FontWeight.w400,
            decoration: TextDecoration.none,
          ),
        );
    final locale = Localizations.maybeLocaleOf(context);
    final terms = _terms;
    final termPages = terms == null || terms.articles.isEmpty
        ? const <List<_TermsBlock>>[]
        : _paginateTerms(terms.articles, base, locale);
    final pages = <Widget>[
      _ContractFirstPage(data: _data, base: base),
      for (var i = 0; i < termPages.length; i++)
        _TermsPage(
          blocks: termPages[i],
          base: base,
          first: i == 0,
          pageNo: i + 1,
          version: terms?.version,
        ),
    ];
    while (_keys.length < pages.length) {
      _keys.add(GlobalKey());
    }

    return Scaffold(
      backgroundColor: scheme.surfaceContainerHighest,
      appBar: AppBar(title: const Text('계약서 미리보기')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                terms == null
                    ? '일반조건을 불러오는 중…'
                    : terms.articles.isEmpty
                    ? '일반조건을 불러오지 못해 계약서 1쪽만 보입니다.'
                    : '요청 내용으로 채운 계약서입니다 (일반조건 ${terms.version != null ? '제${terms.version}판' : ''}). '
                          '총무가 보내는 엑셀 계약서와 같은 내용입니다.\n쪽을 누르면 크게 볼 수 있습니다.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            for (var i = 0; i < pages.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: GestureDetector(
                    onTap: () => _zoom(pages[i], i + 1, pages.length),
                    child: FittedBox(
                      child: RepaintBoundary(
                        key: _keys[i],
                        child: MediaQuery(
                          data: MediaQuery.of(
                            context,
                          ).copyWith(textScaler: TextScaler.noScaling),
                          child: Container(
                            width: _pageW,
                            height: _pageH,
                            color: Colors.white,
                            child: pages[i],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy || terms == null ? null : () => _run(_share),
                  icon: const Icon(Icons.ios_share_rounded),
                  label: const Text('PDF 공유'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy || terms == null ? null : () => _run(_save),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded),
                  label: Text(_busy ? 'PDF 만드는 중…' : 'PDF 저장'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* ---------- 1쪽: 계약서 ---------- */

class _ContractFirstPage extends StatelessWidget {
  const _ContractFirstPage({required this.data, required this.base});

  final ContractPaperData data;
  final TextStyle base;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final bold = base.copyWith(fontWeight: FontWeight.w700);
    final small = base.copyWith(fontSize: 8.3);

    Widget row(String label, Widget value, {double indent = 0}) => Padding(
      padding: EdgeInsets.only(left: indent, bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: indent == 0 ? bold : base),
          const SizedBox(width: 6),
          Expanded(child: value),
        ],
      ),
    );
    Widget fill(String v) => Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _line, width: 0.5)),
      ),
      padding: const EdgeInsets.only(bottom: 1),
      child: Text(v.isEmpty ? ' ' : v, style: base),
    );
    Widget para(String text, {double indent = 14, TextStyle? style}) => Padding(
      padding: EdgeInsets.only(left: indent, bottom: 4),
      child: Text(text, style: style ?? small),
    );

    TableRow payRow(List<String> c, {bool head = false}) => TableRow(
      decoration: head ? const BoxDecoration(color: Color(0xFFEFEFEF)) : null,
      children: [
        for (final t in c)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            child: Text(
              t,
              textAlign: TextAlign.center,
              style: head ? bold.copyWith(fontSize: 9) : base,
            ),
          ),
      ],
    );

    final n = d.isCompany ? (9, 10) : (7, 8);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Text(
            '코아드 자동문 공사계약서',
            style: base.copyWith(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
            ),
          ),
        ),
        const SizedBox(height: 16),
        row(
          '1. 공 사 명 :',
          Row(
            children: [
              Expanded(child: fill(d.title)),
              Text('  설치공사', style: base),
            ],
          ),
        ),
        row('2. 공사장소 :', fill(d.siteAddress)),
        row(
          '3. 범위 및 수량 :',
          Row(
            children: [
              Expanded(child: fill(d.itemName)),
              Text('  총 ', style: base),
              SizedBox(width: 34, child: fill(d.totalQty)),
              Text(' SET에 대한 일체공사', style: base),
            ],
          ),
        ),
        row('4. 제품스펙', const SizedBox()),
        row('4.1 모 델 명 :', fill(d.model), indent: 14),
        row('4.2 색상 및 수량 :', fill(d.colorQty), indent: 14),
        row('4.3 옵   션 :', fill(''), indent: 14),
        row(
          '5. 공사기간 :',
          Row(
            children: [
              Expanded(child: fill(d.periodStart)),
              Text('  ~  ', style: base),
              Expanded(child: fill(d.periodEnd)),
            ],
          ),
        ),
        row('6. 계약금액 :', fill(d.amountLine)),
        const SizedBox(height: 2),
        Table(
          border: TableBorder.all(color: _line, width: 0.6),
          columnWidths: const {
            0: FlexColumnWidth(1.1),
            1: FlexColumnWidth(0.9),
            2: FlexColumnWidth(1.6),
            3: FlexColumnWidth(1.6),
            4: FlexColumnWidth(1.0),
          },
          children: [
            payRow(['구분', '지급 비율', '지급 금액', '지급 시기', '비 고'], head: true),
            payRow([
              '1. 선급금',
              d.advanceRate,
              d.advanceAmount,
              d.advanceWhen,
              '',
            ]),
            payRow([
              '2. 기성금',
              d.progressRate,
              d.progressAmount,
              d.progressWhen,
              '',
            ]),
          ],
        ),
        const SizedBox(height: 6),
        if (d.isCompany) ...[
          para(
            '6.1 선급금이행증권 발행 필요시 체크 ( ${d.advanceBond ? 'V' : '   '} ) _ 보증금액 : 선급금 전액',
            style: base,
          ),
          row('7. 계약이행보증금', const SizedBox()),
          para(
            ': 총 계약금의 ( ${d.performanceRate.isEmpty ? '    ' : d.performanceRate} ) %,  '
            '${d.performanceWords} ( ${d.performanceAmount.isEmpty ? '            ' : d.performanceAmount} 원 )',
            style: base,
          ),
          row('8. 하자보증금', const SizedBox()),
          para(
            ': 총 계약금의 ( ${d.defectRate.isEmpty ? '    ' : d.defectRate} ) %,  '
            '${d.defectWords} ( ${d.defectAmount.isEmpty ? '            ' : d.defectAmount} 원 )',
            style: base,
          ),
          para(': 하자담보책임기간 준공일로부터 ( ${d.defectPeriod} )', style: base),
        ],
        row(
          d.isCompany ? '${n.$1}. 지연이자율 : 연 15%' : '${n.$1}. 지연이자율 : 15 %',
          const SizedBox(),
        ),
        para(
          '(기성금 지급일시 또는 협의에 의한 대금지급 일로부터 30일이 지난 시점부터 지연이자 발생 '
          '공정거래위원회고시 “선급금등 지연지급 시의 지연이율 15.5%” 기준)',
        ),
        row('${n.$2}. 제품제작 완료 통보 의무 및 설치 지연시 보상', const SizedBox()),
        para(
          '${n.$2}.1 제작완료 후 공사 착수일을 발주자 또는 도급인과 협의하여 결정하며, '
          '이때 제품완료를 통보한 것으로 간주한다.',
        ),
        para(
          '${n.$2}.2 제품제작 완료일로부터 3개월동안 수급인의 귀책없는 사유로 설치가 불가할 시, '
          '공사계약 일반조건 제12조에 2호에 따라 목적물이 발주자 또는 도급인에게 인도된 것으로 보고, '
          '해당 제품 미설치로 인한 손해 (물품대금)을 청구할수 있다.',
        ),
        if (!d.isCompany) ...[
          row('9. 개인정보 활용 동의', const SizedBox()),
          para(
            '발주자 본인은, 자동문 공사계약 체결에 따라 [개인정보 보호법] 제15조 및 제17조에 따라 '
            '아래 내용으로 개인정보를 수집, 이용 및 제공하는데 동의합니다. '
            '[□ 동의합니다 □ 부동의합니다.]\n'
            '- 성명 / 주민등록번호 / 전화번호 / 주소 _ 보관기간 : 1년',
          ),
        ],
        const SizedBox(height: 8),
        Text(
          '"발주자"와 "수급인"은 합의에 따라 붙임의 계약문서에 의하여 계약을 체결하고, '
          '신의에 따라 성실히 계약상의 의무를 이행할 것을 확약하며, '
          '이 계약의 증거로서 계약문서를 2통 작성하여 각 1통씩 보관한다.\n'
          '붙임서류 : 1. 자동문 공사계약 일반조건 1부',
          style: small,
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: Text(d.today, style: bold),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _SignBlock(
                heading: '<발주자 또는 도급인>',
                rows: d.isCompany
                    ? [
                        ('상  호', d.clientName, true),
                        ('사업자등록번호', d.clientBizNo, false),
                        ('주  소', d.clientAddress, false),
                        ('대표자(보증인)', d.clientRep, false),
                      ]
                    : [
                        ('성  명', d.clientName, true),
                        ('주민등록번호', '', false),
                        ('주  소', d.clientAddress, false),
                        ('전화번호', d.clientPhone, false),
                      ],
                base: base,
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: _SignBlock(
                heading: '<수급인>',
                rows: [
                  ('상  호', d.contractor, true),
                  ('사업자등록번호', d.contractorBizNo, false),
                  ('주  소', d.contractorAddress, false),
                  ('대표이사', contractorCeo, false),
                ],
                base: base,
              ),
            ),
          ],
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        _marginX,
        _marginTop,
        _marginX,
        _marginBottom - 10,
      ),
      // 글이 길어 넘치면 쪽 안에 들어가게 줄인다
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topCenter,
        child: SizedBox(width: _pageW - _marginX * 2, child: content),
      ),
    );
  }
}

class _SignBlock extends StatelessWidget {
  const _SignBlock({
    required this.heading,
    required this.rows,
    required this.base,
  });

  final String heading;
  final List<(String, String, bool)> rows;
  final TextStyle base;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: base.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final (label, value, seal) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 78,
                  child: Text('$label :', style: base.copyWith(fontSize: 8.8)),
                ),
                Expanded(child: Text(value, style: base)),
                if (seal)
                  Text(
                    '(印)',
                    style: base.copyWith(color: const Color(0xFF888888)),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/* ---------- 2쪽~: 일반조건 ---------- */

class _TermsBlock {
  const _TermsBlock(this.title, this.body);

  /// 이어지는 조각이면 null
  final String? title;
  final String body;
}

TextSpan _termsSpan(_TermsBlock b, TextStyle base) => TextSpan(
  style: base.copyWith(fontSize: 8.6, height: 1.45),
  children: [
    if (b.title != null)
      TextSpan(
        text: b.title,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    if (b.body.isNotEmpty)
      TextSpan(text: b.title != null ? '\n${b.body}' : b.body),
  ],
);

double _measure(_TermsBlock b, TextStyle base, Locale? locale) {
  final tp = TextPainter(
    text: _termsSpan(b, base),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
    locale: locale,
  )..layout(maxWidth: _pageW - _marginX * 2);
  final h = tp.height;
  tp.dispose();
  return h;
}

/// 조항을 A4 쪽에 나눠 담는다. 한 쪽보다 긴 조항은 줄 단위로 나눈다.
List<List<_TermsBlock>> _paginateTerms(
  List<ContractTermsArticle> articles,
  TextStyle base,
  Locale? locale,
) {
  // 재는 값과 그린 값이 조금 달라도 넘치지 않게 여유를 둔다
  const full = (_pageH - _marginTop - _marginBottom) * 0.96;
  double measure(_TermsBlock b) => _measure(b, base, locale);
  final pages = <List<_TermsBlock>>[[]];
  var used = _termsTitleH;

  void place(_TermsBlock b) {
    final h = measure(b);
    final cap = pages.length == 1 ? full - _termsTitleH : full;
    if (pages.last.isNotEmpty && used + h > (pages.length == 1 ? full : cap)) {
      pages.add([]);
      used = 0;
    }
    pages.last.add(b);
    used += h + _blockGap;
  }

  for (final a in articles) {
    final whole = _TermsBlock(a.title, a.body);
    if (measure(whole) <= full - _termsTitleH) {
      place(whole);
      continue;
    }
    // 긴 조항: 줄을 모아 쪽 높이를 넘지 않는 조각으로
    final lines = a.body.split('\n');
    var chunk = <String>[];
    String? title = a.title;
    for (final line in lines) {
      final next = _TermsBlock(title, [...chunk, line].join('\n'));
      if (chunk.isNotEmpty && measure(next) > full - _termsTitleH) {
        place(_TermsBlock(title, chunk.join('\n')));
        title = null;
        chunk = [line];
      } else {
        chunk.add(line);
      }
    }
    if (chunk.isNotEmpty) place(_TermsBlock(title, chunk.join('\n')));
  }
  return pages.where((p) => p.isNotEmpty).toList();
}

class _TermsPage extends StatelessWidget {
  const _TermsPage({
    required this.blocks,
    required this.base,
    required this.first,
    required this.pageNo,
    required this.version,
  });

  final List<_TermsBlock> blocks;
  final TextStyle base;
  final bool first;
  final int pageNo;
  final int? version;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            _marginX,
            _marginTop,
            _marginX,
            _marginBottom,
          ),
          // 그래도 길면 넘치지 않고 쪽 안으로 살짝 줄인다
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: _pageW - _marginX * 2,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (first)
                    SizedBox(
                      height: _termsTitleH,
                      width: double.infinity,
                      child: Text(
                        '자동문 공사계약 일반조건',
                        textAlign: TextAlign.center,
                        style: base.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                  for (final b in blocks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: _blockGap),
                      child: Text.rich(
                        _termsSpan(b, base),
                        locale: Localizations.maybeLocaleOf(context),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: _marginX,
          right: _marginX,
          bottom: 18,
          child: Row(
            children: [
              const Spacer(),
              Text('- $pageNo -', style: base.copyWith(fontSize: 8.5)),
              Expanded(
                child: Text(
                  version != null ? '일반조건 제$version판' : '',
                  textAlign: TextAlign.right,
                  style: base.copyWith(
                    fontSize: 7,
                    color: const Color(0xFF777777),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
