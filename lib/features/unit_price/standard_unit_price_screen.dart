import 'dart:async';
import 'dart:convert';

import 'package:coad_customer_calls/core/utils/korean_amount_words.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/features/quoter/quoter_company_models.dart';
import 'package:coad_customer_calls/features/quoter/quoter_formatters.dart';
import 'package:coad_customer_calls/features/quoter/quoter_providers.dart';
import 'package:coad_customer_calls/features/quoter/quoter_screen.dart';
import 'package:coad_customer_calls/features/quoter/quoter_size_input.dart';
import 'package:coad_customer_calls/features/quoter/quoter_type_style.dart';
import 'package:coad_customer_calls/features/quoter/shutter_cost_sheet.dart';
import 'package:coad_customer_calls/features/quoter/shutter_quick_estimate.dart';
import 'package:coad_customer_calls/features/quoter/shutter_size_quote.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/data/shutter_repository.dart';
import 'package:coad_customer_calls/data/size_quote_repository.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_document.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_export.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_note_screen.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_office_screen.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_promo_screen.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_product_pick.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_writer_screen.dart';
import 'package:coad_customer_calls/features/unit_price/standard_unit_price.dart';
import 'package:coad_customer_calls/features/unit_price/standard_unit_price_models.dart';
import 'package:coad_customer_calls/features/unit_price/standard_unit_price_repository.dart';
import 'package:coad_customer_calls/models/app_user.dart';
import 'package:coad_customer_calls/models/shutter_models.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

bool canViewStandardUnitPrice(AppUser? user) {
  return user != null;
}

/// 단가 수정은 인트라넷에서만 한다. 앱은 조회 전용.
bool canEditStandardUnitPrice(AppUser? user) => false;

class StandardUnitPriceScreen extends ConsumerStatefulWidget {
  const StandardUnitPriceScreen({
    super.key,
    this.showAppBar = true,
    this.pickMode = false,
    this.title,
    this.showHomeButton = false,
  });

  /// 견적 탭 안에 넣을 때는 false (허브 AppBar·탭과 중복 방지).
  final bool showAppBar;

  /// AppBar 제목. 없으면 「단가 · 견적」.
  final String? title;

  /// 다른 화면 위에 열렸을 때 홈으로 바로 가는 버튼.
  final bool showHomeButton;

  /// 견적서의 「제품 고르기」에서 열었을 때. 「견적서」를 누르면 고른 모델·사이즈·단가를
  /// [SizeQuoteProductPick]으로 돌려준다.
  final bool pickMode;

  @override
  ConsumerState<StandardUnitPriceScreen> createState() =>
      _StandardUnitPriceScreenState();
}

