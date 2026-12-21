import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

/// MES 영업 등록 — 종이 체크시트처럼 칸을 누르면 창이 떠서 고르거나 적는다.
///
/// 새 MES 웹의 수주 등록(order-form)과 같은 값을 `/api/orders` 로 보낸다:
/// 현장(이름·주소·설치장소·현장소장) · 지사 · 시공 희망일 · 주의사항 · 제품(분류·모델·색상·치수·수량·모터·분류별 옵션).
/// 분류별 옵션은 `/api/products` 의 categoryOptions(CHECK · SELECT · NUMBER · TEXT)를 따른다.
class MesOrderScreen extends ConsumerStatefulWidget {
  const MesOrderScreen({super.key});

  @override
  ConsumerState<MesOrderScreen> createState() => _MesOrderScreenState();
}

/// 제품 한 줄
class _Item {
  String categoryId = '';
  String productId = '';
  String color = '';
  int qty = 1;
  int? width;
  int? height;
  String motor = 'L';
  String remark = '';
  Map<String, String> options = {};

  _Item copy() => _Item()
    ..categoryId = categoryId
    ..productId = productId
    ..color = color
    ..qty = qty
    ..width = width
    ..height = height
    ..motor = motor
    ..remark = remark
    ..options = Map.of(options);
}

/// 고르기 창의 선택지 하나
typedef _Choice = ({String value, String label});

/// 적기 창의 칸 하나
class _In {
  const _In(this.label, this.value, {this.number = false, this.phone = false, this.unit, this.lines = 1, this.hint});
  final String label;
  final String value;
  final bool number;
  final bool phone;
  final String? unit;
  final int lines;
  final String? hint;
}

const _motors = <_Choice>[(value: 'L', label: '좌'), (value: 'R', label: '우')];

/// 새 MES 의 기본 설치장소 (서버 목록을 못 받으면)
const _fallbackLocations = <_Choice>[
  (value: '1', label: '공장'),
  (value: '2', label: '상가'),
  (value: '3', label: '주택'),
  (value: '4', label: '공공기관'),
  (value: '5', label: '모텔'),
  (value: '6', label: '세차기'),
  (value: '99', label: '기타'),
];

String _s(Object? v) => v == null ? '' : v.toString();
final _comma = NumberFormat('#,###', 'ko_KR');
String _mm(int? v) => v == null || v == 0 ? '' : _comma.format(v);
int? _num(String v) {
  final d = v.replaceAll(RegExp(r'[^\d]'), '');
  return d.isEmpty ? null : int.tryParse(d);
}

class _MesOrderScreenState extends ConsumerState<MesOrderScreen> {
  bool _loading = true;
  bool _saving = false;
  String _loadError = '';

  // 기준 자료 (새 MES)
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _optionDefs = [];
  List<_Choice> _branches = [];
  List<_Choice> _locations = _fallbackLocations;

  // 머리칸
  String _branch = '';
  String _site = '';
  String _customer = '';
  String _location = '1';
  String _address = '';
  String _addressDetail = '';
  String _manager = '';
  String _managerPhone = '';
  DateTime? _installDate;
  String _mfgNote = '';
  String _installNote = '';
  final List<_Item> _items = [_Item()];

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> _maps(Object? v) =>
      (v as List? ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
  bool _active(Map<String, dynamic> m) => m['is_active'] != false;

  Future<Map<String, dynamic>> _getOrEmpty(String path) async {
    try {
      return await ref.read(mesRepositoryProvider).get(path);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = '';
    });
    try {
      final res = await Future.wait([
        ref.read(mesRepositoryProvider).get('/api/products'),
        _getOrEmpty('/api/branches'),
        _getOrEmpty('/api/location-types'),
      ]);
      final p = res[0];
      if (p['error'] != null) throw Exception(p['error']);
      final branches = _maps(res[1]['branches']).where(_active).toList();
      final locs = _maps(res[2]['locationTypes']).where(_active).toList();
      if (!mounted) return;
      setState(() {
        _products = _maps(p['products']).where(_active).toList();
        _categories = _maps(p['categories']).where(_active).toList();
        _optionDefs = _maps(p['categoryOptions']).where(_active).toList();
        _branches = [for (final b in branches) (value: _s(b['code']), label: _s(b['name']))];
        if (locs.isNotEmpty) _locations = [for (final l in locs) (value: _s(l['code']), label: _s(l['name']))];
        if (_branch.isEmpty && _branches.isNotEmpty) {
          _branch = _branches.any((b) => b.value == '1000') ? '1000' : _branches.first.value;
        }
        if (!_locations.any((l) => l.value == _location) && _locations.isNotEmpty) _location = _locations.first.value;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'MES 자료를 불러오지 못했습니다.\n$e';
      });
    }
  }