class _StandardUnitPriceScreenState
    extends ConsumerState<StandardUnitPriceScreen> {
  static const _kPrefCat = 'std_unit_price_category';
  static const _kPrefModel = 'std_unit_price_model';
  static const _kPrefW = 'std_unit_price_width';
  static const _kPrefH = 'std_unit_price_height';
  static const _kPrefShutterType = 'std_unit_price_shutter_type';

  StandardUnitPriceCatalog? _catalog;
  String? _categoryId;
  String? _modelId;
  Map<String, List<StandardUnitPriceRow>> _cellsByModel = {};
  List<StandardUnitPriceAdjustment> _adjustments = const [];
  List<StandardUnitPriceChangeLog> _logs = const [];
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  bool _editingWidth = true;
  StandardAdjustType _adjustType = StandardAdjustType.percent;
  final _widthCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  final _adjustValueCtrl = TextEditingController(text: '0');
  final _adjustReasonCtrl = TextEditingController();
  String? _openAdjustmentId;
  final _won = NumberFormat('#,###');
  final _dt = DateFormat('yyyy.MM.dd HH:mm');
  List<SizeQuoteDocument> _similarQuotes = const [];
  Timer? _similarDebounce;

  // 셔터: 분류 줄의 첫 칸. 모델 = 셔터 종류, 사이즈가 들어가면 바로 견적기로 계산.
  ShutterType _shutterType = ShutterType.doubleExtrusion;
  ShutterQuickCosts _shutterCosts = const ShutterQuickCosts();
  String? _shutterCompanyId;
  ShutterPriceTables? _shutterPrices;
  ShutterQuickEstimate? _shutterEstimate;
  Object? _shutterError;
  bool _shutterLoading = false;
  Timer? _shutterLogDebounce;
  String? _shutterLoggedKey;

  bool get _isShutter => _categoryId == kShutterQuoteCategoryId;

  // 금액 칸을 좌우로 밀어 분류를 바꿀 때: 넘어가는 방향과 잠깐 보이는 안내.
  int _slideDir = 1;
  String? _switchNote;
  Timer? _switchNoteTimer;

  List<StandardUnitPriceRow> get _cells => _cellsByModel[_modelId] ?? const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _adjustValueCtrl.dispose();
    _adjustReasonCtrl.dispose();
    _similarDebounce?.cancel();
    _shutterLogDebounce?.cancel();
    _switchNoteTimer?.cancel();
    super.dispose();
  }

  void _openTool(String title, Widget body) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: body,
        ),
      ),
    );
  }

  StandardUnitPriceRepository get _repo =>
      ref.read(standardUnitPriceRepositoryProvider);

  /// 새로고침 — 셔터 단가도 저장된 값 대신 서버에서 다시 받는다.
  Future<void> _refreshAll() async {
    final shutter = _refreshShutterPrices();
    if (_isShutter) {
      setState(() => _loading = true);
      await shutter;
      if (!mounted) return;
    }
    await _load();
  }

  Future<void> _refreshShutterPrices() async {
    final repo = ref.read(shutterRepositoryProvider);
    try {
      await loadShutterPrices(
        prefs: ref.read(appDependenciesProvider).prefs,
        fetchGrid: repo.fetchGridPrices,
        fetchUnit: repo.fetchUnitPrices,
        fetchCompany: repo.fetchCompanyPrices,
        forceRefresh: true,
      );
      if (!mounted) return;
      ref.invalidate(shutterPricesFutureProvider);
      _shutterPrices = null;
    } catch (_) {
      if (!mounted || !_isShutter) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('셔터 단가를 새로 받지 못해 저장된 단가로 보여줍니다.')),
      );
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _shutterPrices = null;
    });
    try {
      final catalogFut = _repo.fetchCatalog();
      final allFut = _repo.fetchAllPrices();
      final adjFut = _repo.fetchAdjustments();
      final logsFut = _repo.fetchChangeLogs();
      final catalog = await catalogFut;
      final all = await allFut;
      final adjustments = await adjFut;
      final logs = await logsFut;
      final firstCat = catalog.orderedCategories.isEmpty
          ? null
          : catalog.orderedCategories.first;
      StandardUnitPriceModel? firstModel;
      if (firstCat != null) {
        final inCat = catalog.modelsFor(firstCat.id);
        firstModel = inCat.isEmpty
            ? (catalog.models.isEmpty ? null : catalog.models.first)
            : inCat.first;
      } else if (catalog.models.isNotEmpty) {
        firstModel = catalog.models.first;
      }
      final byModel = <String, List<StandardUnitPriceRow>>{};
      for (final cell in all) {
        byModel.putIfAbsent(cell.modelId, () => []).add(cell);
      }
      if (!mounted) return;
      final prefs = ref.read(appDependenciesProvider).prefs;
      var categoryId = firstCat?.id;
      var modelId = firstModel?.id;
      final savedCat = prefs.getString(_kPrefCat);
      if (savedCat != null && catalog.categories.any((c) => c.id == savedCat)) {
        categoryId = savedCat;
        final inCat = catalog.modelsFor(savedCat);
        final savedModel = prefs.getString(_kPrefModel);
        if (savedModel != null && inCat.any((m) => m.id == savedModel)) {
          modelId = savedModel;
        } else {
          modelId = inCat.isEmpty ? null : inCat.first.id;
        }
      } else {
        final savedModel = prefs.getString(_kPrefModel);
        if (savedModel != null &&
            catalog.models.any((m) => m.id == savedModel)) {
          final matched = catalog.models.firstWhere((m) => m.id == savedModel);
          categoryId = matched.categoryId;
          modelId = matched.id;
        }
      }
      final savedShutter = prefs.getString(_kPrefShutterType);
      for (final t in ShutterType.values) {
        if (t.name == savedShutter) _shutterType = t;
      }
      // 처음 열거나 마지막에 셔터를 봤으면 셔터부터.
      if (savedCat == kShutterQuoteCategoryId ||
          (savedCat == null && prefs.getString(_kPrefModel) == null)) {
        categoryId = kShutterQuoteCategoryId;
        modelId = shutterQuoteModelId(_shutterType);
      }
      final savedW = prefs.getInt(_kPrefW) ?? 0;
      final savedH = prefs.getInt(_kPrefH) ?? 0;
      if (savedW > 0) _widthCtrl.text = _won.format(savedW);
      if (savedH > 0) _heightCtrl.text = _won.format(savedH);
      setState(() {
        _catalog = catalog;
        _categoryId = categoryId;
        _modelId = modelId;
        _cellsByModel = byModel;
        _adjustments = adjustments;
        _logs = logs;
        _loading = false;
      });
      _scheduleSimilarQuotes();
      if (_isShutter) unawaited(_recalcShutter());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _selectCategory(String id) async {
    final cats = _categories;
    final from = cats.indexWhere((c) => c.id == _categoryId);
    final to = cats.indexWhere((c) => c.id == id);
    if (from >= 0 && to >= 0 && from != to) _slideDir = to > from ? 1 : -1;
    if (id == kShutterQuoteCategoryId) {
      setState(() {
        _categoryId = id;
        _modelId = shutterQuoteModelId(_shutterType);
      });
      _persistLookup();
      _scheduleSimilarQuotes();
      unawaited(_recalcShutter());
      return;
    }
    final catalog = _catalog;
    if (catalog == null) return;
    final next = catalog.modelsFor(id);
    final modelId = next.isEmpty ? null : next.first.id;
    setState(() {
      _categoryId = id;
      _modelId = modelId;
    });
    _persistLookup();
    _scheduleSimilarQuotes();
    if (modelId != null) await _ensureCells(modelId);
  }

  Future<void> _selectModel(String id) async {
    final shutterType = _shutterTypeOf(id);
    if (shutterType != null) {
      setState(() {
        _modelId = id;
        _shutterType = shutterType;
        _shutterCompanyId = null;
      });
      _persistLookup();
      _scheduleSimilarQuotes();
      unawaited(_recalcShutter());
      return;
    }
    setState(() => _modelId = id);
    _persistLookup();
    _scheduleSimilarQuotes();
    await _ensureCells(id);
  }

  Future<void> _ensureCells(String modelId) async {
    if (_cellsByModel.containsKey(modelId)) return;
    await _reloadCells(modelId);
  }

  Future<void> _exportExcel() async {
    final catalog = _catalog;
    if (catalog == null) return;
    setState(() => _saving = true);
    try {
      final all = await _repo.fetchAllPrices();
      final byModel = <String, List<StandardUnitPriceRow>>{};
      for (final cell in all) {
        byModel.putIfAbsent(cell.modelId, () => []).add(cell);
      }
      final buf = StringBuffer();
      for (final cat in catalog.categories) {
        for (final model in catalog.modelsFor(cat.id)) {
          final cells = byModel[model.id] ?? const <StandardUnitPriceRow>[];
          final axes = gridAxesFromCells(cells.map((c) => c.asCell));
          buf.write(
            buildStandardPriceGridCsv(
              title: '${cat.name} / ${model.name}',
              widths: axes.widths,
              heights: axes.heights,
              cellText: (w, h) {
                for (final cell in cells) {
                  if (cell.widthMm == w && cell.heightMm == h) {
                    if (!cell.available) return 'X';
                    if (cell.price <= 0) return '';
                    return '${cell.price}';
                  }
                }
                return '';
              },
            ),
          );
        }
      }
      final ymd = DateFormat('yyyyMMdd').format(DateTime.now());
      final bytes = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(buf.toString()),
      ]);
      await FileSaver.instance.saveFile(
        name: '표준단가_히트맵_$ymd',
        bytes: bytes,
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reloadCells(String modelId) async {
    try {
      final cells = await _repo.fetchPrices(modelId);
      if (!mounted) return;
      setState(() => _cellsByModel = {..._cellsByModel, modelId: cells});
    } catch (e) {
      if (!mounted) return;
      _showError(e);
    }
  }

  void _writeSize({int? widthMm, int? heightMm}) {
    if (widthMm != null) {
      _widthCtrl.text = widthMm > 0 ? _won.format(widthMm) : '';
    }
    if (heightMm != null) {
      _heightCtrl.text = heightMm > 0 ? _won.format(heightMm) : '';
    }
    setState(() {});
    _persistLookup();
    _scheduleSimilarQuotes();
    if (_isShutter) unawaited(_recalcShutter());
  }

  void _scheduleSimilarQuotes() {
    _similarDebounce?.cancel();
    _similarDebounce = Timer(const Duration(milliseconds: 280), () {
      unawaited(_loadSimilarQuotes());
    });
  }

  Future<void> _loadSimilarQuotes() async {
    final modelId = _modelId;
    if (!_hasSize || modelId == null) {
      if (mounted) setState(() => _similarQuotes = const []);
      return;
    }
    final w = _widthMm;
    final h = _heightMm;
    // 그사이 모델·규격이 바뀌었으면 늦게 온 결과는 버린다.
    bool stale() =>
        !mounted || modelId != _modelId || w != _widthMm || h != _heightMm;
    try {
      final rows = await ref
          .read(sizeQuoteRepositoryProvider)
          .listSimilar(modelId: modelId, widthMm: w, heightMm: h);
      if (stale()) return;
      setState(() => _similarQuotes = rows);
    } catch (_) {
      if (stale()) return;
      setState(() => _similarQuotes = const []);
    }
  }

  SizeQuoteSeed? get _quoteSeed {
    final cat = _selectedCategory;
    final model = _selectedModel;
    if (cat == null || model == null || !_hasSize) return null;
    final price = _inference.estimatedPrice ?? 0;
    if (price <= 0 || _inference.outOfRange) return null;
    return SizeQuoteSeed(
      categoryId: cat.id,
      categoryName: cat.name,
      modelId: model.id,
      modelName: model.name,
      widthMm: _widthMm,
      heightMm: _heightMm,
      standardPrice: price,
    );
  }

  Future<void> _openQuoteWriter({SizeQuoteDocument? existing}) async {
    if (_isShutter && existing == null) {
      await _openShutterQuoteWriter();
      return;
    }
    final seed = _quoteSeed;
    if (existing == null && seed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('사이즈와 단가를 먼저 확인한 뒤 견적서를 작성하세요.')),
      );
      return;
    }
    if (widget.pickMode && existing == null && seed != null) {
      Navigator.of(context).pop(
        SizeQuoteProductPick(
          source: SizeQuoteProductSource.standard,
          seed: seed,
        ),
      );
      return;
    }
    final saved = await pushSizeQuoteEditor(
      context,
      existing: existing,
      seed: seed,
    );
    if (!mounted) return;
    if (saved != null && !saved.openExport) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('견적서를 저장했습니다.')));
    }
    unawaited(_loadSimilarQuotes());
  }

  Future<void> _openQuoteHistory() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            SizeQuoteWriterScreen(seed: _isShutter ? null : _quoteSeed),
      ),
    );
    if (mounted) unawaited(_loadSimilarQuotes());
  }

  Future<void> _openPromoImages() async {
    final catalog = _catalog;
    if (catalog == null) return;
    await pushSizeQuotePromoScreen(
      context,
      catalog: catalog,
      modelId: _selectedModel?.id,
      modelName: _selectedModel?.name,
    );
  }

  Future<void> _openSimilarQuotes() async {
    await showSizeQuoteSimilarSheet(
      context,
      items: _similarQuotes,
      modelName: _selectedModel?.name ?? '',
      widthMm: _widthMm,
      heightMm: _heightMm,
      onOpen: (doc) => unawaited(
        showSizeQuoteExportSheet(context, doc: doc).then((_) {
          if (mounted) unawaited(_loadSimilarQuotes());
        }),
      ),
    );
  }

  void _persistLookup() {
    final prefs = ref.read(appDependenciesProvider).prefs;
    if (_categoryId != null) {
      unawaited(prefs.setString(_kPrefCat, _categoryId!));
    }
    if (_modelId != null) {
      unawaited(prefs.setString(_kPrefModel, _modelId!));
    }
    unawaited(prefs.setString(_kPrefShutterType, _shutterType.name));
    unawaited(prefs.setInt(_kPrefW, _widthMm));
    unawaited(prefs.setInt(_kPrefH, _heightMm));
  }

  void _setEditingWidth(bool width) {
    HapticFeedback.selectionClick();
    setState(() => _editingWidth = width);
  }

  /// 입력 중인 칸을 다시 누르면 지우고 처음부터 입력.
  void _tapSizeAxis(bool width) {
    HapticFeedback.selectionClick();
    if (_editingWidth == width) {
      if (width) {
        _writeSize(widthMm: 0);
      } else {
        _writeSize(heightMm: 0);
      }
      return;
    }
    setState(() => _editingWidth = width);
  }

  void _quickWidth(int mm) {
    HapticFeedback.selectionClick();
    _writeSize(widthMm: mm);
  }

  void _quickHeight(int mm) {
    HapticFeedback.selectionClick();
    _writeSize(heightMm: mm);
  }

  int get _currentAxisMm => _editingWidth ? _widthMm : _heightMm;

  void _appendDigit(String d) {
    HapticFeedback.selectionClick();
    final cur = _currentAxisMm;
    final raw = cur == 0 ? d.replaceFirst(RegExp(r'^0+'), '') : '$cur$d';
    if (raw.isEmpty) {
      if (_editingWidth) {
        _writeSize(widthMm: 0);
      } else {
        _writeSize(heightMm: 0);
      }
      return;
    }
    final next = int.tryParse(raw);
    if (next == null || next > 99999) return;
    if (_editingWidth) {
      _writeSize(widthMm: next);
    } else {
      _writeSize(heightMm: next);
    }
  }

  void _backspaceSize() {
    HapticFeedback.selectionClick();
    final s = '$_currentAxisMm';
    final next = s.length <= 1
        ? 0
        : (int.tryParse(s.substring(0, s.length - 1)) ?? 0);
    if (_editingWidth) {
      _writeSize(widthMm: next);
    } else {
      _writeSize(heightMm: next);
    }
  }

  void _clearCurrentAxis() {
    HapticFeedback.selectionClick();
    if (_editingWidth) {
      _writeSize(widthMm: 0);
    } else {
      _writeSize(heightMm: 0);
    }
  }

  void _openGridSheet() {
    if (_catalog == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final height = MediaQuery.sizeOf(ctx).height * 0.72;
        return SizedBox(
          height: height,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_selectedCategory?.name ?? ''}  ${_selectedModel?.name ?? ''} 단가표',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _PriceGrid(
                  cells: _cells,
                  inference: _inference,
                  hasSize: _hasSize,
                  won: _won,
                  onSetSize: (w, h) {
                    _writeSize(widthMm: w, heightMm: h);
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String get _quoteLine => formatStandardQuoteLine(
    categoryName: _selectedCategory?.name ?? '',
    modelName: _selectedModel?.name ?? '',
    inference: _inference,
  );

  List<SameSizeModelQuote> get _comparisons {
    if (!_hasSize || _isShutter) return const [];
    final catalog = _catalog;
    final catId = _categoryId;
    if (catalog == null || catId == null) return const [];
    return sameSizeQuotes(
      models: catalog
          .modelsFor(catId)
          .map((m) => (id: m.id, name: m.name, color: m.color))
          .toList(),
      cellsByModel: {
        for (final e in _cellsByModel.entries)
          e.key: e.value.map((c) => c.asCell).toList(),
      },
      widthMm: _widthMm,
      heightMm: _heightMm,
      ceilingHeights: _isGarageDoor,
    );
  }

  Future<void> _copyQuote({bool share = false}) async {
    if (!_hasSize) return;
    final line = _isShutter ? _shutterQuoteLine : _quoteLine;
    if (line == null) return;
    await Clipboard.setData(ClipboardData(text: line));
    if (!mounted) return;
    if (share) {
      await SharePlus.instance.share(ShareParams(text: line));
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('단가를 복사했습니다')));
  }

  Future<void> _reloadHistory() async {
    final adjustments = await _repo.fetchAdjustments(limit: 200);
    final logs = await _repo.fetchChangeLogs(limit: 500);
    if (!mounted) return;
    setState(() {
      _adjustments = adjustments;
      _logs = logs;
    });
  }

  void _showError(Object e) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(koreanErrorMessage(e))));
  }

  int get _widthMm =>
      int.tryParse(_widthCtrl.text.replaceAll(RegExp(r'\D'), '')) ?? 0;
  int get _heightMm =>
      int.tryParse(_heightCtrl.text.replaceAll(RegExp(r'\D'), '')) ?? 0;

  bool get _hasSize => _widthMm > 0 && _heightMm > 0;

  bool get _isGarageDoor => _selectedCategory?.name == '차고문';

  StandardPriceInference get _inference => inferStandardPrice(
    cells: _cells.map((c) => c.asCell).toList(),
    widthMm: _widthMm == 0 ? 2000 : _widthMm,
    heightMm: _heightMm == 0 ? 2000 : _heightMm,
    ceilingHeights: _isGarageDoor,
  );

  StandardUnitPriceModel? get _selectedModel {
    final id = _modelId;
    if (id == null) return null;
    if (_isShutter) {
      for (final m in _shutterModels) {
        if (m.id == id) return m;
      }
      return null;
    }
    for (final m in _catalog?.models ?? const <StandardUnitPriceModel>[]) {
      if (m.id == id) return m;
    }
    return null;
  }

  StandardUnitPriceCategory? get _selectedCategory {
    final id = _categoryId;
    if (id == null) return null;
    if (id == kShutterQuoteCategoryId) return _shutterCategory;
    for (final c
        in _catalog?.categories ?? const <StandardUnitPriceCategory>[]) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _applyAdjust() async {
    final user = ref.read(authControllerProvider);
    if (!canEditStandardUnitPrice(user)) return;
    final modelId = _modelId;
    if (modelId == null) return;
    final value = num.tryParse(_adjustValueCtrl.text.replaceAll(',', ''));
    if (value == null || value == 0) {
      final typedInReason = num.tryParse(
        _adjustReasonCtrl.text.replaceAll(',', ''),
      );
      _showError(
        StateError(
          typedInReason != null && typedInReason != 0
              ? '조정액 칸에 $typedInReason을 넣고, 사유 칸에는 이유를 적어 주세요.'
              : '조정액 칸에 0이 아닌 값을 입력해 주세요. 인하는 -100처럼 앞에 마이너스를 붙입니다.',
        ),
      );
      return;
    }
    if (_adjustReasonCtrl.text.trim().isEmpty) {
      _showError(StateError('조정 사유를 입력해 주세요.'));
      return;
    }
    final label = _adjustType == StandardAdjustType.percent
        ? '$value%'
        : '${_won.format(value)}원';
    final action = value < 0 ? '인하' : '인상';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('일괄 조정'),
        content: Text(
          '${_selectedModel?.name ?? '선택한 모델'} 단가를 $label $action할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('적용'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await _repo.applyAdjustment(
        modelId: modelId,
        type: _adjustType,
        value: value,
        reason: _adjustReasonCtrl.text,
        userId: user?.id ?? '',
        userName: user?.name ?? '관리자',
      );
      _adjustReasonCtrl.clear();
      await _reloadCells(modelId);
      await _reloadHistory();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('일괄 조정을 적용했습니다')));
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addCategory(String name) async {
    if (!canEditStandardUnitPrice(ref.read(authControllerProvider))) return;
    setState(() => _saving = true);
    try {
      final used = [
        ...?_catalog?.categories.map((c) => c.color),
        ...?_catalog?.models.map((m) => m.color),
      ];
      await _repo.addCategory(name, color: nextStandardColor(used));
      await _load();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _renameCategory(
    StandardUnitPriceCategory cat,
    String name,
  ) async {
    setState(() => _saving = true);
    try {
      await _repo.updateCategory(id: cat.id, name: name);
      await _load();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteCategory(StandardUnitPriceCategory cat) async {
    final childCount =
        _catalog?.models.where((m) => m.categoryId == cat.id).length ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('분류 삭제'),
        content: Text(
          '「${cat.name}」 분류를 삭제할까요?\n하위 모델 $childCount개와 단가표가 함께 삭제됩니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await _repo.deleteCategory(cat.id);
      await _load();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addModel(String categoryId, String name) async {
    setState(() => _saving = true);
    try {
      final used = [
        ...?_catalog?.categories.map((c) => c.color),
        ...?_catalog?.models.map((m) => m.color),
      ];
      await _repo.addModel(
        categoryId: categoryId,
        name: name,
        color: nextStandardColor(used),
      );
      await _load();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _renameModel(StandardUnitPriceModel model, String name) async {
    setState(() => _saving = true);
    try {
      await _repo.updateModel(id: model.id, name: name);
      await _load();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteModel(StandardUnitPriceModel model) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('모델 삭제'),
        content: Text('「${model.name}」 모델을 삭제할까요?\n이 모델의 단가표도 함께 삭제됩니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await _repo.deleteModel(model.id);
      await _load();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── 셔터 ──────────────────────────────────────────────

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  static final _shutterCategory = StandardUnitPriceCategory(
    id: kShutterQuoteCategoryId,
    name: kShutterQuoteCategoryName,
    sortOrder: -1,
    color: _hex(const Color(0xFF1565C0)),
  );

  static final _shutterModels = [
    for (final (i, t) in ShutterType.values.indexed)
      StandardUnitPriceModel(
        id: shutterQuoteModelId(t),
        categoryId: kShutterQuoteCategoryId,
        name: QuoterTypeStyle.label(t),
        sortOrder: i,
        color: _hex(QuoterTypeStyle.color(t)),
      ),
  ];

  List<StandardUnitPriceCategory> get _categories => [
    _shutterCategory,
    ...?_catalog?.orderedCategories,
  ];

  List<StandardUnitPriceModel> get _models {
    final id = _categoryId;
    if (id == null) return const [];
    if (id == kShutterQuoteCategoryId) return _shutterModels;
    return _catalog?.modelsFor(id) ?? const [];
  }

  /// 금액 칸을 밀었을 때. [dir] 1 = 다음 분류(왼쪽으로 밂), -1 = 앞 분류.
  void _swipeCategory(int dir) {
    final cats = _categories;
    final i = cats.indexWhere((c) => c.id == _categoryId);
    final next = i + dir;
    if (i < 0 || next < 0 || next >= cats.length) {
      HapticFeedback.lightImpact();
      return;
    }
    HapticFeedback.mediumImpact();
    final name = cats[next].name;
    setState(() => _switchNote = '$name${_roParticle(name)} 바뀜');
    _switchNoteTimer?.cancel();
    _switchNoteTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _switchNote = null);
    });
    unawaited(_selectCategory(cats[next].id));
  }

  /// 「셔터로」·「차고문으로」: 받침 있으면(ㄹ 빼고) 「으로」.
  static String _roParticle(String word) {
    if (word.isEmpty) return '로';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '로';
    final jong = (code - 0xAC00) % 28;
    return jong == 0 || jong == 8 ? '로' : '으로';
  }

  ShutterType? _shutterTypeOf(String modelId) {
    for (final t in ShutterType.values) {
      if (shutterQuoteModelId(t) == modelId) return t;
    }
    return null;
  }

  /// 종류·규격·비용·업체가 바뀔 때마다 다시 계산한다. 계산은 기기 안에서 바로 끝난다.
  Future<void> _recalcShutter() async {
    if (!_isShutter) return;
    if (!_hasSize) {
      setState(() {
        _shutterEstimate = null;
        _shutterError = null;
        _shutterLoading = false;
      });
      return;
    }
    if (_shutterPrices == null) {
      setState(() => _shutterLoading = true);
      try {
        _shutterPrices = await ref.read(shutterPricesFutureProvider.future);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _shutterError = e;
          _shutterLoading = false;
        });
        return;
      }
    }
    final prices = _shutterPrices;
    if (!mounted || !_isShutter || !_hasSize || prices == null) return;
    try {
      final estimate = shutterQuickEstimate(
        prices: prices,
        type: _shutterType,
        widthMm: _widthMm,
        heightMm: _heightMm,
        costs: _shutterCosts,
        companyId: _shutterCompanyId,
      );
      setState(() {
        _shutterEstimate = estimate;
        _shutterError = null;
        _shutterLoading = false;
      });
      _scheduleShutterLog(estimate);
    } catch (e) {
      setState(() {
        _shutterEstimate = null;
        _shutterError = e;
        _shutterLoading = false;
      });
    }
  }

  /// 셔터 견적기와 같은 산출 기록. 입력이 멈춘 뒤 같은 규격은 한 번만 남긴다.
  void _scheduleShutterLog(ShutterQuickEstimate estimate) {
    _shutterLogDebounce?.cancel();
    final input = estimate.result.input;
    final key =
        '${input.type.name}|${input.widthMm.round()}|${input.heightMm.round()}';
    if (key == _shutterLoggedKey) return;
    // 입력 중인 짧은 숫자(예: 높이 3)는 남기지 않는다.
    if (input.widthMm < 1000 || input.heightMm < 1000) return;
    _shutterLogDebounce = Timer(const Duration(milliseconds: 1500), () {
      final user = ref.read(authControllerProvider);
      final userId = user?.id.trim() ?? '';
      final userName = user?.name.trim() ?? '';
      if (userId.isEmpty || userName.isEmpty) return;
      _shutterLoggedKey = key;
      unawaited(
        ref
            .read(shutterRepositoryProvider)
            .logEstimate({
              'user_id': userId,
              'user_name': userName,
              'width_mm': input.widthMm.toInt(),
              'height_mm': input.heightMm.toInt(),
              'model_type': QuoterTypeStyle.label(input.type),
              'total_price': estimate.total,
              'created_at': DateTime.now().toUtc().toIso8601String(),
            })
            .catchError((Object e) => debugPrint('Logging failed: $e')),
      );
    });
  }

  void _selectShutterCompany(String id) {
    HapticFeedback.selectionClick();
    setState(() => _shutterCompanyId = id);
    unawaited(_recalcShutter());
  }

  Future<void> _editShutterCosts() async {
    final next = await showShutterCostSheet(context, costs: _shutterCosts);
    if (next == null || !mounted) return;
    setState(() => _shutterCosts = next);
    unawaited(_recalcShutter());
  }

  /// 기존 셔터 견적기를 같은 종류·규격·비용으로 연다 (업체 비교·세부 항목을 넓게).
  Future<void> _openShutterDetail() async {
    HapticFeedback.selectionClick();
    final pick = await Navigator.of(context).push<SizeQuoteProductPick>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          resizeToAvoidBottomInset: true,
          appBar: AppBar(title: const Text('셔터 견적기'), toolbarHeight: 48),
          body: QuoterScreen(
            showQuickActions: false,
            pickMode: widget.pickMode,
            initialType: _shutterType,
            initialWidthMm: _widthMm,
            initialHeightMm: _heightMm,
            initialCosts: _shutterCosts,
          ),
        ),
      ),
    );
    if (pick != null && mounted) Navigator.of(context).pop(pick);
  }

  Future<void> _openShutterQuoteWriter() async {
    final estimate = _shutterEstimate;
    if (estimate == null || estimate.total <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('셔터 종류와 폭·높이를 넣어 금액을 먼저 확인하세요.')),
      );
      return;
    }
    HapticFeedback.selectionClick();
    final draft = sizeQuoteDraftFromShutter(
      result: estimate.result,
      companyName: estimate.companyName,
    );
    if (widget.pickMode) {
      Navigator.of(context).pop(
        SizeQuoteProductPick(
          source: SizeQuoteProductSource.shutter,
          seed: draft.seed,
          extraLines: draft.extraLines,
          note: draft.note,
          quantity: draft.quantity,
        ),
      );
      return;
    }
    final saved = await pushSizeQuoteEditor(
      context,
      seed: draft.seed,
      extraLines: draft.extraLines,
      initialNote: draft.note,
      initialQuantity: draft.quantity,
    );
    if (!mounted) return;
    if (saved != null && !saved.openExport) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('견적서를 저장했습니다.')));
    }
    unawaited(_loadSimilarQuotes());
  }

  Widget _buildShutterHeader() {
    return _ShutterHeader(
      color: QuoterTypeStyle.color(_shutterType),
      typeLabel: QuoterTypeStyle.label(_shutterType),
      hasSize: _hasSize,
      loading: _shutterLoading,
      error: _shutterError,
      estimate: _shutterEstimate,
      costs: _shutterCosts,
      clampNote: _hasSize ? quoterTableClampNote(_widthMm, _heightMm) : null,
      won: _won,
      writeLabel: widget.pickMode ? '넣기' : '견적서',
      onWriteQuote: () => unawaited(_openShutterQuoteWriter()),
      onCopy: () => unawaited(_copyQuote()),
      onEditCosts: () => unawaited(_editShutterCosts()),
      onOpenDetail: () => unawaited(_openShutterDetail()),
      onSelectCompany: _selectShutterCompany,
      onRetry: () {
        ref.invalidate(shutterPricesFutureProvider);
        _shutterPrices = null;
        unawaited(_recalcShutter());
      },
    );
  }

  /// 셔터 종류 칸: 고른 종류는 금액, 나머지는 「선택」.
  String _shutterModelLabel(String modelId) {
    final total = _shutterEstimate?.total ?? 0;
    if (modelId == _modelId && _hasSize && total > 0) {
      return '${_won.format(total)}원';
    }
    return '선택';
  }

  String? get _shutterQuoteLine {
    final estimate = _shutterEstimate;
    if (estimate == null || estimate.total <= 0) return null;
    final company = (estimate.companyName ?? '').trim();
    return [
      '셔터 ${QuoterTypeStyle.label(_shutterType)} '
          '${_won.format(_widthMm)}×${_won.format(_heightMm)} '
          '${_won.format(estimate.total)}원',
      if (company.isNotEmpty) '($company 기준)',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider);
    final editable = canEditStandardUnitPrice(user);

    return Scaffold(
      appBar: AppBar(
        title: widget.showAppBar
            ? Text(widget.pickMode ? '제품 고르기' : (widget.title ?? '단가 · 견적'))
            : null,
        toolbarHeight: widget.showAppBar ? kToolbarHeight : 44,
        automaticallyImplyLeading: widget.showAppBar,
        actions: [
          if (!widget.pickMode)
            TextButton.icon(
              onPressed: () => unawaited(_openQuoteHistory()),
              icon: const Icon(Icons.folder_open_rounded, size: 20),
              label: const Text('견적서'),
            ),
          if (widget.showHomeButton)
            IconButton(
              tooltip: '홈으로',
              icon: const Icon(Icons.home_rounded),
              onPressed: () =>
                  Navigator.of(context).popUntil((route) => route.isFirst),
            ),
          IconButton(
            tooltip: '단가표',
            onPressed: _loading || _error != null || _isShutter
                ? null
                : _openGridSheet,
            icon: const Icon(Icons.grid_on_rounded),
          ),
          IconButton(
            tooltip: '새로고침',
            onPressed: () {
              HapticFeedback.selectionClick();
              unawaited(_refreshAll());
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: '더보기',
            onSelected: (value) {
              if (_catalog == null) return;
              switch (value) {
                case 'adjust':
                  _openTool(
                    '일괄 조정',
                    _AdjustTab(
                      modelName: _selectedModel?.name ?? '-',
                      type: _adjustType,
                      valueCtrl: _adjustValueCtrl,
                      reasonCtrl: _adjustReasonCtrl,
                      cells: _cells,
                      editable: editable,
                      saving: _saving,
                      onType: (t) => setState(() => _adjustType = t),
                      onApply: _applyAdjust,
                    ),
                  );
                case 'history':
                  _openTool(
                    '변경 이력',
                    _HistoryTab(
                      adjustments: _adjustments,
                      logs: _logs,
                      openId: _openAdjustmentId,
                      won: _won,
                      dt: _dt,
                      onToggle: (id) => setState(
                        () => _openAdjustmentId = _openAdjustmentId == id
                            ? null
                            : id,
                      ),
                    ),
                  );
                case 'catalog':
                  _openTool(
                    '분류/모델',
                    _CatalogTab(
                      catalog: _catalog!,
                      editable: editable,
                      saving: _saving,
                      onAddCategory: _addCategory,
                      onRenameCategory: _renameCategory,
                      onDeleteCategory: _deleteCategory,
                      onAddModel: _addModel,
                      onRenameModel: _renameModel,
                      onDeleteModel: _deleteModel,
                    ),
                  );
                case 'export':
                  unawaited(_exportExcel());
                case 'quotes':
                  unawaited(_openQuoteHistory());
                case 'promo':
                  unawaited(_openPromoImages());
                case 'office':
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SizeQuoteOfficeScreen(),
                    ),
                  );
                case 'notes':
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SizeQuoteNoteScreen(),
                    ),
                  );
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(value: 'quotes', child: Text('견적 기록')),
              const PopupMenuItem(value: 'promo', child: Text('홍보 이미지')),
              const PopupMenuItem(value: 'office', child: Text('지사 주소')),
              const PopupMenuItem(value: 'notes', child: Text('견적 노트')),
              if (editable)
                const PopupMenuItem(value: 'adjust', child: Text('일괄 조정')),
              const PopupMenuItem(value: 'history', child: Text('변경 이력')),
              if (editable)
                const PopupMenuItem(value: 'catalog', child: Text('분류/모델')),
              const PopupMenuItem(value: 'export', child: Text('엑셀(CSV) 저장')),
            ],
          ),
        ],
      ),
      body: _loading
          ? const AppLoading(message: '단가 불러오는 중…')
          : _error != null
          ? AppErrorState(message: koreanErrorMessage(_error!), onRetry: _load)
          : _LookupTab(
              catalog: _catalog!,
              categories: _categories,
              models: _models,
              header: _isShutter ? _buildShutterHeader() : null,
              copyEnabled: _isShutter
                  ? (_shutterEstimate?.total ?? 0) > 0
                  : null,
              writeLabel: widget.pickMode ? '넣기' : '견적서',
              modelLabel: _isShutter ? _shutterModelLabel : null,
              onSwipeCategory: _swipeCategory,
              slideDir: _slideDir,
              switchNote: _switchNote,
              categoryId: _categoryId,
              modelId: _modelId,
              comparisons: _comparisons,
              widthMm: _widthMm,
              heightMm: _heightMm,
              editingWidth: _editingWidth,
              inference: _inference,
              hasSize: _hasSize,
              selectedCategory: _selectedCategory,
              selectedModel: _selectedModel,
              won: _won,
              onSelectCategory: _selectCategory,
              onSelectModel: _selectModel,
              onEditWidth: _setEditingWidth,
              onTapSizeAxis: _tapSizeAxis,
              onQuickWidth: _quickWidth,
              onQuickHeight: _quickHeight,
              onDigit: _appendDigit,
              onBackspace: _backspaceSize,
              onClearCurrent: _clearCurrentAxis,
              onClearAll: () {
                _widthCtrl.clear();
                _heightCtrl.clear();
                setState(() => _editingWidth = true);
                _persistLookup();
                if (_isShutter) unawaited(_recalcShutter());
              },
              onCopyPrice: () => unawaited(_copyQuote()),
              onSharePrice: () => unawaited(_copyQuote(share: true)),
              onShowGrid: _openGridSheet,
              similarCount: _similarQuotes.length,
              onWriteQuote: () => unawaited(_openQuoteWriter()),
              onOpenQuotes: () => unawaited(_openQuoteHistory()),
              onOpenSimilar: _similarQuotes.isEmpty
                  ? null
                  : () => unawaited(_openSimilarQuotes()),
            ),
    );
  }
}