  // ───────────── 기준 자료 도우미 ─────────────

  String _catOf(Map<String, dynamic> p) {
    final c = _s(p['category_id']);
    if (c.isNotEmpty) return c;
    final nested = p['mes_product_categories'];
    return nested is Map ? _s(nested['id']) : '';
  }

  Map<String, dynamic>? _product(String id) {
    for (final p in _products) {
      if (_s(p['id']) == id) return p;
    }
    return null;
  }

  List<Map<String, dynamic>> _modelsFor(String catId) =>
      catId.isEmpty ? _products : _products.where((p) => _catOf(p) == catId).toList();

  List<Map<String, dynamic>> _defsFor(String catId) {
    final defs = _optionDefs.where((d) => _s(d['category_id']) == catId).toList();
    defs.sort((a, b) => ((a['sort_order'] as num?) ?? 0).compareTo((b['sort_order'] as num?) ?? 0));
    return defs;
  }

  List<String> _choicesOf(Map<String, dynamic> d) =>
      (d['choices'] as List? ?? const []).map(_s).where((c) => c.isNotEmpty).toList();

  /// 새 MES 웹과 같은 기본값: CHECK 는 N, 아니면 default_value, NUMBER 는 첫 선택지
  String _optionDefault(Map<String, dynamic> d) {
    final t = _s(d['field_type']);
    if (t == 'CHECK') return 'N';
    final dv = _s(d['default_value']).trim();
    if (dv.isNotEmpty) return dv;
    final ch = _choicesOf(d);
    if (t == 'NUMBER' && ch.isNotEmpty) return ch.first;
    return '';
  }

  Map<String, String> _defaultsFor(String catId) => {for (final d in _defsFor(catId)) _s(d['name']): _optionDefault(d)};

  String _label(List<_Choice> xs, String v) {
    for (final x in xs) {
      if (x.value == v) return x.label;
    }
    return v;
  }

  String _catName(String id) {
    for (final c in _categories) {
      if (_s(c['id']) == id) return _s(c['name']);
    }
    return '';
  }

  List<String> _colorsOf(String productId) {
    final p = _product(productId);
    return _maps(p?['mes_product_colors']).where(_active).map((c) => _s(c['name'])).where((n) => n.isNotEmpty).toList();
  }

  // ───────────── 창 ─────────────