class _LookupTab extends StatelessWidget {
  const _LookupTab({
    required this.catalog,
    required this.categories,
    required this.models,
    this.header,
    this.copyEnabled,
    this.writeLabel = '견적서',
    this.modelLabel,
    this.onSwipeCategory,
    this.slideDir = 1,
    this.switchNote,
    required this.categoryId,
    required this.modelId,
    required this.comparisons,
    required this.widthMm,
    required this.heightMm,
    required this.editingWidth,
    required this.inference,
    required this.hasSize,
    required this.selectedCategory,
    required this.selectedModel,
    required this.won,
    required this.onSelectCategory,
    required this.onSelectModel,
    required this.onEditWidth,
    required this.onTapSizeAxis,
    required this.onQuickWidth,
    required this.onQuickHeight,
    required this.onDigit,
    required this.onBackspace,
    required this.onClearCurrent,
    required this.onClearAll,
    required this.onCopyPrice,
    required this.onSharePrice,
    required this.onShowGrid,
    required this.similarCount,
    required this.onWriteQuote,
    required this.onOpenQuotes,
    this.onOpenSimilar,
  });

  final StandardUnitPriceCatalog catalog;
  final List<StandardUnitPriceCategory> categories;
  final List<StandardUnitPriceModel> models;

  /// 셔터처럼 표준단가 머리 대신 보일 금액 칸.
  final Widget? header;

  /// 키패드 「복사」·「견적서」를 켤지. null이면 표준단가 기준.
  final bool? copyEnabled;

  /// 견적서 버튼 글자. 고르기 모드는 「넣기」.
  final String writeLabel;

  /// 모델 칸 가격 대신 보일 글자. null을 돌려주면 표준단가 비교 가격.
  final String? Function(String modelId)? modelLabel;

  /// 금액 칸을 좌우로 밀면 분류를 바꾼다 (1 = 다음, -1 = 앞).
  final ValueChanged<int>? onSwipeCategory;
  final int slideDir;

  /// 분류가 바뀐 직후 금액 칸 위에 잠깐 보일 글자.
  final String? switchNote;
  final String? categoryId;
  final String? modelId;
  final List<SameSizeModelQuote> comparisons;
  final int widthMm;
  final int heightMm;
  final bool editingWidth;
  final StandardPriceInference inference;
  final bool hasSize;
  final StandardUnitPriceCategory? selectedCategory;
  final StandardUnitPriceModel? selectedModel;
  final NumberFormat won;
  final ValueChanged<String> onSelectCategory;
  final ValueChanged<String> onSelectModel;
  final ValueChanged<bool> onEditWidth;
  final ValueChanged<bool> onTapSizeAxis;
  final ValueChanged<int> onQuickWidth;
  final ValueChanged<int> onQuickHeight;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final VoidCallback onClearCurrent;
  final VoidCallback onClearAll;
  final VoidCallback onCopyPrice;
  final VoidCallback onSharePrice;
  final VoidCallback onShowGrid;
  final int similarCount;
  final VoidCallback onWriteQuote;
  final VoidCallback onOpenQuotes;
  final VoidCallback? onOpenSimilar;