  /// 고르기 창. 고른 값, 「비우기」는 '', 그냥 닫으면 null
  Future<String?> _pick(String title, List<_Choice> choices, String current, {bool clearable = true}) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(title, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (clearable && current.isNotEmpty) TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('비우기')),
            ]),
            const SizedBox(height: 8),
            if (choices.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Text('고를 것이 없습니다.', textAlign: TextAlign.center))
            else
              Flexible(
                child: SingleChildScrollView(
                  child: LayoutBuilder(builder: (ctx, box) {
                    final half = (box.maxWidth - 8) / 2;
                    return Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final c in choices)
                        SizedBox(
                          width: c.label.length > 14 ? box.maxWidth : half,
                          child: _ChoiceTile(label: c.label, on: c.value == current, onTap: () => Navigator.pop(ctx, c.value)),
                        ),
                    ]);
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 적기 창. 확인하면 칸마다 값, 취소하면 null. 엔터는 다음 칸, 마지막 칸에서는 확인
  Future<List<String>?> _input(String title, List<_In> fields) {
    final ctrls = [for (final f in fields) TextEditingController(text: f.value)];
    final nodes = [for (final _ in fields) FocusNode()];
    return showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        void ok() => Navigator.pop(ctx, [for (final c in ctrls) c.text]);
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              for (var i = 0; i < fields.length; i++) ...[
                TextField(
                  controller: ctrls[i],
                  focusNode: nodes[i],
                  autofocus: i == 0,
                  minLines: fields[i].lines,
                  maxLines: fields[i].lines,
                  style: const TextStyle(fontSize: 18),
                  keyboardType: fields[i].number
                      ? TextInputType.number
                      : fields[i].phone
                          ? TextInputType.phone
                          : fields[i].lines > 1
                              ? TextInputType.multiline
                              : TextInputType.text,
                  inputFormatters: fields[i].number ? [FilteringTextInputFormatter.digitsOnly] : null,
                  textInputAction: fields[i].lines > 1
                      ? TextInputAction.newline
                      : i < fields.length - 1
                          ? TextInputAction.next
                          : TextInputAction.done,
                  onSubmitted: fields[i].lines > 1 ? null : (_) => i < fields.length - 1 ? nodes[i + 1].requestFocus() : ok(),
                  decoration: InputDecoration(
                    labelText: fields.length > 1 ? fields[i].label : null,
                    hintText: fields[i].hint,
                    suffixText: fields[i].unit,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소'))),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: FilledButton(onPressed: ok, child: const Text('확인'))),
              ]),
            ],
          ),
        );
      },
    ).whenComplete(() {
      // 창이 닫히는 움직임이 끝난 뒤에 정리
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final c in ctrls) {
          c.dispose();
        }
        for (final n in nodes) {
          n.dispose();
        }
      });
    });
  }

  // ───────────── 칸 누르기 ─────────────

  Future<void> _editText(String title, String cur, void Function(String) set, {bool phone = false, int lines = 1, String? hint}) async {
    final r = await _input(title, [_In(title, cur, phone: phone, lines: lines, hint: hint)]);
    if (r != null && mounted) setState(() => set(r.first.trim()));
  }

  Future<void> _pickInto(String title, List<_Choice> choices, String cur, void Function(String) set, {bool clearable = true}) async {
    final v = await _pick(title, choices, cur, clearable: clearable);
    if (v != null && mounted) setState(() => set(v));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _installDate ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
      helpText: '시공 희망일',
    );
    if (d != null && mounted) setState(() => _installDate = d);
  }

  Future<void> _pickCategory(_Item it, int no) async {
    final v = await _pick('$no번 분류', [for (final c in _categories) (value: _s(c['id']), label: _s(c['name']))], it.categoryId, clearable: false);
    if (v == null || v == it.categoryId || !mounted) return;
    setState(() {
      it.categoryId = v;
      it.productId = '';
      it.color = '';
      it.options = _defaultsFor(v);
    });
  }

  Future<void> _pickModel(_Item it, int no) async {
    final models = _modelsFor(it.categoryId);
    final v = await _pick(
      '$no번 MODEL',
      [
        for (final p in models)
          (value: _s(p['id']), label: _s(p['name']).isEmpty ? _s(p['code']) : '${_s(p['code'])} (${_s(p['name'])})'),
      ],
      it.productId,
      clearable: false,
    );
    if (v == null || v.isEmpty || !mounted) return;
    setState(() {
      it.productId = v;
      // 분류를 안 골랐거나 다른 분류 모델이면 분류도 맞춘다
      final cat = _catOf(_product(v) ?? const {});
      if (cat.isNotEmpty && cat != it.categoryId) {
        it.categoryId = cat;
        it.options = _defaultsFor(cat);
      }
      final colors = _colorsOf(v);
      if (!colors.contains(it.color)) it.color = colors.length == 1 ? colors.first : '';
    });
  }

  Future<void> _editSize(_Item it, int no) async {
    final r = await _input('$no번 SIZE', [
      _In('W (폭)', it.width?.toString() ?? '', number: true, unit: 'mm'),
      _In('H (높이)', it.height?.toString() ?? '', number: true, unit: 'mm'),
      _In('수량', it.qty.toString(), number: true, unit: '대'),
    ]);
    if (r == null || !mounted) return;
    setState(() {
      it.width = _num(r[0]);
      it.height = _num(r[1]);
      it.qty = (_num(r[2]) ?? 1).clamp(1, 9999);
    });
  }

  Future<void> _editOption(_Item it, int no, Map<String, dynamic> d) async {
    final name = _s(d['name']);
    final t = _s(d['field_type']);
    final cur = it.options[name] ?? '';
    final title = _items.length > 1 ? '$no번 · $name' : name;
    if (t == 'SELECT') {
      final v = await _pick(title, [for (final c in _choicesOf(d)) (value: c, label: c)], cur);
      if (v != null && mounted) setState(() => it.options[name] = v);
      return;
    }
    // 숫자 항목에 선택지가 있으면 먼저 고르기 (「직접 적기」도 된다)
    final ch = _choicesOf(d);
    if (t == 'NUMBER' && ch.length > 1) {
      final v = await _pick(title, [for (final c in ch) (value: c, label: c), (value: '__direct', label: '직접 적기')], cur);
      if (v == null || !mounted) return;
      if (v != '__direct') {
        setState(() => it.options[name] = v);
        return;
      }
    }
    final r = await _input(title, [_In(name, cur, number: t == 'NUMBER')]);
    if (r != null && mounted) setState(() => it.options[name] = r.first.trim());
  }

  // ───────────── 등록 ─────────────

  String? _check() {
    if (_site.trim().isEmpty) return '현장명을 적어 주세요.';
    for (var i = 0; i < _items.length; i++) {
      final it = _items[i];
      final no = i + 1;
      if (it.productId.isEmpty) return '$no번 제품 모델을 골라 주세요.';
      if ((it.width ?? 0) <= 0 || (it.height ?? 0) <= 0) return '$no번 제품 SIZE(W·H)를 적어 주세요.';
      for (final d in _defsFor(it.categoryId)) {
        if (d['required'] != true) continue;
        final v = it.options[_s(d['name'])] ?? '';
        final empty = _s(d['field_type']) == 'CHECK' ? v != 'Y' : v.trim().isEmpty;
        if (empty) return '$no번 제품 「${_s(d['name'])}」을(를) 채워 주세요.';
      }
    }
    return null;
  }

  Map<String, dynamic> _payload() {
    final user = ref.read(authControllerProvider);
    final day = _installDate == null ? null : DateFormat('yyyy-MM-dd').format(_installDate!);
    return {
      'customer': {'name': _customer.trim().isEmpty ? _site.trim() : _customer.trim()},
      'site': {
        'name': _site.trim(),
        'address': _address,
        'addressDetail': _addressDetail,
        'locationType': _location,
        'managerName': _manager,
        'managerPhone': _managerPhone,
      },
      'branchCode': _branch.isEmpty ? '1000' : _branch,
      'salesUserId': user?.id ?? '',
      'requestedInstallDate': day,
      'requestedInstallDates': [?day],
      'mfgNote': _mfgNote,
      'installNote': _installNote,
      'items': [
        for (final it in _items)
          {
            'productId': it.productId,
            'qty': it.qty,
            'widthMm': it.width ?? 0,
            'heightMm': it.height ?? 0,
            'motor': it.motor,
            'color': it.color.isEmpty ? null : it.color,
            'remark': it.remark,
            'options': [
              for (final e in it.options.entries)
                if (e.key.isNotEmpty && e.value.isNotEmpty) {'name': e.key, 'value': e.value},
            ],
          },
      ],
      'confirmShortage': true,
    };
  }

  Future<void> _save() async {
    final bad = _check();
    if (bad != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(bad)));
      return;
    }
    setState(() => _saving = true);
    try {
      final res = await ref.read(mesRepositoryProvider).post('/api/orders', _payload());
      if (!mounted) return;
      final err = res['error'];
      if (err != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('등록하지 못했습니다: $err')));
        return;
      }
      final order = res['order'];
      final no = order is Map ? _s(order['inquiry_no']) : '';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('등록했습니다'),
          content: Text(no.isEmpty ? '새 MES 에 인쿼리를 등록했습니다.' : '인쿼리 번호 $no'),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('확인'))],
        ),
      );
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('등록 중 오류가 났습니다: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ───────────── 화면 ─────────────

  @override
  Widget build(BuildContext context) {
    final ready = !_loading && _loadError.isEmpty;
    return Scaffold(
      backgroundColor: const Color(0xFFF1F3F6),
      appBar: AppBar(title: const Text('MES 영업 등록')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_loadError, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _load, child: const Text('다시 불러오기')),
                    ]),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 24),
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Text('노란 칸을 누르면 고르거나 적는 창이 뜹니다.', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                    ),
                    _sheet(),
                  ],
                ),
      bottomNavigationBar: !ready
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.check),
                  label: Text(_saving ? '등록하는 중…' : '새 MES 에 등록'),
                ),
              ),
            ),
    );
  }

  Widget _sheet() {
    final day = _installDate == null ? '' : DateFormat('yyyy. M. d. (E)', 'ko_KR').format(_installDate!);
    return Container(
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: const Color(0xFF222222), width: 1.2)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: const Color(0xFFE9ECEF),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            child: const Text('(주)코아드 CHECK SHEET', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ),
          if (_branches.isNotEmpty)
            _row('지  사', _Cell(
              text: _label(_branches, _branch),
              hint: '지사 고르기',
              onTap: () => _pickInto('지사', _branches, _branch, (v) => _branch = v, clearable: false),
            )),
          _row('현 장 명', _Cell(text: _site, hint: '현장명 (필수)', strong: true, onTap: () => _editText('현장명', _site, (v) => _site = v))),
          _row('발 주 처', _Cell(text: _customer, hint: '비우면 현장명으로', onTap: () => _editText('발주처', _customer, (v) => _customer = v))),
          _row('설치장소', _Boxes(
            choices: _locations,
            current: _location,
            onTap: () => _pickInto('설치장소', _locations, _location, (v) => _location = v, clearable: false),
          )),
          _row('설치 주소', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Cell(text: _address, hint: '주소', onTap: () => _editText('설치 주소', _address, (v) => _address = v)),
            const SizedBox(height: 4),
            _Cell(text: _addressDetail, hint: '상세주소 (층·동·호수)', onTap: () => _editText('상세주소', _addressDetail, (v) => _addressDetail = v)),
          ])),
          _row('현장소장', Row(children: [
            Expanded(child: _Cell(text: _manager, hint: '이름', onTap: () => _editText('현장소장 이름', _manager, (v) => _manager = v))),
            const SizedBox(width: 4),
            Expanded(
              child: _Cell(
                text: _managerPhone,
                hint: '연락처',
                onTap: () => _editText('현장소장 연락처', _managerPhone, (v) => _managerPhone = v, phone: true, hint: '010-0000-0000'),
              ),
            ),
          ])),
          _row('시공희망일', _Cell(
            text: day,
            hint: '날짜 고르기',
            onTap: _pickDate,
            trailing: _installDate == null
                ? null
                : IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '날짜 지우기',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _installDate = null),
                  ),
          )),
          _band('제조 ORDER SHEET'),
          for (var i = 0; i < _items.length; i++) _itemBlock(_items[i], i + 1),
          Padding(
            padding: const EdgeInsets.all(8),
            child: OutlinedButton.icon(
              onPressed: () => setState(() => _items.add(_Item())),
              icon: const Icon(Icons.add),
              label: const Text('제품 추가'),
            ),
          ),
          _band('주의사항'),
          _row('제조시', _Cell(
            text: _mfgNote,
            hint: '제조시 주의사항',
            onTap: () => _editText('제조시 주의사항', _mfgNote, (v) => _mfgNote = v, lines: 5, hint: '한 줄에 하나씩'),
          )),
          _row('시공시', _Cell(
            text: _installNote,
            hint: '시공시 주의사항',
            onTap: () => _editText('시공시 주의사항', _installNote, (v) => _installNote = v, lines: 5, hint: '한 줄에 하나씩'),
          ), last: true),
        ],
      ),
    );
  }

  Widget _band(String t) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFFE9ECEF),
          border: Border(top: BorderSide(color: Color(0xFF222222)), bottom: BorderSide(color: Color(0xFF222222))),
        ),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(t, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
      );

  /// 종이 양식 한 줄: 왼쪽 이름칸 + 오른쪽 값
  Widget _row(String label, Widget child, {bool last = false}) {
    const line = BorderSide(color: Color(0xFFB0B4BA));
    return Container(
      decoration: BoxDecoration(border: last ? null : const Border(bottom: line)),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: 84,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            decoration: const BoxDecoration(color: Color(0xFFF6F7F9), border: Border(right: line)),
            child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
          Expanded(child: Padding(padding: const EdgeInsets.all(5), child: Align(alignment: Alignment.centerLeft, child: child))),
        ]),
      ),
    );
  }

  Widget _itemBlock(_Item it, int no) {
    final defs = _defsFor(it.categoryId);
    final checks = defs.where((d) => _s(d['field_type']) == 'CHECK').toList();
    final others = defs.where((d) => _s(d['field_type']) != 'CHECK').toList();
    final p = _product(it.productId);
    final colors = _colorsOf(it.productId);
    String optLabel(Map<String, dynamic> d) => _s(d['name']) + (d['required'] == true ? ' *' : '');
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: const Color(0xFFEEF4FF),
          padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
          child: Row(children: [
            Text('NO. $no', style: const TextStyle(fontWeight: FontWeight.w800, color: _ink)),
            const Spacer(),
            TextButton(onPressed: () => setState(() => _items.insert(no, it.copy())), child: const Text('복사')),
            if (_items.length > 1)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: const Color(0xFFB42318)),
                onPressed: () => setState(() => _items.removeAt(no - 1)),
                child: const Text('빼기'),
              ),
          ]),
        ),
        if (_categories.isNotEmpty)
          _row('분  류', _Cell(text: _catName(it.categoryId), hint: '분류 고르기', onTap: () => _pickCategory(it, no))),
        _row('MODEL', _Cell(
          text: p == null ? '' : _s(p['code']),
          sub: p == null ? null : _s(p['name']),
          hint: '모델 고르기 (필수)',
          strong: true,
          onTap: () => _pickModel(it, no),
        )),
        if (colors.isNotEmpty)
          _row('색  상', _Cell(
            text: it.color,
            hint: '색상 고르기',
            onTap: () => _pickInto('$no번 색상', [for (final c in colors) (value: c, label: c)], it.color, (v) => it.color = v),
          )),
        _row('SIZE', _Cell(
          text: it.width == null && it.height == null
              ? ''
              : '${_mm(it.width).isEmpty ? '____' : _mm(it.width)} × ${_mm(it.height).isEmpty ? '____' : _mm(it.height)}  ·  ${it.qty}대',
          hint: 'W × H · 수량 (필수)',
          strong: true,
          onTap: () => _editSize(it, no),
        )),
        _row('모  터', _Boxes(
          choices: _motors,
          current: it.motor,
          onTap: () => _pickInto('$no번 모터 방향', _motors, it.motor, (v) => it.motor = v, clearable: false),
        )),
        for (final d in others)
          _row(
            optLabel(d),
            _s(d['field_type']) == 'SELECT'
                ? _Boxes(
                    choices: [for (final c in _choicesOf(d)) (value: c, label: c)],
                    current: it.options[_s(d['name'])] ?? '',
                    onTap: () => _editOption(it, no, d),
                  )
                : _Cell(text: it.options[_s(d['name'])] ?? '', hint: '눌러서 입력', onTap: () => _editOption(it, no, d)),
          ),
        if (checks.isNotEmpty)
          _row('체크 항목', Wrap(spacing: 6, runSpacing: 6, children: [
            for (final d in checks)
              _CheckChip(
                label: optLabel(d),
                on: it.options[_s(d['name'])] == 'Y',
                onTap: () => setState(() => it.options[_s(d['name'])] = it.options[_s(d['name'])] == 'Y' ? 'N' : 'Y'),
              ),
          ])),
        _row('비  고', _Cell(text: it.remark, hint: '이 제품 메모', onTap: () => _editText('$no번 비고', it.remark, (v) => it.remark = v, lines: 3))),
      ]),
    );
  }
}