  /// 금액 칸: 좌우로 밀면 분류가 바뀌고, 옆으로 넘어가는 모습과 안내가 잠깐 보인다.
  /// 키패드·모델 줄과 겹치지 않게 이 칸에서만 민다.
  Widget _swipeHeader(BuildContext context, Widget header) {
    final swipe = onSwipeCategory;
    final note = switchNote;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: swipe == null
          ? null
          : (details) {
              final v = details.primaryVelocity ?? 0;
              if (v.abs() < 250) return;
              swipe(v < 0 ? 1 : -1);
            },
      child: Stack(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, animation) {
              final incoming = child.key == ValueKey(categoryId);
              final dx = (incoming ? 0.35 : -0.35) * slideDir;
              return ClipRect(
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(dx, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: FadeTransition(opacity: animation, child: child),
                ),
              );
            },
            child: KeyedSubtree(key: ValueKey(categoryId), child: header),
          ),
          // 밀 수 있다는 표시: 양 끝의 옅은 화살표.
          if (swipe != null) ...[
            const Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Center(
                  child: Icon(
                    Icons.chevron_left_rounded,
                    size: 18,
                    color: Colors.white54,
                  ),
                ),
              ),
            ),
            const Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Center(
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: Colors.white54,
                  ),
                ),
              ),
            ),
          ],
          if (note != null)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      note,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final price = hasSize ? (inference.estimatedPrice ?? 0) : 0;
    final unavailable =
        hasSize &&
        (inference.outOfRange ||
            (!inference.isEstimated &&
                inference.match?.available == false &&
                (inference.isExactBucket || price <= 0)));
    final accent = hexToColor(
      selectedModel?.color ?? selectedCategory?.color ?? '#334155',
    );
    final headerColor = unavailable
        ? scheme.error
        : hasSize && inference.isEstimated
        ? const Color(0xFFB45309)
        : accent;
    final heightChips = selectedCategory?.name == '차고문'
        ? garageQuickHeights
        : standardQuickHeights;
    SameSizeModelQuote? quoteOf(String id) {
      for (final q in comparisons) {
        if (q.modelId == id) return q;
      }
      return null;
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Column(
      children: [
        _swipeHeader(
          context,
          header ??
              _PriceHeader(
                color: headerColor,
                hasSize: hasSize,
                unavailable: unavailable,
                price: price,
                inference: inference,
                won: won,
                onCopyPrice: onCopyPrice,
                onSharePrice: onSharePrice,
                onShowGrid: onShowGrid,
                onWriteQuote: onWriteQuote,
                onOpenQuotes: onOpenQuotes,
                writeLabel: writeLabel,
              ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: _CategoryTabs(
            categories: categories,
            selectedId: categoryId,
            onSelect: onSelectCategory,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              clipBehavior: Clip.hardEdge,
              itemCount: models.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final model = models[i];
                return _ModelTile(
                  name: model.name,
                  color: hexToColor(model.color),
                  selected: model.id == modelId,
                  quote: quoteOf(model.id),
                  hasSize: hasSize,
                  won: won,
                  label: modelLabel?.call(model.id),
                  onTap: () => onSelectModel(model.id),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: _SizeTapCard(
                  caption: '폭',
                  value: widthMm > 0 ? won.format(widthMm) : '·····',
                  color: const Color(0xFF1D4ED8),
                  selected: editingWidth,
                  onTap: () => onTapSizeAxis(true),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  '×',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                ),
              ),
              Expanded(
                flex: 6,
                child: _SizeTapCard(
                  caption: '높이',
                  value: heightMm > 0 ? won.format(heightMm) : '·····',
                  color: const Color(0xFF0F766E),
                  selected: !editingWidth,
                  onTap: () => onTapSizeAxis(false),
                ),
              ),
              IconButton(
                tooltip: '사이즈 지움',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                onPressed: widthMm > 0 || heightMm > 0 ? onClearAll : null,
                icon: const Icon(Icons.backspace_outlined, size: 20),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 4, 12, 4 + bottomInset),
            child: Column(
              children: [
                _LabeledChipRow(
                  // 따로 한 줄을 쓰면 모델·분류마다 키패드가 밀리므로 같은 줄 끝에 둔다.
                  trailing: similarCount > 0 && onOpenSimilar != null
                      ? _ChoicePill(
                          label: '비슷한 견적 $similarCount',
                          icon: Icons.history_rounded,
                          selected: false,
                          color: scheme.primary,
                          onTap: onOpenSimilar!,
                        )
                      : null,
                  label: editingWidth ? '폭' : '높이',
                  color: editingWidth
                      ? const Color(0xFF1D4ED8)
                      : const Color(0xFF0F766E),
                  children: [
                    for (final mm
                        in editingWidth ? standardQuickWidths : heightChips)
                      _ChoicePill(
                        label: mm == 2150
                            ? '2150 4단'
                            : mm == 2700
                            ? '2700 5단'
                            : '$mm',
                        selected: editingWidth ? widthMm == mm : heightMm == mm,
                        color: editingWidth
                            ? const Color(0xFF1D4ED8)
                            : const Color(0xFF0F766E),
                        onTap: () =>
                            editingWidth ? onQuickWidth(mm) : onQuickHeight(mm),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: _InlineKeypad(
                    editingWidth: editingWidth,
                    canCopy:
                        copyEnabled ?? (hasSize && !unavailable && price > 0),
                    onDigit: onDigit,
                    onBackspace: onBackspace,
                    onClear: onClearCurrent,
                    onToggleAxis: () => onEditWidth(!editingWidth),
                    onCopy: onCopyPrice,
                    onWriteQuote: onWriteQuote,
                    writeLabel: writeLabel,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PriceHeader extends StatefulWidget {
  const _PriceHeader({
    required this.color,
    required this.hasSize,
    required this.unavailable,
    required this.price,
    required this.inference,
    required this.won,
    required this.onCopyPrice,
    required this.onSharePrice,
    required this.onShowGrid,
    required this.onWriteQuote,
    required this.onOpenQuotes,
    this.writeLabel = '견적서',
  });

  final String writeLabel;
  final Color color;
  final bool hasSize;
  final bool unavailable;
  final int price;
  final StandardPriceInference inference;
  final NumberFormat won;
  final VoidCallback onCopyPrice;
  final VoidCallback onSharePrice;
  final VoidCallback onShowGrid;
  final VoidCallback onWriteQuote;
  final VoidCallback onOpenQuotes;

  @override
  State<_PriceHeader> createState() => _PriceHeaderState();
}

class _PriceHeaderState extends State<_PriceHeader>
    with _DetailSheetHost<_PriceHeader> {
  String get _amountText {
    if (!widget.hasSize) return '모델 고르고 폭·높이를 넣으세요';
    if (widget.unavailable) return '해당 사이즈 불가';
    if (widget.price > 0) return '${widget.won.format(widget.price)}원';
    return '단가 없음';
  }

  @override
  Widget build(BuildContext context) {
    final canCopy = widget.hasSize && !widget.unavailable && widget.price > 0;
    return Material(
      color: widget.color,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: _kHeaderRowHeight,
              child: Row(
                children: [
                  if (widget.hasSize && widget.inference.isEstimated)
                    const _HeaderTag(
                      label: '추정',
                      bg: Color(0xFFFDE68A),
                      fg: Color(0xFF78350F),
                    ),
                  if (widget.hasSize && widget.inference.outOfRange)
                    const _HeaderTag(
                      label: '초과',
                      bg: Color(0xFFFECACA),
                      fg: Color(0xFF7F1D1D),
                    ),
                  if (widget.hasSize &&
                      (widget.inference.isEstimated ||
                          widget.inference.outOfRange))
                    const SizedBox(width: 8),
                  Expanded(
                    child: GestureDetector(
                      onTap: canCopy ? widget.onCopyPrice : null,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _amountText,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '견적 기록',
                    onPressed: widget.onOpenQuotes,
                    color: Colors.white,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.folder_open_rounded),
                  ),
                  if (canCopy)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: FilledButton(
                        onPressed: widget.onWriteQuote,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: widget.color,
                          minimumSize: const Size(56, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        child: Text(widget.writeLabel),
                      ),
                    ),
                  TextButton(
                    onPressed: () => openDetailSheet(widget.color, _details),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('펴기'),
                  ),
                  IconButton(
                    tooltip: '단가표',
                    onPressed: widget.onShowGrid,
                    color: Colors.white,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.grid_on_rounded),
                  ),
                ],
              ),
            ),
            // 셔터 머리와 같은 높이의 부제 줄 — 분류를 바꿔도 아래 키패드가 움직이지 않게.
            _HeaderSubtitle(
              widget.hasSize ? describeSizeLookup(widget.inference) : '표준단가 기준',
            ),
          ],
        ),
      ),
    );
  }

  /// 「펴기」 시트 내용: 한글 금액, 조회 설명, 공유·단가표·견적서.
  List<Widget> _details(BuildContext sheetContext) {
    final canCopy = widget.hasSize && !widget.unavailable && widget.price > 0;
    return [
      _SheetAmount(_amountText),
      if (canCopy) _SheetWords(koreanWonInWords(widget.price)),
      if (widget.hasSize) _SheetNote(describeSizeLookup(widget.inference)),
      _SheetActions(
        children: [
          if (canCopy)
            _SheetAction(
              icon: Icons.ios_share_rounded,
              label: '공유',
              onPressed: closeSheetThen(sheetContext, widget.onSharePrice),
            ),
          _SheetAction(
            icon: Icons.grid_on_rounded,
            label: '단가표',
            onPressed: closeSheetThen(sheetContext, widget.onShowGrid),
          ),
          if (canCopy)
            _SheetAction(
              icon: Icons.edit_note_rounded,
              label: widget.writeLabel,
              onPressed: closeSheetThen(sheetContext, widget.onWriteQuote),
            ),
        ],
      ),
    ];
  }
}

class _HeaderTag extends StatelessWidget {
  const _HeaderTag({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: fg),
      ),
    );
  }
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.name,
    required this.color,
    required this.selected,
    required this.quote,
    required this.hasSize,
    required this.won,
    required this.onTap,
    this.label,
  });

  final String name;
  final Color color;
  final bool selected;
  final SameSizeModelQuote? quote;
  final bool hasSize;
  final NumberFormat won;
  final VoidCallback onTap;

  /// 가격 대신 보일 글자 (셔터처럼 같은 사이즈 비교가 없는 분류).
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final priceText =
        label ??
        (!hasSize
            ? '선택'
            : (quote == null || quote!.unavailable)
            ? '불가'
            : '${won.format(quote!.price)}원');
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.0,
      child: Material(
        color: selected ? color : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      color: selected ? Colors.white : color,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    priceText,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      height: 1.0,
                      color: selected
                          ? Colors.white.withValues(alpha: 0.95)
                          : scheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LabeledChipRow extends StatelessWidget {
  const _LabeledChipRow({
    required this.label,
    required this.color,
    required this.children,
    this.trailing,
  });

  final String label;
  final Color color;
  final List<Widget> children;

  /// 줄 오른쪽 끝에 붙는 칸 (예: 비슷한 견적). 줄 높이는 그대로다.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 36,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ),
        Expanded(child: _ChoiceChipRow(children: children)),
        if (trailing != null) ...[const SizedBox(width: 6), trailing!],
      ],
    );
  }
}

class _InlineKeypad extends StatelessWidget {
  const _InlineKeypad({
    required this.editingWidth,
    required this.canCopy,
    required this.onDigit,
    required this.onBackspace,
    required this.onClear,
    required this.onToggleAxis,
    required this.onCopy,
    required this.onWriteQuote,
    this.writeLabel = '견적서',
  });

  final String writeLabel;
  final bool editingWidth;
  final bool canCopy;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final VoidCallback onClear;
  final VoidCallback onToggleAxis;
  final VoidCallback onCopy;
  final VoidCallback onWriteQuote;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['00', '0', '←'],
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final actionH = constraints.maxHeight < 220
            ? 36.0
            : constraints.maxHeight < 280
            ? 40.0
            : 44.0;
        final gap = constraints.maxHeight < 220 ? 2.0 : 4.0;
        final digitSize = constraints.maxHeight < 220 ? 20.0 : 24.0;

        Widget keyBtn(String key) {
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.all(1),
              child: FilledButton.tonal(
                onPressed: () {
                  if (key == '←') {
                    onBackspace();
                  } else {
                    onDigit(key);
                  }
                },
                style: FilledButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  backgroundColor: scheme.surfaceContainerHighest,
                  foregroundColor: scheme.onSurface,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    key,
                    style: TextStyle(
                      fontSize: digitSize,
                      fontWeight: FontWeight.w900,
                      height: 1,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return Column(
          children: [
            Expanded(
              child: Column(
                children: [
                  for (final row in rows)
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final key in row) keyBtn(key)],
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: gap),
            SizedBox(
              height: actionH,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: editingWidth
                          ? onClear
                          : (canCopy ? onCopy : onClear),
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(0, actionH),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          editingWidth ? '폭 지움' : (canCopy ? '복사' : '높이 지움'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FilledButton(
                      onPressed: editingWidth
                          ? onToggleAxis
                          : (canCopy ? onWriteQuote : onToggleAxis),
                      style: FilledButton.styleFrom(
                        minimumSize: Size(0, actionH),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          editingWidth
                              ? '다음 · 높이'
                              : (canCopy ? writeLabel : '폭으로'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PriceGrid extends StatelessWidget {
  const _PriceGrid({
    required this.cells,
    required this.inference,
    required this.hasSize,
    required this.won,
    required this.onSetSize,
  });

  final List<StandardUnitPriceRow> cells;
  final StandardPriceInference inference;
  final bool hasSize;
  final NumberFormat won;
  final void Function(int widthMm, int heightMm) onSetSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final axes = gridAxesFromCells(cells.map((c) => c.asCell));
    final highlightKeys = {
      for (final cell in inference.highlightCells) cell.key,
    };
    String heightLabel(int size) {
      if (size == 2150) return '2150 4단';
      if (size == 2700) return '2700 5단';
      return '$size';
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const pad = 12.0;
        const minAxis = 64.0;
        const minData = 52.0;
        const minHead = 36.0;
        const minCell = 40.0;
        final availW = constraints.maxWidth - pad * 2;
        final dataCols = axes.widths.length;
        final minTableW = minAxis + minData * dataCols;
        final fillW = dataCols > 0 && minTableW <= availW;
        final axisW = fillW ? (availW * 0.24).clamp(64.0, 92.0) : minAxis;
        final dataW = dataCols == 0
            ? minData
            : fillW
            ? (availW - axisW) / dataCols
            : minData;
        final headH = minHead;
        final cellH = fillW ? 56.0 : minCell;
        final table = Table(
          border: TableBorder.all(color: scheme.outlineVariant),
          columnWidths: {
            0: FixedColumnWidth(axisW),
            for (var i = 0; i < dataCols; i++) i + 1: FixedColumnWidth(dataW),
          },
          children: [
            TableRow(
              children: [
                _GridCorner(height: headH),
                for (final w in axes.widths)
                  _GridHead(caption: '폭', value: '$w', height: headH),
              ],
            ),
            for (final h in axes.heights)
              TableRow(
                children: [
                  _GridAxisCell(
                    caption: '높이',
                    value: heightLabel(h),
                    height: cellH,
                  ),
                  for (final w in axes.widths)
                    _LookupGridCell(
                      cell: _lookupCell(cells, w, h),
                      selected:
                          hasSize &&
                          !inference.isEstimated &&
                          !inference.outOfRange &&
                          inference.bucketWidth == w &&
                          inference.bucketHeight == h,
                      highlighted: hasSize && highlightKeys.contains('${w}_$h'),
                      outOfRange: hasSize && inference.outOfRange,
                      estimated: hasSize && inference.isEstimated,
                      height: cellH,
                      large: fillW,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onSetSize(w, h);
                      },
                    ),
                ],
              ),
          ],
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(pad, 0, pad, 16),
            child: table,
          ),
        );
      },
    );
  }
}

StandardUnitPriceRow? _lookupCell(
  List<StandardUnitPriceRow> cells,
  int width,
  int height,
) {
  for (final cell in cells) {
    if (cell.widthMm == width && cell.heightMm == height) return cell;
  }
  return null;
}

class _ChoiceChipRow extends StatelessWidget {
  const _ChoiceChipRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    // 세로 Wrap은 키패드 높이를 밀어 overflow를 낸다. 한 줄 가로 스크롤로 고정.
    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) => children[i],
      ),
    );
  }
}

class _CategoryTabs extends StatelessWidget {
  const _CategoryTabs({
    required this.categories,
    required this.selectedId,
    required this.onSelect,
  });

  final List<StandardUnitPriceCategory> categories;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (categories.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          for (final cat in categories)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onSelect(cat.id);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: cat.id == selectedId
                        ? hexToColor(cat.color)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    cat.name,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      color: cat.id == selectedId
                          ? Colors.white
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? color
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 14, color: color),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: selected
                          ? Colors.white
                          : icon != null
                          ? color
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SizeTapCard extends StatelessWidget {
  const _SizeTapCard({
    required this.caption,
    required this.value,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String caption;
  final String value;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final placeholder = value.contains('·');
    return Material(
      color: selected ? color.withValues(alpha: 0.14) : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected ? color : color.withValues(alpha: 0.35),
          width: selected ? 1.8 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                Text(
                  caption,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: color,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      placeholder ? value : '$value mm',
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                        letterSpacing: placeholder ? 1.2 : 0,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GridCorner extends StatelessWidget {
  const _GridCorner({this.height = 36});
  final double height;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF334155),
      child: SizedBox(
        height: height,
        child: Center(
          child: Text(
            '높이↓\n폭→',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 9,
              height: 1.15,
            ),
          ),
        ),
      ),
    );
  }
}

class _GridHead extends StatelessWidget {
  const _GridHead({
    required this.caption,
    required this.value,
    this.height = 36,
  });
  final String caption;
  final String value;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF1D4ED8),
      child: SizedBox(
        height: height,
        child: Center(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$caption\n',
                  style: const TextStyle(
                    color: Color(0xFFBFDBFE),
                    fontWeight: FontWeight.w800,
                    fontSize: 9,
                    height: 1.05,
                  ),
                ),
                TextSpan(
                  text: value,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 10,
                    height: 1.05,
                  ),
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

class _GridAxisCell extends StatelessWidget {
  const _GridAxisCell({
    required this.caption,
    required this.value,
    this.height = 40,
  });
  final String caption;
  final String value;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFCCFBF1),
      child: SizedBox(
        height: height,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$caption\n',
                    style: const TextStyle(
                      color: Color(0xFF0F766E),
                      fontWeight: FontWeight.w800,
                      fontSize: 9,
                      height: 1.05,
                    ),
                  ),
                  TextSpan(
                    text: value,
                    style: const TextStyle(
                      color: Color(0xFF134E4A),
                      fontWeight: FontWeight.w900,
                      fontSize: 11,
                      height: 1.05,
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

class _LookupGridCell extends StatelessWidget {
  const _LookupGridCell({
    required this.cell,
    required this.selected,
    required this.onTap,
    this.highlighted = false,
    this.outOfRange = false,
    this.estimated = false,
    this.height = 40,
    this.large = false,
  });

  final StandardUnitPriceRow? cell;
  final bool selected;
  final bool highlighted;
  final bool outOfRange;
  final bool estimated;
  final VoidCallback onTap;
  final double height;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final blocked = cell != null && !cell!.available;
    final priced = cell != null && !blocked && cell!.price > 0;
    final label = blocked
        ? 'X'
        : priced
        ? '${(cell!.price / 10000).round()}만'
        : '-';
    final ring = selected
        ? const Color(0xFF0F172A)
        : highlighted
        ? (outOfRange ? const Color(0xFFDC2626) : const Color(0xFFFBBF24))
        : null;
    return Material(
      color: blocked
          ? const Color(0xFF7F1D1D)
          : selected
          ? const Color(0xFFFFF7ED)
          : highlighted && estimated
          ? const Color(0xFFFEF3C7)
          : highlighted && outOfRange
          ? const Color(0xFFFEE2E2)
          : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: DecoratedBox(
          decoration: ring == null
              ? const BoxDecoration()
              : BoxDecoration(border: Border.all(color: ring, width: 2)),
          child: SizedBox(
            height: height,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: large ? 18 : 11,
                  fontWeight: FontWeight.w900,
                  color: blocked
                      ? Colors.white
                      : selected
                      ? const Color(0xFF9A3412)
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdjustTab extends StatefulWidget {
  const _AdjustTab({
    required this.modelName,
    required this.type,
    required this.valueCtrl,
    required this.reasonCtrl,
    required this.cells,
    required this.editable,
    required this.saving,
    required this.onType,
    required this.onApply,
  });

  final String modelName;
  final StandardAdjustType type;
  final TextEditingController valueCtrl;
  final TextEditingController reasonCtrl;
  final List<StandardUnitPriceRow> cells;
  final bool editable;
  final bool saving;
  final ValueChanged<StandardAdjustType> onType;
  final VoidCallback onApply;

  @override
  State<_AdjustTab> createState() => _AdjustTabState();
}

class _AdjustTabState extends State<_AdjustTab> {
  @override
  void initState() {
    super.initState();
    widget.valueCtrl.addListener(_onValue);
  }

  @override
  void didUpdateWidget(covariant _AdjustTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valueCtrl != widget.valueCtrl) {
      oldWidget.valueCtrl.removeListener(_onValue);
      widget.valueCtrl.addListener(_onValue);
    }
  }

  @override
  void dispose() {
    widget.valueCtrl.removeListener(_onValue);
    super.dispose();
  }

  void _onValue() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final value = num.tryParse(widget.valueCtrl.text.replaceAll(',', '')) ?? 0;
    final preview = widget.cells
        .where(
          (c) =>
              c.available &&
              applyPriceAdjustment(
                    oldPrice: c.price,
                    type: widget.type,
                    value: value,
                  ) !=
                  c.price,
        )
        .length;
    final amountWords = widget.type == StandardAdjustType.amount
        ? koreanWonInWords(value.round())
        : '';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          '선택한 모델(${widget.modelName})의 단가 있는 칸만 바꿉니다. 플러스는 인상, 마이너스(-10% · -100,000원)는 인하입니다. 불가(X)·0원 칸은 그대로 두고, 없는 사이즈는 만들지 않습니다.',
        ),
        const SizedBox(height: 12),
        SegmentedButton<StandardAdjustType>(
          segments: const [
            ButtonSegment(
              value: StandardAdjustType.percent,
              label: Text('% 조정'),
            ),
            ButtonSegment(
              value: StandardAdjustType.amount,
              label: Text('금액 조정'),
            ),
          ],
          selected: {widget.type},
          onSelectionChanged: (s) => widget.onType(s.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: widget.valueCtrl,
          keyboardType: const TextInputType.numberWithOptions(
            signed: true,
            decimal: true,
          ),
          inputFormatters: widget.type == StandardAdjustType.amount
              ? const [ThousandsFormatter(signed: true)]
              : const [],
          onTap: () => widget.valueCtrl.selection = TextSelection(
            baseOffset: 0,
            extentOffset: widget.valueCtrl.text.length,
          ),
          decoration: InputDecoration(
            labelText: widget.type == StandardAdjustType.percent
                ? '조정률(%)'
                : '조정액(원)',
            hintText: widget.type == StandardAdjustType.percent
                ? '예: 5 또는 -5'
                : '예: -100',
            helperText: widget.type == StandardAdjustType.amount
                ? (amountWords.isEmpty ? '인하는 -100처럼 이 칸에 입력하세요' : amountWords)
                : (value == 0
                      ? '인상은 양수, 인하는 음수입니다. 이 칸에 입력하세요'
                      : '$value% ${value < 0 ? '인하' : '인상'}'),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: widget.reasonCtrl,
          decoration: const InputDecoration(
            labelText: '사유',
            hintText: '예: 원자재 인상 / 프로모션 인하',
          ),
        ),
        const SizedBox(height: 12),
        Text('변경 예정 칸: $preview개'),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: !widget.editable || widget.saving ? null : widget.onApply,
          child: const Text('모델 단가 일괄 적용'),
        ),
      ],
    );
  }
}

class _HistoryTab extends StatefulWidget {
  const _HistoryTab({
    required this.adjustments,
    required this.logs,
    required this.openId,
    required this.won,
    required this.dt,
    required this.onToggle,
  });

  final List<StandardUnitPriceAdjustment> adjustments;
  final List<StandardUnitPriceChangeLog> logs;
  final String? openId;
  final NumberFormat won;
  final DateFormat dt;
  final ValueChanged<String> onToggle;

  @override
  State<_HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<_HistoryTab> {
  bool _yearly = false;
  String? _openId;

  @override
  Widget build(BuildContext context) {
    final adjustments = widget.adjustments;
    final logs = widget.logs;
    final won = widget.won;
    final dt = widget.dt;
    final logTuples = logs
        .map(
          (l) => (
            adjustmentId: l.adjustmentId,
            widthMm: l.widthMm,
            heightMm: l.heightMm,
            oldPrice: l.oldPrice,
            newPrice: l.newPrice,
          ),
        )
        .toList();
    String editorOf(StandardUnitPriceAdjustment row) {
      final name = row.userName.trim();
      return name.isEmpty ? '알 수 없음' : name;
    }

    String labelOf(StandardUnitPriceAdjustment row) {
      final base = describeStandardAdjustment(
        type: row.adjustmentType,
        value: row.adjustmentValue,
        cells: row.cellsAffected,
        id: row.id,
        logs: logTuples,
      );
      if (row.adjustmentType != 'manual' && row.cellsAffected > 1) {
        return '$base (${row.cellsAffected}칸)';
      }
      return base;
    }

    String labelWithEditor(StandardUnitPriceAdjustment row) =>
        '${labelOf(row)} · ${editorOf(row)}';

    var raiseCount = 0;
    var cutCount = 0;
    for (final row in adjustments) {
      if (row.adjustmentType == 'manual') {
        final delta = logs
            .where((l) => l.adjustmentId == row.id)
            .fold<int>(0, (s, l) => s + (l.newPrice - l.oldPrice));
        if (delta > 0) raiseCount += 1;
        if (delta < 0) cutCount += 1;
      } else if (row.adjustmentValue > 0) {
        raiseCount += 1;
      } else if (row.adjustmentValue < 0) {
        cutCount += 1;
      }
    }
    final periodMap = <String, List<String>>{};
    final periodEditors = <String, List<String>>{};
    final byUser = <String, int>{};
    for (final row in adjustments) {
      final q = seoulYearQuarter(row.createdAt);
      final key = _yearly ? '${q.year}년' : '${q.year}년 ${q.quarter}분기';
      periodMap.putIfAbsent(key, () => []).add(labelWithEditor(row));
      final editors = periodEditors.putIfAbsent(key, () => []);
      final editor = editorOf(row);
      if (!editors.contains(editor)) editors.add(editor);
      byUser[editor] = (byUser[editor] ?? 0) + 1;
    }
    final periodKeys = periodMap.keys.toList()..sort((a, b) => b.compareTo(a));
    final lastLabel = adjustments.isEmpty
        ? '-'
        : labelWithEditor(adjustments.first);
    final userNames = byUser.keys.toList()
      ..sort((a, b) => (byUser[b] ?? 0).compareTo(byUser[a] ?? 0));
    if (adjustments.isEmpty && logs.isEmpty) {
      return const AppEmpty(
        message: '아직 단가 변경 이력이 없습니다. 수정하면 연도별·분기별 통계가 쌓입니다.',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const Text('단가 변동 통계', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('분기별')),
            ButtonSegment(value: true, label: Text('연도별')),
          ],
          selected: {_yearly},
          onSelectionChanged: (s) => setState(() => _yearly = s.first),
        ),
        const SizedBox(height: 10),
        Text('조정 ${adjustments.length}회 · 인상 $raiseCount · 인하 $cutCount'),
        Text(
          '최근 적용 $lastLabel',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        if (adjustments.isNotEmpty)
          Text(
            '최근 수정 ${editorOf(adjustments.first)} · ${dt.format(adjustments.first.createdAt.toLocal())}',
          ),
        const SizedBox(height: 8),
        for (final key in periodKeys)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              key,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              '${periodMap[key]!.length}회 · ${periodMap[key]!.join(' · ')}\n수정한 사람: ${(periodEditors[key] ?? const []).join(', ')}',
            ),
          ),
        if (userNames.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('수정한 사람', style: TextStyle(fontWeight: FontWeight.w800)),
          for (final name in userNames)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              trailing: Text('${byUser[name]}회'),
            ),
        ],
        const SizedBox(height: 16),
        const Text(
          '변경이 어떻게 이뤄졌는지',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        for (final row in adjustments) ...[
          Card(
            child: InkWell(
              onTap: () =>
                  setState(() => _openId = _openId == row.id ? null : row.id),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        if ((row.categoryName ?? '').isNotEmpty)
                          row.categoryName,
                        row.modelName ?? '모델',
                      ].join(' / '),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${labelOf(row)}'
                      '${row.adjustmentType != 'manual' && row.cellsAffected > 1 ? ' · ${row.cellsAffected}칸에 각각 적용' : ''}',
                    ),
                    Text(
                      '수정한 사람: ${row.userName.trim().isEmpty ? '알 수 없음' : row.userName}',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    Text('사유: ${row.reason}'),
                    Text(
                      dt.format(row.createdAt.toLocal()),
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (_openId == row.id) ...[
                      const Divider(),
                      for (final log in logs.where(
                        (l) => l.adjustmentId == row.id,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${log.widthMm}×${log.heightMm}${log.userName.trim().isEmpty ? '' : ' · ${log.userName}'}  ${won.format(log.oldPrice)} → ${won.format(log.newPrice)}',
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        const Text('칸별 변화 흐름', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        for (final log in logs)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${log.modelName ?? '-'}  ${log.widthMm}×${log.heightMm}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${dt.format(log.createdAt.toLocal())} · ${log.reason} · ${log.userName}',
            ),
            trailing: Text(
              '${won.format(log.oldPrice)}→${won.format(log.newPrice)}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
      ],
    );
  }
}

class _CatalogTab extends StatelessWidget {
  const _CatalogTab({
    required this.catalog,
    required this.editable,
    required this.saving,
    required this.onAddCategory,
    required this.onRenameCategory,
    required this.onDeleteCategory,
    required this.onAddModel,
    required this.onRenameModel,
    required this.onDeleteModel,
  });

  final StandardUnitPriceCatalog catalog;
  final bool editable;
  final bool saving;
  final ValueChanged<String> onAddCategory;
  final void Function(StandardUnitPriceCategory cat, String name)
  onRenameCategory;
  final ValueChanged<StandardUnitPriceCategory> onDeleteCategory;
  final void Function(String categoryId, String name) onAddModel;
  final void Function(StandardUnitPriceModel model, String name) onRenameModel;
  final ValueChanged<StandardUnitPriceModel> onDeleteModel;

  Future<String?> _prompt(BuildContext context, String title, String initial) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '이름'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('확인'),
          ),
        ],
      ),
    ).whenComplete(ctrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    if (!editable) {
      return const AppEmpty(
        message: '분류·모델 수정은 표준단가 수정 권한이 필요합니다.',
        icon: Icons.lock_outline_rounded,
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const Text(
          'standard_unit_price_categories / standard_unit_price_models',
          style: TextStyle(fontSize: 11),
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: saving
              ? null
              : () async {
                  final name = await _prompt(context, '큰 분류 추가', '');
                  if (name != null && name.isNotEmpty) onAddCategory(name);
                },
          child: const Text('큰 분류 추가'),
        ),
        const SizedBox(height: 12),
        for (final cat in catalog.categories) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: hexToColor(cat.color),
              radius: 8,
            ),
            title: Text(
              cat.name,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            subtitle: Text('모델 ${catalog.modelsFor(cat.id).length}개'),
            trailing: Wrap(
              children: [
                IconButton(
                  tooltip: '수정',
                  onPressed: saving
                      ? null
                      : () async {
                          final name = await _prompt(
                            context,
                            '분류 수정',
                            cat.name,
                          );
                          if (name != null && name.isNotEmpty) {
                            onRenameCategory(cat, name);
                          }
                        },
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: '삭제',
                  onPressed: saving ? null : () => onDeleteCategory(cat),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
          for (final model in catalog.modelsFor(cat.id))
            ListTile(
              contentPadding: const EdgeInsets.only(left: 12),
              leading: CircleAvatar(
                backgroundColor: hexToColor(model.color),
                radius: 7,
              ),
              title: Text(model.name),
              trailing: Wrap(
                children: [
                  IconButton(
                    tooltip: '수정',
                    onPressed: saving
                        ? null
                        : () async {
                            final name = await _prompt(
                              context,
                              '모델 수정',
                              model.name,
                            );
                            if (name != null && name.isNotEmpty) {
                              onRenameModel(model, name);
                            }
                          },
                    icon: const Icon(Icons.edit_outlined, size: 20),
                  ),
                  IconButton(
                    tooltip: '삭제',
                    onPressed: saving ? null : () => onDeleteModel(model),
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: saving
                  ? null
                  : () async {
                      final name = await _prompt(
                        context,
                        '모델 추가 · ${cat.name}',
                        '',
                      );
                      if (name != null && name.isNotEmpty) {
                        onAddModel(cat.id, name);
                      }
                    },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('모델 추가'),
            ),
          ),
          const Divider(),
        ],
      ],
    );
  }
}

/// 셔터를 고르면 표준단가 머리 대신 보이는 금액 칸. 사이즈가 들어가면 바로 계산된다.
class _ShutterHeader extends StatefulWidget {
  const _ShutterHeader({
    required this.color,
    required this.typeLabel,
    required this.hasSize,
    required this.loading,
    required this.error,
    required this.estimate,
    required this.costs,
    required this.clampNote,
    required this.won,
    required this.writeLabel,
    required this.onWriteQuote,
    required this.onCopy,
    required this.onEditCosts,
    required this.onOpenDetail,
    required this.onSelectCompany,
    required this.onRetry,
  });

  final Color color;
  final String typeLabel;
  final bool hasSize;
  final bool loading;
  final Object? error;
  final ShutterQuickEstimate? estimate;
  final ShutterQuickCosts costs;
  final String? clampNote;
  final NumberFormat won;
  final String writeLabel;
  final VoidCallback onWriteQuote;
  final VoidCallback onCopy;
  final VoidCallback onEditCosts;
  final VoidCallback onOpenDetail;
  final ValueChanged<String> onSelectCompany;
  final VoidCallback onRetry;

  @override
  State<_ShutterHeader> createState() => _ShutterHeaderState();
}

class _ShutterHeaderState extends State<_ShutterHeader>
    with _DetailSheetHost<_ShutterHeader> {
  String get _amountText {
    final estimate = widget.hasSize ? widget.estimate : null;
    final total = estimate?.total ?? 0;
    if (!widget.hasSize) return '셔터 종류 고르고 폭·높이를 넣으세요';
    if (widget.error != null) return '셔터 단가를 불러오지 못했습니다';
    if (widget.loading && estimate == null) return '계산 중…';
    if (total > 0) return '${widget.won.format(total)}원';
    return '금액 없음';
  }

  String get _subtitle {
    final company = (widget.estimate?.companyName ?? '').trim();
    return [
      '셔터 ${widget.typeLabel}',
      if (widget.hasSize && company.isNotEmpty) '$company 기준',
      if (!widget.costs.isDefault) '비용 조정됨',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final estimate = widget.hasSize ? widget.estimate : null;
    final ready = (estimate?.total ?? 0) > 0;
    const white = Colors.white;

    return Material(
      color: widget.color,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: _kHeaderRowHeight,
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: ready ? widget.onCopy : null,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _amountText,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: white,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.error != null)
                    TextButton(
                      onPressed: widget.onRetry,
                      style: TextButton.styleFrom(foregroundColor: white),
                      child: const Text('다시'),
                    ),
                  if (ready)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: FilledButton(
                        onPressed: widget.onWriteQuote,
                        style: FilledButton.styleFrom(
                          backgroundColor: white,
                          foregroundColor: widget.color,
                          minimumSize: const Size(56, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        child: Text(widget.writeLabel),
                      ),
                    ),
                  TextButton(
                    onPressed: () => openDetailSheet(widget.color, _details),
                    style: TextButton.styleFrom(
                      foregroundColor: white,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('펴기'),
                  ),
                ],
              ),
            ),
            _HeaderSubtitle(
              widget.clampNote == null ? _subtitle : '※ ${widget.clampNote}',
              warn: widget.clampNote != null,
            ),
          ],
        ),
      ),
    );
  }

  /// 「펴기」 시트 내용: 업체 비교, 한글 금액, 항목별 금액, 비용 조정·자세히.
  /// 업체를 고르면 시트가 열린 채로 금액이 바뀐다.
  List<Widget> _details(BuildContext sheetContext) {
    const white = Colors.white;
    final dim = white.withValues(alpha: 0.9);
    final estimate = widget.hasSize ? widget.estimate : null;
    final total = estimate?.total ?? 0;
    final comparisons = estimate?.comparisons ?? const <CompanyComparisonRow>[];
    return [
      _SheetAmount(_amountText),
      _SheetNote(
        widget.clampNote == null ? _subtitle : '※ ${widget.clampNote}',
      ),
      if (comparisons.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final row in comparisons)
                _SheetCompanyPill(
                  label:
                      '${row.company.companyName} '
                      '${widget.won.format(row.totalAmount)}',
                  selected: row.company.id == estimate?.companyId,
                  color: widget.color,
                  onTap: () => widget.onSelectCompany(row.company.id),
                ),
            ],
          ),
        ),
      if (total > 0) _SheetWords(koreanWonInWords(total)),
      if (estimate != null)
        for (final item in estimate.result.breakdown)
          if (item.amount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: dim),
                    ),
                  ),
                  Text(
                    '${widget.won.format(item.amount)}원',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: dim,
                    ),
                  ),
                ],
              ),
            ),
      _SheetActions(
        children: [
          _SheetAction(
            icon: Icons.tune_rounded,
            label: '비용 조정',
            onPressed: closeSheetThen(sheetContext, widget.onEditCosts),
          ),
          if (widget.hasSize)
            _SheetAction(
              icon: Icons.open_in_full_rounded,
              label: '자세히',
              onPressed: closeSheetThen(sheetContext, widget.onOpenDetail),
            ),
        ],
      ),
    ];
  }
}

/// 금액 칸 첫 줄 높이. 버튼 유무와 상관없이 셔터·표준단가 머리를 같은 높이로 둔다.
const double _kHeaderRowHeight = 40;

/// 금액 칸 둘째 줄(한 줄 고정). 셔터·표준단가 머리가 같은 높이가 되게 함께 쓴다.
class _HeaderSubtitle extends StatelessWidget {
  const _HeaderSubtitle(this.text, {this.warn = false});

  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, right: 8),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          height: 1.25,
          fontWeight: warn ? FontWeight.w800 : FontWeight.w700,
          color: warn
              ? const Color(0xFFFDE68A)
              : Colors.white.withValues(alpha: 0.9),
        ),
      ),
    );
  }
}