// ───────────── 칸 모양 ─────────────

const _tapBg = Color(0xFFFFFBE6);
const _tapLine = Color(0xFFE0C36A);
const _ink = Color(0xFF1846A3);

/// 누르는 칸 (노란 칸, 누르면 창)
class _Cell extends StatelessWidget {
  const _Cell({required this.text, required this.hint, required this.onTap, this.sub, this.strong = false, this.trailing});
  final String text;
  final String hint;
  final String? sub;
  final bool strong;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final empty = text.isEmpty;
    return Material(
      color: _tapBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5), side: const BorderSide(color: _tapLine)),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    empty ? hint : text,
                    style: TextStyle(
                      fontSize: strong ? 15.5 : 14.5,
                      fontWeight: empty ? FontWeight.w400 : FontWeight.w700,
                      color: empty ? const Color(0xFFA8A29E) : _ink,
                    ),
                  ),
                  if (!empty && sub != null && sub!.isNotEmpty) Text(sub!, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                ]),
              ),
              ?trailing,
            ]),
          ),
        ),
      ),
    );
  }
}

/// 종이처럼 선택지를 네모로 늘어놓은 칸 (고른 것에 ✓). 누르면 고르기 창
class _Boxes extends StatelessWidget {
  const _Boxes({required this.choices, required this.current, required this.onTap});
  final List<_Choice> choices;
  final String current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _tapBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5), side: const BorderSide(color: _tapLine)),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(spacing: 10, runSpacing: 6, children: [
              for (final c in choices)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  _Box(on: c.value == current),
                  const SizedBox(width: 4),
                  Text(c.label, style: TextStyle(fontSize: 13.5, fontWeight: c.value == current ? FontWeight.w700 : FontWeight.w400)),
                ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 체크 항목 하나 (고를 게 없어 누르면 바로 켜고 끈다)
class _CheckChip extends StatelessWidget {
  const _CheckChip({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: on ? const Color(0xFFFFF3BF) : _tapBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5), side: const BorderSide(color: _tapLine)),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _Box(on: on),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 13.5, fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
          ]),
        ),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: on ? const Color(0xFFFFE066) : Colors.white, border: Border.all(color: const Color(0xFF333333))),
      child: on ? const Text('✓', style: TextStyle(fontSize: 11, height: 1, fontWeight: FontWeight.w900)) : null,
    );
  }
}

/// 고르기 창의 큰 단추
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: on ? const Color(0xFFFFF8D6) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: on ? const Color(0xFFE0A800) : const Color(0xFFE2E8F0), width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              _Box(on: on),
              const SizedBox(width: 8),
              Expanded(child: Text(label, style: TextStyle(fontSize: 15, fontWeight: on ? FontWeight.w700 : FontWeight.w500))),
            ]),
          ),
        ),
      ),
    );
  }
}