/// 금액 칸 「펴기」: 금액 칸을 늘리지 않고 아래에서 시트로 올린다.
/// 시트가 열린 동안 금액 칸이 새 값으로 바뀌면 시트도 다시 그린다.
mixin _DetailSheetHost<T extends StatefulWidget> on State<T> {
  final ValueNotifier<int> _sheetRev = ValueNotifier<int>(0);
  bool _sheetOpen = false;

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sheetOpen) return;
    // 빌드 중에 다른 화면(시트)을 다시 그리게 하면 안 되므로 다음 프레임에.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sheetRev.value++;
    });
  }

  @override
  void dispose() {
    _sheetRev.dispose();
    super.dispose();
  }

  VoidCallback closeSheetThen(BuildContext sheetContext, VoidCallback action) {
    return () {
      Navigator.of(sheetContext).pop();
      action();
    };
  }

  Future<void> openDetailSheet(
    Color color,
    List<Widget> Function(BuildContext sheetContext) builder,
  ) async {
    HapticFeedback.selectionClick();
    _sheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: color,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => ValueListenableBuilder<int>(
          valueListenable: _sheetRev,
          builder: (context, _, _) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              16,
              10,
              16,
              12 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.white54,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                ...builder(sheetContext),
              ],
            ),
          ),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
  }
}

class _SheetAmount extends StatelessWidget {
  const _SheetAmount(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        style: const TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w900,
          color: Colors.white,
          height: 1.15,
        ),
      ),
    );
  }
}

class _SheetWords extends StatelessWidget {
  const _SheetWords(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: Colors.white,
          height: 1.3,
        ),
      ),
    );
  }
}

class _SheetNote extends StatelessWidget {
  const _SheetNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Colors.white.withValues(alpha: 0.9),
          height: 1.3,
        ),
      ),
    );
  }
}

class _SheetCompanyPill extends StatelessWidget {
  const _SheetCompanyPill({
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
      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: selected ? color : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetActions extends StatelessWidget {
  const _SheetActions({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(alignment: WrapAlignment.end, spacing: 4, children: children),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(foregroundColor: Colors.white),
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}
