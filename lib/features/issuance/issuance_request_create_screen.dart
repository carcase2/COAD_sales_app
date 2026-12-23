import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:coad_customer_calls/core/utils/korean_amount_words.dart';
import 'package:coad_customer_calls/features/contract/contract_request_repository.dart';
import 'package:coad_customer_calls/features/issuance/issuance_domain_tab.dart';
import 'package:coad_customer_calls/features/issuance/issuance_helpers.dart';
import 'package:coad_customer_calls/features/issuance/issuance_request_provider.dart';
import 'package:coad_customer_calls/features/issuance/issuance_theme.dart';
import 'package:coad_customer_calls/features/quoter/quoter_formatters.dart';
import 'package:coad_customer_calls/models/overdue_install_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/services/notification_service.dart';
import 'package:coad_customer_calls/features/sales_calls/widgets/image_source_sheet.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class IssuanceRequestCreateScreen extends ConsumerStatefulWidget {
  const IssuanceRequestCreateScreen({
    super.key,
    required this.initialDomain,
    this.taxPrefill,
    this.showContractTab = false,
  });

  final IssuanceDomain initialDomain;
  final TaxInvoicePrefill? taxPrefill;

  /// 세금계산서·이행증권 옆에 계약서 탭을 보인다. 누르면 [IssuanceOpenContract] 를 돌려주고 닫힌다.
  final bool showContractTab;

  @override
  ConsumerState<IssuanceRequestCreateScreen> createState() =>
      _IssuanceRequestCreateScreenState();
}

class _IssuanceRequestCreateScreenState
    extends ConsumerState<IssuanceRequestCreateScreen> {
  final _taxFormKey = GlobalKey<FormState>();
  final _bondFormKey = GlobalKey<FormState>();
  final _rand = Random();
  final _storage = Supabase.instance.client.storage.from('tax-invoices');
  final _client = Supabase.instance.client;

  late IssuanceDomain _domain;
  bool _saving = false;

  // Tax invoice
  final _taxCustomerName = TextEditingController();
  final _taxRegistrationNumber = TextEditingController();
  final _taxIssueDate = TextEditingController();
  final _taxTotalAmount = TextEditingController();
  static const _taxItemNameOptions = ['스피드도어', '오버헤드도어', '차고문', '셔터'];
  final _taxItemName = TextEditingController(text: '셔터');
  final _taxEmail = TextEditingController();
  final _taxPercentageCtrl = TextEditingController(text: '100');
  int _taxPercentage = 100;
  String _taxItemType = '선급금';
  String _taxItemNameChoice = '셔터';
  bool _taxMesRegistered = false;
  bool _taxUrgent = false;
  String? _taxBranch;
  String? _pendingPrefillBranch;
  List<PlatformFile> _taxBizFiles = [];
  List<String> _branchOptions = [];
  String? _taxReusedBizUrl;
  Timer? _siteLookupDebounce;
  List<IssuanceRequestRow> _recentSites = [];
  bool _recentSitesLoading = false;
  String _recentSiteQuery = '';
  int _recentSiteSeq = 0;

  /// 저장이 중간에 끊겼을 때 이미 등록된 단계 — 다시 저장해도 같은 요청이 두 번 들어가지 않게.
  /// 키에 입력 내용이 들어 있어, 내용을 고치면 새 요청으로 본다.
  final Map<String, String> _savedMasterIds = {};
  final Map<String, IssuanceCreateResult> _savedResults = {};

  // Performance bond — 계약이행·선급금은 같이 요청 가능, 하자이행은 단독.
  static const _bondTypeOrder = ['계약이행', '선급금', '하자이행'];
  Set<String> _bondTypes = {'계약이행'};
  final Map<String, _BondTypeTerms> _bondTerms = {
    '계약이행': _BondTypeTerms(rate: '10', period: '1'),
    '선급금': _BondTypeTerms(rate: '100', period: '1'),
    '하자이행': _BondTypeTerms(rate: '3', period: '1'),
  };
  final _bondCompanyName = TextEditingController();
  final _bondEmail = TextEditingController();
  final _bondContractAmount = TextEditingController();
  final _bondContractDate = TextEditingController();
  final _bondConstructionEndDate = TextEditingController();
  final _bondRequestDeadline = TextEditingController();
  List<PlatformFile> _bondBizFiles = [];
  List<PlatformFile> _bondContractFiles = [];
  List<String> _bondReusedBizUrls = [];
  final _formScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _domain = widget.initialDomain;
    _taxIssueDate.text = _nowYmdHm();
    _bondContractDate.text = _todayYmd();
    _bondConstructionEndDate.text = _todayYmd();
    final prefill = widget.taxPrefill;
    if (prefill != null) {
      _applyTaxPrefill(prefill);
    }
    _taxTotalAmount.addListener(_onMoneyFieldChanged);
    _bondContractAmount.addListener(_onMoneyFieldChanged);
    _taxCustomerName.addListener(_onSiteNameChanged);
    _bondCompanyName.addListener(_onSiteNameChanged);
    _loadBranches();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadRecentSites(prefill?.customerName ?? ''));
    });
  }

  void _applyTaxPrefill(TaxInvoicePrefill prefill) {
    _taxCustomerName.text = prefill.customerName;
    if (prefill.totalAmount != null && prefill.totalAmount! > 0) {
      _taxTotalAmount.text = _formatAmountInput(prefill.totalAmount!);
    }
    _taxItemType = prefill.itemType;
    _taxMesRegistered = prefill.mesRegistered;
    final item = (prefill.itemName ?? '').trim();
    if (item.isNotEmpty) {
      _taxItemName.text = item;
      _taxItemNameChoice = _taxItemNameOptions.contains(item) ? item : '기타';
    }
    _pendingPrefillBranch = prefill.branch;
  }

  String _formatAmountInput(int amount) {
    final s = amount.toString();
    final chars = <String>[];
    for (var i = 0; i < s.length; i++) {
      final idx = s.length - i;
      chars.add(s[i]);
      if (idx > 1 && idx % 3 == 1) chars.add(',');
    }
    return chars.join();
  }

  void _onMoneyFieldChanged() {
    if (mounted) setState(() {});
  }

  void _onSiteNameChanged() {
    _siteLookupDebounce?.cancel();
    _siteLookupDebounce = Timer(const Duration(milliseconds: 350), () {
      final q = _domain == IssuanceDomain.taxInvoice
          ? _taxCustomerName.text
          : _bondCompanyName.text;
      unawaited(_loadRecentSites(q));
    });
  }

  Future<void> _loadRecentSites(String query) async {
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    final q = query.trim();
    final domain = _domain;
    final seq = ++_recentSiteSeq;
    setState(() {
      _recentSitesLoading = true;
      _recentSiteQuery = q;
    });
    try {
      // 글자를 칠 때마다 1년치를 다시 받지 않도록 이미 받은 목록에서 찾는다.
      final rows = await ref.read(issuanceAllRowsProvider(domain).future);
      if (!mounted || seq != _recentSiteSeq) return;
      final found = await ref
          .read(issuanceRequestServiceProvider)
          .searchOwnRecentMasters(
            domain: domain,
            userName: user.name,
            userId: user.id,
            query: q,
            limit: 12,
            rows: rows,
          );
      if (!mounted || seq != _recentSiteSeq) return;
      setState(() {
        _recentSites = found;
        _recentSitesLoading = false;
      });
    } catch (_) {
      if (!mounted || seq != _recentSiteSeq) return;
      ref.invalidate(issuanceAllRowsProvider(domain));
      setState(() {
        _recentSites = [];
        _recentSitesLoading = false;
      });
    }
  }

  void _applyRecentSite(IssuanceRequestRow row) {
    HapticFeedback.selectionClick();
    if (row.domain == IssuanceDomain.taxInvoice) {
      final name = (row.master['customer_name'] ?? '').toString();
      final reg = (row.master['customer_registration_number'] ?? '').toString();
      final email = (row.master['email'] ?? '').toString();
      final branch = (row.master['branch'] ?? '').toString().trim();
      final item = (row.master['item_name'] ?? '').toString().trim();
      _taxCustomerName.text = name;
      _taxRegistrationNumber.text = reg;
      _taxEmail.text = email;
      if (branch.isNotEmpty) _taxBranch = branch;
      if (item.isNotEmpty) {
        _taxItemName.text = item;
        _taxItemNameChoice = _taxItemNameOptions.contains(item) ? item : '기타';
      }
      _taxMesRegistered = row.master['mes_registered'] == true;
      final biz = (row.master['business_registration_image_url'] ?? '')
          .toString()
          .trim();
      _taxReusedBizUrl = biz.isEmpty ? null : biz;
      _taxBizFiles = [];
    } else {
      final name = (row.master['company_name'] ?? '').toString();
      final email = (row.master['email'] ?? '').toString();
      _bondCompanyName.text = name;
      _bondEmail.text = email;
      final type = (row.master['bond_type'] ?? '').toString().trim();
      if (type.isNotEmpty && _bondTypeOrder.contains(type)) {
        _bondTypes = {type};
      }
      _bondReusedBizUrls = _bondBusinessUrlsFromRow(row);
      _bondBizFiles = [];
    }
    setState(() {});
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('${row.title} 정보를 불러왔습니다.')));
  }

  List<String> _bondBusinessUrlsFromRow(IssuanceRequestRow row) {
    final raw = row.issue?['request_image_url'];
    if (raw == null) return const [];
    try {
      if (raw is Map) {
        final business = raw['business'];
        if (business is List) {
          return business
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList();
        }
      }
      final decoded = jsonDecode(raw.toString());
      if (decoded is Map && decoded['business'] is List) {
        return (decoded['business'] as List)
            .map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Widget _buildRecentSitePicker() {
    if (_recentSites.isEmpty && !_recentSitesLoading) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _recentSiteQuery.isEmpty ? '최근 내 요청' : '같은 현장 불러오기',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
          ),
          if (_recentSitesLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(minHeight: 2),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                // 한 화면에 약 3개. 나머지는 좌우 스크롤.
                const gap = 8.0;
                final cardW = (constraints.maxWidth - gap * 2) / 3;
                return SizedBox(
                  height: 78,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _recentSites.length,
                    separatorBuilder: (_, _) => const SizedBox(width: gap),
                    itemBuilder: (context, index) {
                      final row = _recentSites[index];
                      final scheme = Theme.of(context).colorScheme;
                      final dateLabel = row.createdAtText.replaceAll('-', '.');
                      return SizedBox(
                        width: cardW,
                        child: Material(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.55,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _applyRecentSite(row),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                10,
                                10,
                                10,
                                10,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5,
                                      height: 1.2,
                                    ),
                                  ),
                                  const Spacer(),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      dateLabel,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _taxTotalAmount.removeListener(_onMoneyFieldChanged);
    _bondContractAmount.removeListener(_onMoneyFieldChanged);
    _taxCustomerName.removeListener(_onSiteNameChanged);
    _bondCompanyName.removeListener(_onSiteNameChanged);
    _siteLookupDebounce?.cancel();
    _taxCustomerName.dispose();
    _taxRegistrationNumber.dispose();
    _taxIssueDate.dispose();
    _taxTotalAmount.dispose();
    _taxItemName.dispose();
    _taxEmail.dispose();
    _taxPercentageCtrl.dispose();
    _bondCompanyName.dispose();
    _bondEmail.dispose();
    _bondContractAmount.dispose();
    for (final terms in _bondTerms.values) {
      terms.dispose();
    }
    _bondContractDate.dispose();
    _bondConstructionEndDate.dispose();
    _bondRequestDeadline.dispose();
    _formScrollController.dispose();
    super.dispose();
  }

  Future<void> _scrollFormToTop() async {
    if (!_formScrollController.hasClients) return;
    await _formScrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  List<String> get _selectedBondTypes =>
      _bondTypeOrder.where(_bondTypes.contains).toList();

  bool get _bondIsDefectOnly =>
      _bondTypes.length == 1 && _bondTypes.contains('하자이행');

  void _toggleBondType(String type) {
    setState(() {
      if (type == '하자이행') {
        _bondTypes = {'하자이행'};
        return;
      }
      final next = {..._bondTypes}..remove('하자이행');
      if (next.contains(type)) {
        if (next.length <= 1) return;
        next.remove(type);
      } else {
        next.add(type);
      }
      _bondTypes = next;
    });
  }

  String _bondPeriodUnit(String type) => type == '하자이행' ? '년' : '달';

  String? _bondTermsError(String type) {
    final terms = _bondTerms[type];
    if (terms == null) return '$type 보증 정보를 입력하세요.';
    final rate = double.tryParse(terms.rate.text.trim()) ?? 0;
    if (rate <= 0 || rate > 100) {
      return '$type 보증금율은 0~100 사이로 입력하세요.';
    }
    if (_parseGuaranteePeriodValue(terms.period.text) <= 0) {
      return type == '하자이행'
          ? '하자이행 보증기간(년)을 입력하세요. (예: 1, 2)'
          : '$type 보증기간(달)을 입력하세요. (예: 1, 6, 12)';
    }
    return null;
  }

  String? _firstBondValidationMessage() {
    if (_selectedBondTypes.isEmpty) {
      return '증권 종류를 선택하세요.';
    }
    if (_bondCompanyName.text.trim().isEmpty) {
      return '업체명을 입력하세요.';
    }
    if (_parseMoney(_bondContractAmount.text) <= 0) {
      return '계약금액을 입력하세요.';
    }
    for (final type in _selectedBondTypes) {
      final err = _bondTermsError(type);
      if (err != null) return err;
    }
    if (_bondContractDate.text.trim().isEmpty) {
      return '시공 시작일을 선택하세요.';
    }
    if (_bondConstructionEndDate.text.trim().isEmpty) {
      return '시공 종료일을 선택하세요.';
    }
    return null;
  }

  Future<void> _loadBranches() async {
    try {
      final res = await _client.from('regions').select('branch_type');
      final set = <String>{};
      for (final row in List<Map<String, dynamic>>.from(res)) {
        final v = (row['branch_type'] ?? '').toString().trim();
        if (v.isNotEmpty) set.add(v);
      }
      final list = set.toList()..sort();
      if (!mounted) return;
      setState(() {
        _branchOptions = list;
        final wanted = _pendingPrefillBranch?.trim();
        if (wanted != null && wanted.isNotEmpty && list.contains(wanted)) {
          _taxBranch = wanted;
        } else {
          _taxBranch ??= list.isNotEmpty ? list.first : null;
        }
      });
    } catch (_) {}
  }

  String _todayYmd() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  String _nowYmdHm() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')} '
        '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
  }

  /// 발행요청일시 텍스트("2026-06-10 13:30")에서 날짜 부분만 (DATE 컬럼용).
  String _taxIssueDateOnly() {
    final raw = _taxIssueDate.text.trim();
    return raw.length >= 10 ? raw.substring(0, 10) : raw;
  }

  /// 발행요청일시 → ISO timestamp (requester_date 컬럼용).
  String _taxIssueDateTimeIso() {
    final parsed = DateTime.tryParse(_taxIssueDate.text.trim());
    return (parsed ?? DateTime.now()).toIso8601String();
  }

  /// 품목명 칩 색상 (bg, fg).
  (Color, Color) _itemNameChipColors(String option) {
    switch (option) {
      case '스피드도어':
        return (Colors.blue.shade100, Colors.blue.shade900);
      case '오버헤드도어':
        return (Colors.green.shade100, Colors.green.shade900);
      case '차고문':
        return (Colors.orange.shade100, Colors.orange.shade900);
      case '셔터':
        return (Colors.purple.shade100, Colors.purple.shade900);
      default:
        return (Colors.blueGrey.shade100, Colors.blueGrey.shade900);
    }
  }

  static final _branchChipPalette = <(Color, Color)>[
    (Colors.indigo.shade100, Colors.indigo.shade900),
    (Colors.teal.shade100, Colors.teal.shade900),
    (Colors.deepOrange.shade100, Colors.deepOrange.shade900),
    (Colors.pink.shade100, Colors.pink.shade900),
    (Colors.lightGreen.shade100, Colors.green.shade900),
    (Colors.cyan.shade100, Colors.cyan.shade900),
    (Colors.amber.shade100, Colors.brown.shade800),
    (Colors.deepPurple.shade100, Colors.deepPurple.shade900),
  ];

  /// 지사 칩 색상 — 순서대로 팔레트 순환.
  (Color, Color) _branchChipColors(int index) {
    return _branchChipPalette[index % _branchChipPalette.length];
  }

  String _safe(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return 'unknown';
    final normalized = trimmed
        // Supabase Storage object key 호환을 위해 ASCII 안전 문자만 허용.
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[_\-.]+|[_\-.]+$'), '');
    return normalized.isEmpty ? 'unknown' : normalized;
  }

  String _safeFileName(String originalName) {
    final dot = originalName.lastIndexOf('.');
    final hasExt = dot > 0 && dot < originalName.length - 1;
    final rawBase = hasExt ? originalName.substring(0, dot) : originalName;
    final rawExt = hasExt ? originalName.substring(dot + 1) : '';

    final safeBase = _safe(rawBase);
    final safeExt = _safe(rawExt).toLowerCase();

    if (safeExt.isEmpty) return safeBase;
    return '$safeBase.$safeExt';
  }

  Future<List<PlatformFile>> _pickFiles({required bool imageOnly}) async {
    final source = await showSalesCallImageSourceSheet(
      context,
      title: imageOnly ? '사진 추가' : '파일 추가',
    );
    if (source == null) return [];
    if (source == SalesCallImageSource.camera) {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (shot == null) return [];
      final file = File(shot.path);
      final size = await file.length();
      if (size > 10 * 1024 * 1024) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('10MB를 넘는 파일은 첨부할 수 없습니다.')),
          );
        }
        return [];
      }
      return [PlatformFile(name: shot.name, path: shot.path, size: size)];
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: imageOnly
          ? const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif']
          : const [
              'jpg',
              'jpeg',
              'png',
              'gif',
              'webp',
              'bmp',
              'heic',
              'heif',
              'pdf',
            ],
    );
    if (result == null) return [];
    final accepted = <PlatformFile>[];
    var rejected = false;
    for (final f in result.files) {
      if (f.path == null) continue;
      if (f.size > 10 * 1024 * 1024) {
        rejected = true;
        continue;
      }
      final mime = lookupMimeType(f.path!);
      if (mime == null) continue;
      final ok = imageOnly
          ? mime.startsWith('image/')
          : (mime.startsWith('image/') || mime == 'application/pdf');
      if (ok) accepted.add(f);
    }
    if (rejected && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('10MB를 넘는 파일은 제외했습니다.')));
    }
    return accepted;
  }

  /// 이미지는 압축 후 업로드 (상담 첨부 B2 업로드와 동일 정책 — quality 80, 1920×1080).
  Future<Uint8List> _readCompressedBytes(String path) async {
    final mime = lookupMimeType(path);
    if (mime == null || !mime.startsWith('image/')) {
      return File(path).readAsBytes();
    }
    try {
      final compressed = await FlutterImageCompress.compressWithFile(
        path,
        quality: 80,
        minWidth: 1920,
        minHeight: 1080,
      );
      if (compressed != null && compressed.isNotEmpty) return compressed;
    } catch (_) {
      // 압축 실패 시 원본 업로드 (안전 장치)
    }
    return File(path).readAsBytes();
  }

  Future<List<String>> _uploadFiles({
    required List<PlatformFile> files,
    required String rootPath,
    required String ownerName,
  }) async {
    final date = _todayYmd();
    final safeOwner = _safe(ownerName.isEmpty ? 'unknown' : ownerName);
    final urls = <String>[];
    for (final f in files) {
      final p = f.path;
      if (p == null) continue;
      final bytes = await _readCompressedBytes(p);
      final original = _safeFileName(f.name);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final rand = _rand.nextInt(999999).toString().padLeft(6, '0');
      final objectPath =
          '$rootPath/$safeOwner/$date/${stamp}_${rand}_$original';
      final mime = lookupMimeType(p);
      await _storage.uploadBinary(
        objectPath,
        bytes,
        fileOptions: FileOptions(upsert: false, contentType: mime),
      );
      urls.add(_storage.getPublicUrl(objectPath));
    }
    return urls;
  }

  int _parseMoney(String raw) =>
      (double.tryParse(raw.replaceAll(',', '').trim()) ?? 0).round();

  Widget _buildKoreanAmountHint(TextEditingController controller) {
    final label = koreanWonInWords(_parseMoney(controller.text));
    if (label.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 2),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.85),
        ),
      ),
    );
  }

  /// coad_home과 동일: 계약이행/선급금=달, 하자이행=년 (입력값 그대로 정수 저장)
  int _parseGuaranteePeriodValue(String raw) {
    final text = raw.trim().toLowerCase().replaceAll(' ', '');
    if (text.isEmpty) return 0;
    final numeric = text
        .replaceAll('개월', '')
        .replaceAll('달', '')
        .replaceAll('년', '');
    return (double.tryParse(numeric) ?? 0).round();
  }

  /// 웹 `generateInvoiceNumber` 와 동일: `TAX-YYYYMM-랜덤4자리`.
  String _generateTaxInvoiceNumber() {
    final now = DateTime.now();
    final ym = '${now.year}${now.month.toString().padLeft(2, '0')}';
    final random = _rand.nextInt(10000).toString().padLeft(4, '0');
    return 'TAX-$ym-$random';
  }

  Future<String> _generateBondNumber() async {
    const prefix = 'BOND';
    final now = DateTime.now();
    final ym = '${now.year}${now.month.toString().padLeft(2, '0')}';
    final fullPrefix = '$prefix-$ym-';
    final rows = await _client
        .from('performance_bonds')
        .select('bond_number')
        .like('bond_number', '$fullPrefix%')
        .order('created_at', ascending: false)
        .limit(1);
    int next = 1;
    if (rows.isNotEmpty) {
      final last = (rows.first['bond_number'] ?? '').toString();
      final n = int.tryParse(last.split('-').last) ?? 0;
      next = n + 1;
    }
    return '$fullPrefix${next.toString().padLeft(4, '0')}';
  }

  Future<void> _pickDate(
    TextEditingController ctrl, {
    DateTime? firstDate,
  }) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(ctrl.text) ?? now,
      firstDate: firstDate ?? DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10),
    );
    if (date != null) {
      ctrl.text =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      setState(() {});
    }
  }

  Future<void> _pickDateTime(TextEditingController ctrl) async {
    final now = DateTime.now();
    final current = DateTime.tryParse(ctrl.text) ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null) return;
    ctrl.text =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    setState(() {});
  }

  Future<String?> _validateCurrentForm() async {
    if (_domain == IssuanceDomain.taxInvoice) {
      if (!_taxFormKey.currentState!.validate()) {
        return '필수 입력값을 확인해주세요.';
      }
      if (!_taxMesRegistered &&
          _taxBizFiles.isEmpty &&
          (_taxReusedBizUrl == null || _taxReusedBizUrl!.isEmpty)) {
        return '사업자등록증 이미지를 첨부하거나, MES에 있으면 \'MES 등록 여부\'를 켜 주세요.';
      }
      if (_taxBranch == null || _taxBranch!.trim().isEmpty) {
        return '지사를 선택해주세요.';
      }
      return null;
    }

    final precheck = _firstBondValidationMessage();
    if (precheck != null) {
      await _scrollFormToTop();
      return precheck;
    }
    if (!_bondFormKey.currentState!.validate()) {
      await _scrollFormToTop();
      return '필수 입력값을 확인해 주세요.';
    }
    if (_bondBizFiles.isEmpty && _bondReusedBizUrls.isEmpty) {
      return '사업자등록증 파일을 1개 이상 첨부해주세요.';
    }
    if (_bondContractFiles.isEmpty) {
      return '계약서 파일을 1개 이상 첨부해주세요.';
    }
    final contractDate = DateTime.tryParse(_bondContractDate.text.trim());
    final endDate = DateTime.tryParse(_bondConstructionEndDate.text.trim());
    if (contractDate == null || endDate == null) {
      return '시공 시작일/종료일을 입력해주세요.';
    }
    if (endDate.isBefore(contractDate)) {
      return '시공 종료일은 시작일 이후여야 합니다.';
    }
    return null;
  }

  String _formatWonDisplay(int amount) {
    if (amount <= 0) return '-';
    final s = amount.toString();
    final chars = <String>[];
    for (int i = 0; i < s.length; i++) {
      final idx = s.length - i;
      chars.add(s[i]);
      if (idx > 1 && idx % 3 == 1) chars.add(',');
    }
    return '${chars.join()}원';
  }

  String _fileNames(List<PlatformFile> files) =>
      files.isEmpty ? '-' : files.map((f) => f.name).join(', ');

  List<_ReviewSection> _buildReviewSections() {
    if (_domain == IssuanceDomain.taxInvoice) {
      final totalAmount = _parseMoney(_taxTotalAmount.text);
      final taxAmount = totalAmount ~/ 11;
      final supplyAmount = totalAmount - taxAmount;
      return [
        _ReviewSection(
          title: '기본 정보',
          rows: [
            ('구분', '세금계산서'),
            ('고객명(현장명)', _taxCustomerName.text.trim()),
            (
              '종사업자번호',
              _taxRegistrationNumber.text.trim().isEmpty
                  ? '-'
                  : _taxRegistrationNumber.text.trim(),
            ),
            ('발급요청일시', _taxIssueDate.text.trim()),
            ('부가세 포함 총액', _formatWonDisplay(totalAmount)),
            ('한글 금액', koreanWonInWords(totalAmount)),
            ('공급가액', _formatWonDisplay(supplyAmount)),
            ('세액', _formatWonDisplay(taxAmount)),
          ],
        ),
        _ReviewSection(
          title: '항목 설정',
          rows: [
            ('발급 퍼센트', '$_taxPercentage%'),
            ('항목 구분', _taxItemType),
            ('품목명', _taxItemName.text.trim()),
          ],
        ),
        _ReviewSection(
          title: '지사/옵션',
          rows: [
            ('지사', _taxBranch ?? '-'),
            (
              '이메일',
              _taxEmail.text.trim().isEmpty ? '-' : _taxEmail.text.trim(),
            ),
            ('MES 등록', _taxMesRegistered ? '예' : '아니오'),
            ('긴급 발급요청', _taxUrgent ? '예' : '아니오'),
          ],
        ),
        _ReviewSection(
          title: '첨부',
          rows: [
            (
              '사업자등록증',
              _taxBizFiles.isNotEmpty
                  ? _fileNames(_taxBizFiles)
                  : (_taxReusedBizUrl != null && _taxReusedBizUrl!.isNotEmpty)
                  ? '이전 사업자등록증 재사용'
                  : (_taxMesRegistered ? 'MES에 있음 (첨부 생략)' : '-'),
            ),
          ],
        ),
      ];
    }

    return [
      _ReviewSection(
        title: '증권 종류',
        rows: [
          (
            '종류',
            _selectedBondTypes.isEmpty ? '-' : _selectedBondTypes.join(' · '),
          ),
        ],
      ),
      _ReviewSection(
        title: '기본 정보',
        rows: [
          ('구분', '이행증권'),
          ('업체명', _bondCompanyName.text.trim()),
          (
            '이메일',
            _bondEmail.text.trim().isEmpty ? '-' : _bondEmail.text.trim(),
          ),
          (
            '계약금액(부가세 포함)',
            _formatWonDisplay(_parseMoney(_bondContractAmount.text)),
          ),
          ('한글 금액', koreanWonInWords(_parseMoney(_bondContractAmount.text))),
        ],
      ),
      _ReviewSection(
        title: '보증/기간',
        rows: [
          for (final type in _selectedBondTypes) ...[
            ('$type 보증금율', '${_bondTerms[type]!.rate.text.trim()}%'),
            (
              '$type 보증기간',
              '${_bondTerms[type]!.period.text.trim()}${_bondPeriodUnit(type)}',
            ),
          ],
          ('시공 시작일', _bondContractDate.text.trim()),
          ('시공 종료일', _bondConstructionEndDate.text.trim()),
          (
            '요청기한',
            _bondRequestDeadline.text.trim().isEmpty
                ? '-'
                : _bondRequestDeadline.text.trim(),
          ),
        ],
      ),
      _ReviewSection(
        title: '첨부',
        rows: [
          ('사업자등록증', _fileNames(_bondBizFiles)),
          ('계약서', _fileNames(_bondContractFiles)),
        ],
      ),
    ];
  }

  Future<void> _onSavePressed() async {
    if (_saving) return;
    final user = ref.read(authControllerProvider);
    if (user == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('로그인 정보가 필요합니다.')));
      return;
    }

    // 지사 목록을 못 받았으면 고를 수 없으니 저장 전에 다시 받아 본다.
    if (_domain == IssuanceDomain.taxInvoice &&
        _branchOptions.isEmpty &&
        (_taxBranch ?? '').trim().isEmpty) {
      await _loadBranches();
      if (!mounted) return;
      if (_branchOptions.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('지사 목록을 불러오지 못했습니다. 연결을 확인하고 다시 저장해 주세요.'),
          ),
        );
        return;
      }
    }

    final validationError = await _validateCurrentForm();
    if (!mounted) return;
    if (validationError != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(validationError)));
      return;
    }

    final accent = _domain == IssuanceDomain.taxInvoice
        ? Colors.indigo.shade600
        : Colors.deepOrange.shade700;
    final confirmed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _IssuanceRequestReviewScreen(
          domain: _domain,
          accent: accent,
          sections: _buildReviewSections(),
          taxBizFiles: _taxBizFiles,
          bondBizFiles: _bondBizFiles,
          bondContractFiles: _bondContractFiles,
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _performSubmit(user.name);
  }

  Future<void> _performSubmit(String userName) async {
    setState(() => _saving = true);
    try {
      final List<IssuanceCreateResult> results;
      if (_domain == IssuanceDomain.taxInvoice) {
        results = [await _submitTax(userName)];
      } else {
        results = await _submitBonds(userName);
      }
      if (!mounted) return;
      // 여기부터는 이미 등록된 뒤 — 실패해도 저장 실패로 보이면 안 된다(다시 눌러 중복 등록).
      try {
        final prefs = ref.read(appDependenciesProvider).prefs;
        for (final result in results) {
          await NotificationService.markIssuanceRequestSeen(
            prefs: prefs,
            domain: result.domain,
            masterId: result.masterId,
            issueId: result.issueId,
          );
        }
      } catch (e) {
        debugPrint('발급요청 읽음 표시 실패: $e');
      }
      if (!mounted) return;
      invalidateIssuanceCore(ref);
      final first = results.first;
      Navigator.of(context).pop(first);
      final snackName = results.length == 1
          ? first.displayName
          : '${first.displayName} · ${_selectedBondTypes.join('·')} ${results.length}건';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = NotificationService.navigatorKey.currentContext;
        if (ctx == null) return;
        ScaffoldMessenger.of(
          ctx,
        ).showSnackBar(SnackBar(content: Text('$snackName 발급요청이 등록되었습니다.')));
      });
    } catch (e) {
      if (!mounted) return;
      final partlySaved = _savedMasterIds.isNotEmpty;
      if (partlySaved) invalidateIssuanceCore(ref);
      final message = issuanceUserErrorMessage(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            partlySaved
                ? '$message\n일부만 등록되었습니다. 그대로 다시 저장하면 남은 것만 등록합니다.'
                : message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _filesKey(List<PlatformFile> files) =>
      files.map((f) => f.path ?? f.name).join('|');

  String _taxSaveKey() => jsonEncode([
    'tax',
    _taxCustomerName.text.trim(),
    _taxRegistrationNumber.text.trim(),
    _taxIssueDate.text.trim(),
    _taxTotalAmount.text.trim(),
    _taxItemType,
    _taxItemName.text.trim(),
    _taxEmail.text.trim(),
    _taxPercentage,
    _taxMesRegistered,
    _taxUrgent,
    _taxBranch,
    _taxReusedBizUrl,
    _filesKey(_taxBizFiles),
  ]);

  String _bondSaveKey(String type) => jsonEncode([
    'bond',
    type,
    _bondTerms[type]!.rate.text.trim(),
    _bondTerms[type]!.period.text.trim(),
    _bondCompanyName.text.trim(),
    _bondEmail.text.trim(),
    _bondContractAmount.text.trim(),
    _bondContractDate.text.trim(),
    _bondConstructionEndDate.text.trim(),
    _bondRequestDeadline.text.trim(),
    _bondReusedBizUrls,
    _filesKey(_bondBizFiles),
    _filesKey(_bondContractFiles),
  ]);

  Future<IssuanceCreateResult> _submitTax(String userName) async {
    if (!_taxFormKey.currentState!.validate()) {
      throw Exception('필수 입력값을 확인해주세요.');
    }
    if (!_taxMesRegistered &&
        _taxBizFiles.isEmpty &&
        (_taxReusedBizUrl == null || _taxReusedBizUrl!.isEmpty)) {
      throw Exception('사업자등록증 이미지를 1개 이상 첨부해주세요.');
    }
    if (_taxBranch == null || _taxBranch!.trim().isEmpty) {
      throw Exception('지사를 선택해주세요.');
    }

    final totalAmount = _parseMoney(_taxTotalAmount.text);
    if (totalAmount <= 0) throw Exception('총액을 올바르게 입력해주세요.');
    final taxAmount = totalAmount ~/ 11;
    final supplyAmount = totalAmount - taxAmount;
    final saveKey = _taxSaveKey();
    var masterId = _savedMasterIds[saveKey];
    if (masterId == null) {
      masterId = await _insertTaxMaster(
        userName: userName,
        totalAmount: totalAmount,
        supplyAmount: supplyAmount,
        taxAmount: taxAmount,
      );
      _savedMasterIds[saveKey] = masterId;
    }

    String? issueId;
    if (_taxUrgent) {
      final invoiceId = masterId;
      final orderRows = await _client
          .from('tax_invoice_issues')
          .select('issue_order')
          .eq('tax_invoice_id', invoiceId)
          .order('issue_order', ascending: false)
          .limit(1);
      final currentMax = (orderRows.isNotEmpty)
          ? (orderRows.first['issue_order'] as num?)?.toInt() ?? 0
          : 0;
      final issueInserted = await _client
          .from('tax_invoice_issues')
          .insert({
            'tax_invoice_id': invoiceId,
            'issue_date': _taxIssueDateOnly(),
            'issued_by': userName,
            'percentage': _taxPercentage,
            'issued_supply_amount': supplyAmount,
            'issued_tax_amount': taxAmount,
            'issued_total_amount': totalAmount,
            'invoice_image_url': null,
            'issue_order': currentMax + 1,
            'is_urgent': true,
          })
          .select('id')
          .single();
      issueId = issueInserted['id']?.toString();
    }

    return IssuanceCreateResult(
      domain: IssuanceDomain.taxInvoice,
      masterId: masterId,
      issueId: issueId,
      displayName: _taxCustomerName.text.trim(),
    );
  }

  Future<String> _insertTaxMaster({
    required String userName,
    required int totalAmount,
    required int supplyAmount,
    required int taxAmount,
  }) async {
    final invoiceNumber = _generateTaxInvoiceNumber();
    // MES 에 등록된 곳은 사업자등록증이 MES 에 있으므로 첨부 없이 보낼 수 있다 (null 저장).
    final String? imageValue;
    if (_taxBizFiles.isNotEmpty) {
      final urls = await _uploadFiles(
        files: _taxBizFiles,
        rootPath: 'business_registration',
        ownerName: _taxCustomerName.text.trim(),
      );
      imageValue = urls.length == 1 ? urls.first : jsonEncode(urls);
    } else if (_taxReusedBizUrl != null &&
        _taxReusedBizUrl!.trim().isNotEmpty) {
      imageValue = _taxReusedBizUrl!.trim();
    } else {
      imageValue = null;
    }

    final inserted = await _client
        .from('tax_invoices')
        .insert({
          'invoice_number': invoiceNumber,
          // issue_date 컬럼은 DATE 타입 — 날짜만 저장, 시간은 requester_date에.
          'issue_date': _taxIssueDateOnly(),
          'customer_name': _taxCustomerName.text.trim(),
          if (_taxRegistrationNumber.text.trim().isNotEmpty)
            'customer_registration_number': _taxRegistrationNumber.text.trim(),
          'supply_amount': supplyAmount,
          'tax_amount': taxAmount,
          'total_amount': totalAmount,
          'status': 'pending',
          'created_by': userName,
          'business_registration_image_url': imageValue,
          'requester': userName,
          // 발행요청일시(시간 포함)를 timestamp 컬럼인 requester_date에 저장.
          'requester_date': _taxIssueDateTimeIso(),
          'percentage': _taxPercentage,
          'mes_registered': _taxMesRegistered,
          'item_type': _taxItemType,
          'item_name': _taxItemName.text.trim(),
          'branch': _taxBranch,
          if (_taxEmail.text.trim().isNotEmpty) 'email': _taxEmail.text.trim(),
        })
        .select('id')
        .single();

    return inserted['id'].toString();
  }

  Future<List<IssuanceCreateResult>> _submitBonds(String userName) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final precheck = _firstBondValidationMessage();
    if (precheck != null) {
      await _scrollFormToTop();
      throw Exception(precheck);
    }
    if (!_bondFormKey.currentState!.validate()) {
      await _scrollFormToTop();
      throw Exception('필수 입력값을 확인해 주세요.');
    }
    if (_bondBizFiles.isEmpty && _bondReusedBizUrls.isEmpty) {
      throw Exception('사업자등록증 파일을 1개 이상 첨부해주세요.');
    }
    if (_bondContractFiles.isEmpty) throw Exception('계약서 파일을 1개 이상 첨부해주세요.');

    final contractAmount = _parseMoney(_bondContractAmount.text);
    if (contractAmount <= 0) throw Exception('계약금액을 올바르게 입력해주세요.');

    final contractDate = DateTime.tryParse(_bondContractDate.text.trim());
    final endDate = DateTime.tryParse(_bondConstructionEndDate.text.trim());
    if (contractDate == null || endDate == null) {
      throw Exception('시공 시작일/종료일을 입력해주세요.');
    }
    if (endDate.isBefore(contractDate)) {
      throw Exception('시공 종료일은 시작일 이후여야 합니다.');
    }

    final businessUrls = _bondBizFiles.isNotEmpty
        ? await _uploadFiles(
            files: _bondBizFiles,
            rootPath: 'bond',
            ownerName: _bondCompanyName.text.trim(),
          )
        : List<String>.from(_bondReusedBizUrls);
    final contractUrls = await _uploadFiles(
      files: _bondContractFiles,
      rootPath: 'bond',
      ownerName: _bondCompanyName.text.trim(),
    );

    final company = _bondCompanyName.text.trim();
    final results = <IssuanceCreateResult>[];
    for (final type in _selectedBondTypes) {
      final saveKey = _bondSaveKey(type);
      final result = _savedResults[saveKey] ??= await _insertOneBond(
        userName: userName,
        type: type,
        company: company,
        contractAmount: contractAmount,
        businessUrls: businessUrls,
        contractUrls: contractUrls,
        saveKey: saveKey,
      );
      results.add(result);
    }
    return results;
  }

  Future<IssuanceCreateResult> _insertOneBond({
    required String userName,
    required String type,
    required String company,
    required int contractAmount,
    required List<String> businessUrls,
    required List<String> contractUrls,
    required String saveKey,
  }) async {
    final terms = _bondTerms[type]!;
    final guaranteeRate = double.tryParse(terms.rate.text.trim()) ?? 0;
    final guaranteePeriod = _parseGuaranteePeriodValue(
      terms.period.text.trim(),
    );
    var masterId = _savedMasterIds[saveKey];
    if (masterId == null) {
      final bondNumber = await _generateBondNumber();

      final inserted = await _client
          .from('performance_bonds')
          .insert({
            'bond_number': bondNumber,
            'bond_type': type,
            'company_name': company,
            'contract_amount': contractAmount,
            'guarantee_rate': guaranteeRate,
            'guarantee_period': guaranteePeriod,
            'contract_date': _bondContractDate.text.trim(),
            if (_bondRequestDeadline.text.trim().isNotEmpty)
              'request_deadline': _bondRequestDeadline.text.trim(),
            'status': 'pending',
            'created_by': userName,
            'requester': userName,
            'requester_date': DateTime.now().toIso8601String(),
            if (_bondEmail.text.trim().isNotEmpty)
              'email': _bondEmail.text.trim(),
            'bond_image_url': null,
          })
          .select('id')
          .single();
      masterId = inserted['id'].toString();
      _savedMasterIds[saveKey] = masterId;
    }

    final issueInserted = await _client
        .from('performance_bond_issues')
        .insert({
          'performance_bond_id': masterId,
          'request_image_url': jsonEncode({
            'business': businessUrls,
            'contract': contractUrls,
          }),
          'bond_image_url': null,
          'issue_order': 1,
          'construction_start_date': _bondContractDate.text.trim(),
          'construction_end_date': _bondConstructionEndDate.text.trim(),
          'issue_date': _todayYmd(),
          'issued_by': userName,
        })
        .select('id')
        .single();

    return IssuanceCreateResult(
      domain: IssuanceDomain.performanceBond,
      masterId: masterId,
      issueId: issueInserted['id']?.toString(),
      displayName: company.isNotEmpty ? company : type,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isTax = _domain == IssuanceDomain.taxInvoice;
    final taxPendingAsync = ref.watch(
      issuancePendingCountProvider(IssuanceDomain.taxInvoice),
    );
    final bondPendingAsync = ref.watch(
      issuancePendingCountProvider(IssuanceDomain.performanceBond),
    );
    final taxCount = taxPendingAsync.valueOrNull;
    final bondCount = bondPendingAsync.valueOrNull;
    final accent = IssuanceVisual.domainAccent(_domain, scheme);
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final actionsBottom = 12.0 + safeBottom;
    final inputTheme = Theme.of(context).inputDecorationTheme.copyWith(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300, width: 1.2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: accent, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.red.shade400, width: 1.4),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.red.shade600, width: 1.8),
      ),
      labelStyle: TextStyle(
        color: Colors.grey.shade700,
        fontWeight: FontWeight.w600,
      ),
      floatingLabelStyle: TextStyle(color: accent, fontWeight: FontWeight.w700),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('발급요청 등록'),
          backgroundColor: accent,
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white),
          titleTextStyle: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        body: Stack(
          children: [
            SafeArea(
              // 키보드가 떠도 전체 화면을 폼 스크롤에 쓸 수 있도록
              // 헤더·전환 버튼·항목 구분도 스크롤 영역 안에 둔다.
              child: Theme(
                data: Theme.of(
                  context,
                ).copyWith(inputDecorationTheme: inputTheme),
                child: SingleChildScrollView(
                  controller: _formScrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isTax
                                  ? Icons.receipt_long_rounded
                                  : Icons.gavel_rounded,
                              color: accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isTax ? '세금계산서 발급요청 작성' : '이행증권 발급요청 작성',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: IssuanceDomainTab(
                                label: '세금계산서',
                                selected: isTax,
                                accent: accent,
                                count: taxCount,
                                onTap: () {
                                  if (_domain == IssuanceDomain.taxInvoice) {
                                    return;
                                  }
                                  setState(
                                    () => _domain = IssuanceDomain.taxInvoice,
                                  );
                                  unawaited(_loadRecentSites(''));
                                },
                              ),
                            ),
                            Expanded(
                              child: IssuanceDomainTab(
                                label: '이행증권',
                                selected: !isTax,
                                accent: accent,
                                count: bondCount,
                                onTap: () {
                                  if (_domain ==
                                      IssuanceDomain.performanceBond) {
                                    return;
                                  }
                                  setState(
                                    () => _domain =
                                        IssuanceDomain.performanceBond,
                                  );
                                  unawaited(_loadRecentSites(''));
                                },
                              ),
                            ),
                            if (widget.showContractTab)
                              Expanded(
                                child: IssuanceDomainTab(
                                  label: IssuanceVisual.contractLabel,
                                  selected: false,
                                  accent: accent,
                                  count: ref
                                      .watch(contractOpenCountProvider)
                                      .valueOrNull,
                                  onTap: () => unawaited(_switchToContract()),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (isTax) _buildTaxItemTypeSelector(accent),
                      if (!isTax) _buildBondTypeSelector(accent),
                      const SizedBox(height: 8),
                      _domain == IssuanceDomain.taxInvoice
                          ? _buildTaxForm()
                          : _buildBondForm(),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              right: 16,
              bottom: actionsBottom,
              child: FloatingActionButton.extended(
                onPressed: _saving
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        _onSavePressed();
                      },
                backgroundColor: accent,
                foregroundColor: Colors.white,
                extendedPadding: const EdgeInsets.symmetric(horizontal: 22),
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_rounded),
                label: Text(
                  _saving ? '저장 중...' : '저장',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 작성 중 내용이 있는지 — 이탈 확인 기준 (기본값 제외 주요 입력만).
  bool get _hasUnsavedInput =>
      _taxCustomerName.text.trim().isNotEmpty ||
      _taxRegistrationNumber.text.trim().isNotEmpty ||
      _taxTotalAmount.text.trim().isNotEmpty ||
      _taxEmail.text.trim().isNotEmpty ||
      _taxBizFiles.isNotEmpty ||
      _bondCompanyName.text.trim().isNotEmpty ||
      _bondEmail.text.trim().isNotEmpty ||
      _bondContractAmount.text.trim().isNotEmpty ||
      _bondBizFiles.isNotEmpty ||
      _bondContractFiles.isNotEmpty;

  /// 계약서는 입력 칸이 전혀 달라 계약서 작성 화면으로 넘긴다.
  Future<void> _switchToContract() async {
    HapticFeedback.selectionClick();
    if (!await _confirmDiscard() || !mounted) return;
    Navigator.of(context).pop(const IssuanceOpenContract());
  }

  Future<bool> _confirmDiscard() async {
    if (!_hasUnsavedInput || _saving) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('작성 취소'),
        content: const Text('작성 중인 발급요청 내용이 있습니다.\n저장하지 않고 나가시겠습니까?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('계속 작성'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('나가기'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Widget _buildTaxUrgentCheckbox() {
    final urgentColor = Colors.red.shade600;
    return Container(
      decoration: BoxDecoration(
        color: _taxUrgent ? urgentColor.withValues(alpha: 0.08) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _taxUrgent
              ? urgentColor.withValues(alpha: 0.6)
              : Colors.grey.shade300,
          width: _taxUrgent ? 1.6 : 1.2,
        ),
      ),
      child: CheckboxListTile(
        value: _taxUrgent,
        onChanged: (v) => setState(() => _taxUrgent = v ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        activeColor: urgentColor,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        visualDensity: VisualDensity.compact,
        title: Row(
          children: [
            Text(
              '긴급 발급요청',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
                color: _taxUrgent ? urgentColor : Colors.grey.shade800,
              ),
            ),
            const SizedBox(width: 6),
            if (_taxUrgent)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: urgentColor,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  '긴급',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
        subtitle: Text(
          '우선 처리가 필요한 경우 체크하세요',
          style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
        ),
      ),
    );
  }

  Widget _buildTaxForm() {
    return Form(
      key: _taxFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTaxUrgentCheckbox(),
          const SizedBox(height: 12),
          _sectionCard(
            title: '기본 정보',
            child: Column(
              children: [
                TextFormField(
                  controller: _taxCustomerName,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '고객명(현장명) *'),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? '고객명을 입력하세요.' : null,
                ),
                _buildRecentSitePicker(),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _taxRegistrationNumber,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: '종사업자번호',
                    hintText: '000-00-00000',
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _taxIssueDate,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: '발급요청일시 *',
                    suffixIcon: Icon(Icons.calendar_month_rounded, size: 20),
                  ),
                  onTap: () => _pickDateTime(_taxIssueDate),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? '발급요청일시를 선택하세요.' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _taxTotalAmount,
                  decoration: const InputDecoration(
                    labelText: '부가세 포함 총액(원) *',
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    const ThousandsFormatter(),
                  ],
                  validator: (v) =>
                      _parseMoney(v ?? '') <= 0 ? '총액을 입력하세요.' : null,
                ),
                _buildKoreanAmountHint(_taxTotalAmount),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: '항목 설정',
            child: Column(
              children: [
                Row(
                  children: [
                    const Text('발급 퍼센트'),
                    Expanded(
                      child: Slider(
                        value: _taxPercentage.toDouble(),
                        min: 1,
                        max: 100,
                        divisions: 99,
                        label: '$_taxPercentage%',
                        onChanged: (v) => setState(() {
                          _taxPercentage = v.round();
                          _taxPercentageCtrl.text = '$_taxPercentage';
                        }),
                      ),
                    ),
                    SizedBox(
                      width: 78,
                      child: TextFormField(
                        controller: _taxPercentageCtrl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        textInputAction: TextInputAction.done,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        decoration: const InputDecoration(
                          suffixText: '%',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                        ),
                        onChanged: (v) {
                          final n = int.tryParse(v.trim());
                          if (n == null) return;
                          final clamped = n.clamp(1, 100);
                          setState(() => _taxPercentage = clamped);
                        },
                        onEditingComplete: () {
                          // 범위 밖 입력(0, 999 등)은 확정 시 보정.
                          _taxPercentageCtrl.text = '$_taxPercentage';
                          FocusManager.instance.primaryFocus?.unfocus();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '품목명 *',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: Colors.indigo.shade600,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in _taxItemNameOptions)
                        _buildTypeChip(
                          label: option,
                          selected: _taxItemNameChoice == option,
                          selectedBg: _itemNameChipColors(option).$1,
                          selectedFg: _itemNameChipColors(option).$2,
                          onTap: () => setState(() {
                            _taxItemNameChoice = option;
                            _taxItemName.text = option;
                          }),
                        ),
                      _buildTypeChip(
                        label: '기타(직접작성)',
                        selected: _taxItemNameChoice == '기타',
                        selectedBg: Colors.blueGrey.shade100,
                        selectedFg: Colors.blueGrey.shade900,
                        onTap: () => setState(() {
                          _taxItemNameChoice = '기타';
                          if (_taxItemNameOptions.contains(
                            _taxItemName.text.trim(),
                          )) {
                            _taxItemName.clear();
                          }
                        }),
                      ),
                    ],
                  ),
                ),
                if (_taxItemNameChoice == '기타') ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _taxItemName,
                    textInputAction: TextInputAction.done,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: '품목명 직접 입력 *',
                      hintText: '예: 방화문, 자동문',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? '품목명을 입력하세요.' : null,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: '지사/옵션',
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '지사 *',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: Colors.indigo.shade600,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _branchOptions.isEmpty
                      ? Text(
                          '지사 목록을 불러오는 중...',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        )
                      : Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < _branchOptions.length; i++)
                              _buildTypeChip(
                                label: _branchOptions[i],
                                selected: _taxBranch == _branchOptions[i],
                                selectedBg: _branchChipColors(i).$1,
                                selectedFg: _branchChipColors(i).$2,
                                onTap: () => setState(
                                  () => _taxBranch = _branchOptions[i],
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _taxEmail,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(labelText: '이메일'),
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  value: _taxMesRegistered,
                  onChanged: (v) => setState(() => _taxMesRegistered = v),
                  title: const Text('MES 등록 여부'),
                  subtitle: const Text('켜면 사업자등록증 첨부를 생략할 수 있습니다'),
                  contentPadding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: '사업자등록증 첨부',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_taxReusedBizUrl != null &&
                        _taxReusedBizUrl!.isNotEmpty)
                      Chip(
                        backgroundColor: Colors.teal.withValues(alpha: 0.12),
                        label: const Text('이전 사업자등록증 재사용'),
                        onDeleted: () =>
                            setState(() => _taxReusedBizUrl = null),
                      ),
                    ..._taxBizFiles.map(
                      (f) => Chip(
                        backgroundColor: Colors.indigo.withValues(alpha: 0.08),
                        side: BorderSide(
                          color: Colors.indigo.withValues(alpha: 0.25),
                        ),
                        label: Text(f.name, overflow: TextOverflow.ellipsis),
                        onDeleted: () => setState(() {
                          _taxBizFiles = _taxBizFiles
                              .where((x) => x.path != f.path)
                              .toList();
                        }),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final files = await _pickFiles(imageOnly: true);
                    if (files.isEmpty) return;
                    setState(() {
                      _taxBizFiles = [..._taxBizFiles, ...files];
                      _taxReusedBizUrl = null;
                    });
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: Text(
                    _taxBizFiles.isEmpty && _taxReusedBizUrl != null
                        ? '다른 사업자등록증 첨부'
                        : '사업자등록증 첨부 (${_taxBizFiles.length})${_taxMesRegistered ? '' : ' *'}',
                  ),
                ),
                if (_taxMesRegistered &&
                    _taxBizFiles.isEmpty &&
                    (_taxReusedBizUrl == null ||
                        _taxReusedBizUrl!.isEmpty)) ...[
                  const SizedBox(height: 6),
                  Text(
                    'MES 등록됨 — 사업자등록증은 MES 것을 씁니다. 첨부하지 않아도 됩니다.',
                    style: TextStyle(fontSize: 12, color: Colors.teal.shade700),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTaxItemTypeSelector(Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '항목 구분 *',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: accent,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildTypeChip(
                label: '선급금',
                selected: _taxItemType == '선급금',
                selectedBg: Colors.blue.shade100,
                selectedFg: Colors.blue.shade900,
                onTap: () => setState(() => _taxItemType = '선급금'),
              ),
              _buildTypeChip(
                label: '중도금',
                selected: _taxItemType == '중도금',
                selectedBg: Colors.amber.shade100,
                selectedFg: Colors.amber.shade900,
                onTap: () => setState(() => _taxItemType = '중도금'),
              ),
              _buildTypeChip(
                label: '잔금',
                selected: _taxItemType == '잔금',
                selectedBg: Colors.purple.shade100,
                selectedFg: Colors.purple.shade900,
                onTap: () => setState(() => _taxItemType = '잔금'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBondTypeSelector(Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '증권 종류 *',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: accent,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 8),
          // 좁은 화면·큰 글자에서도 항상 1줄 (Wrap이면 하자이행이 아래로 감).
          Row(
            children: [
              for (var i = 0; i < _bondTypeOrder.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _buildBondTypeTile(
                    type: _bondTypeOrder[i],
                    selected: _bondTypes.contains(_bondTypeOrder[i]),
                    onTap: () => _toggleBondType(_bondTypeOrder[i]),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _bondIsDefectOnly
                ? '하자이행은 따로 요청합니다.'
                : '계약이행과 선급금은 같이 고를 수 있습니다. 업체·금액·첨부는 공유하고, 보증금율·기간만 종류별로 넣습니다.',
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBondTypeTile({
    required String type,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final selectedBg = switch (type) {
      '계약이행' => Colors.indigo.shade100,
      '선급금' => Colors.orange.shade100,
      '하자이행' => Colors.teal.shade100,
      _ => Colors.blueGrey.shade100,
    };
    final selectedFg = switch (type) {
      '계약이행' => Colors.indigo.shade900,
      '선급금' => Colors.orange.shade900,
      '하자이행' => Colors.teal.shade900,
      _ => Colors.blueGrey.shade900,
    };
    return Material(
      color: selected ? selectedBg : Colors.grey.shade50,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? selectedFg.withValues(alpha: 0.35)
                  : Colors.grey.shade300,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              type,
              maxLines: 1,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? selectedFg : Colors.black87,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 가로 스크롤 카드: 제목 + 라벨 + 입력 한 줄.
  double _bondTermsCardListHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return 12 + 18 * scale + 6 + 14 * scale + 4 + 44 * scale + 12;
  }

  Widget _buildBondTypeTermsPanel({
    required String type,
    required bool compact,
  }) {
    final accent = switch (type) {
      '계약이행' => Colors.indigo,
      '선급금' => Colors.orange,
      '하자이행' => Colors.teal,
      _ => Colors.blueGrey,
    };
    final terms = _bondTerms[type]!;
    final unit = _bondPeriodUnit(type);

    Widget labeledField({
      required String label,
      required TextEditingController controller,
      required TextInputType keyboardType,
      required String? Function(String?) validator,
      TextInputAction textInputAction = TextInputAction.next,
      String? suffixText,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accent.shade800,
            ),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: controller,
            textInputAction: textInputAction,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              isDense: true,
              suffixText: suffixText,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 10,
              ),
            ),
            keyboardType: keyboardType,
            validator: validator,
          ),
        ],
      );
    }

    if (!compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: terms.rate,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: '보증금율(%) *'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) {
              final n = double.tryParse((v ?? '').trim()) ?? 0;
              return (n <= 0 || n > 100) ? '0~100' : null;
            },
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: terms.period,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '보증기간($unit) *',
              hintText: type == '하자이행' ? '예: 1, 2' : '예: 1, 6, 12',
            ),
            keyboardType: TextInputType.number,
            validator: (v) {
              if (_parseGuaranteePeriodValue(v ?? '') > 0) return null;
              return type == '하자이행' ? '기간(년)' : '기간(달)';
            },
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: accent.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.shade200),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            type,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 13,
              color: accent.shade800,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: labeledField(
                  label: '보증금율(%)',
                  controller: terms.rate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  suffixText: '%',
                  validator: (v) {
                    final n = double.tryParse((v ?? '').trim()) ?? 0;
                    return (n <= 0 || n > 100) ? '0~100' : null;
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: labeledField(
                  label: '기간($unit)',
                  controller: terms.period,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  suffixText: unit,
                  validator: (v) {
                    if (_parseGuaranteePeriodValue(v ?? '') > 0) return null;
                    return '필수';
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildConstructionDateField({
    required String label,
    required TextEditingController controller,
    required Future<void> Function() onPick,
    required String? Function(String?) validator,
  }) {
    return FormField<String>(
      validator: (_) => validator(controller.text),
      builder: (state) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Material(
              color:
                  Theme.of(context).inputDecorationTheme.fillColor ??
                  Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  await onPick();
                  if (!mounted) return;
                  state.didChange(controller.text);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: state.hasError
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(
                              context,
                            ).colorScheme.outlineVariant.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 14,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            controller.text.trim().isEmpty
                                ? '선택'
                                : controller.text.trim(),
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: controller.text.trim().isEmpty
                                  ? Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant
                                  : Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (state.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  state.errorText!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 11,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBondForm() {
    return Form(
      key: _bondFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionCard(
            title: '기본 정보',
            child: Column(
              children: [
                TextFormField(
                  controller: _bondCompanyName,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '업체명 *'),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? '업체명을 입력하세요.' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _bondEmail,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '이메일'),
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _bondContractAmount,
                  decoration: const InputDecoration(
                    labelText: '계약금액(부가세 포함) *',
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    const ThousandsFormatter(),
                  ],
                  validator: (v) =>
                      _parseMoney(v ?? '') <= 0 ? '계약금액을 입력하세요.' : null,
                ),
                _buildKoreanAmountHint(_bondContractAmount),
                _buildRecentSitePicker(),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: '보증/기간 정보',
            child: Column(
              children: [
                if (_selectedBondTypes.isNotEmpty)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 10.0;
                      final multi = _selectedBondTypes.length > 1;
                      // 1개여도 복수 선택 때와 같은 카드 비율로 맞춘다.
                      final cardW = constraints.maxWidth * 0.9;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (multi) ...[
                            Text(
                              '좌우로 밀면 ${_selectedBondTypes.skip(1).join(' · ')}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          SizedBox(
                            height: _bondTermsCardListHeight(context),
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              physics: multi
                                  ? null
                                  : const NeverScrollableScrollPhysics(),
                              padding: EdgeInsets.zero,
                              itemCount: _selectedBondTypes.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: gap),
                              itemBuilder: (context, i) {
                                return Align(
                                  alignment: Alignment.topLeft,
                                  child: SizedBox(
                                    width: cardW,
                                    child: _buildBondTypeTermsPanel(
                                      type: _selectedBondTypes[i],
                                      compact: true,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '시공 기간',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildConstructionDateField(
                        label: '시작일 *',
                        controller: _bondContractDate,
                        onPick: () => _pickDate(_bondContractDate),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '시작일' : null,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 6,
                        right: 6,
                        top: 28,
                      ),
                      child: Text(
                        '~',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _buildConstructionDateField(
                        label: '종료일 *',
                        controller: _bondConstructionEndDate,
                        onPick: () => _pickDate(
                          _bondConstructionEndDate,
                          firstDate: DateTime.tryParse(
                            _bondContractDate.text.trim(),
                          ),
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '종료일' : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _bondRequestDeadline,
                  readOnly: true,
                  decoration: const InputDecoration(labelText: '요청기한'),
                  onTap: () => _pickDate(_bondRequestDeadline),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: '첨부 파일',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_bondReusedBizUrls.isNotEmpty)
                      Chip(
                        backgroundColor: Colors.teal.withValues(alpha: 0.12),
                        label: const Text('이전 사업자등록증 재사용'),
                        onDeleted: () =>
                            setState(() => _bondReusedBizUrls = []),
                      ),
                    ..._bondBizFiles.map(
                      (f) => Chip(
                        backgroundColor: Colors.deepOrange.withValues(
                          alpha: 0.08,
                        ),
                        side: BorderSide(
                          color: Colors.deepOrange.withValues(alpha: 0.25),
                        ),
                        label: Text(f.name, overflow: TextOverflow.ellipsis),
                        onDeleted: () => setState(() {
                          _bondBizFiles = _bondBizFiles
                              .where((x) => x.path != f.path)
                              .toList();
                        }),
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final files = await _pickFiles(imageOnly: false);
                    if (files.isEmpty) return;
                    setState(() {
                      _bondBizFiles = [..._bondBizFiles, ...files];
                      _bondReusedBizUrls = [];
                    });
                  },
                  icon: const Icon(Icons.badge_outlined),
                  label: Text(
                    _bondBizFiles.isEmpty && _bondReusedBizUrls.isNotEmpty
                        ? '다른 사업자등록증 첨부'
                        : '사업자등록증 첨부 (${_bondBizFiles.length}) *',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _bondContractFiles
                      .map(
                        (f) => Chip(
                          backgroundColor: Colors.deepOrange.withValues(
                            alpha: 0.08,
                          ),
                          side: BorderSide(
                            color: Colors.deepOrange.withValues(alpha: 0.25),
                          ),
                          label: Text(f.name, overflow: TextOverflow.ellipsis),
                          onDeleted: () => setState(() {
                            _bondContractFiles = _bondContractFiles
                                .where((x) => x.path != f.path)
                                .toList();
                          }),
                        ),
                      )
                      .toList(),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final files = await _pickFiles(imageOnly: false);
                    if (files.isEmpty) return;
                    setState(() {
                      _bondContractFiles = [..._bondContractFiles, ...files];
                    });
                  },
                  icon: const Icon(Icons.description_outlined),
                  label: Text('계약서 첨부 (${_bondContractFiles.length}) *'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({required String title, required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(
            context,
          ).colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _buildTypeChip({
    required String label,
    required bool selected,
    required Color selectedBg,
    required Color selectedFg,
    required VoidCallback onTap,
  }) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: selectedBg,
      side: BorderSide(
        color: selected
            ? selectedFg.withValues(alpha: 0.35)
            : Colors.grey.shade300,
      ),
      labelStyle: TextStyle(
        fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
        color: selected ? selectedFg : Colors.black87,
      ),
      onSelected: (_) => onTap(),
    );
  }
}

class _ReviewSection {
  const _ReviewSection({required this.title, required this.rows});

  final String title;
  final List<(String, String)> rows;
}

class _IssuanceRequestReviewScreen extends StatelessWidget {
  const _IssuanceRequestReviewScreen({
    required this.domain,
    required this.accent,
    required this.sections,
    required this.taxBizFiles,
    required this.bondBizFiles,
    required this.bondContractFiles,
  });

  final IssuanceDomain domain;
  final Color accent;
  final List<_ReviewSection> sections;
  final List<PlatformFile> taxBizFiles;
  final List<PlatformFile> bondBizFiles;
  final List<PlatformFile> bondContractFiles;

  bool _isImagePath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif');
  }

  void _openLocalImagePreview(
    BuildContext context,
    List<String> imagePaths,
    int initialIndex,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _LocalImagePreviewScreen(
          imagePaths: imagePaths,
          initialIndex: initialIndex,
        ),
      ),
    );
  }

  Widget _buildFilePreviewSection(
    BuildContext context, {
    required String title,
    required List<PlatformFile> files,
    required String labelPrefix,
  }) {
    if (files.isEmpty) return const SizedBox.shrink();
    final valid = files
        .where((f) => f.path != null && f.path!.trim().isNotEmpty)
        .toList();
    if (valid.isEmpty) return const SizedBox.shrink();
    final imagePaths = valid
        .map((f) => f.path!)
        .where(_isImagePath)
        .toList(growable: false);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Theme.of(
            context,
          ).colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: valid.asMap().entries.map((entry) {
              final idx = entry.key;
              final f = entry.value;
              final path = f.path!;
              final isImage = _isImagePath(path);
              return Material(
                color: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: !isImage
                      ? null
                      : () {
                          final idx = imagePaths.indexOf(path);
                          _openLocalImagePreview(
                            context,
                            imagePaths,
                            idx < 0 ? 0 : idx,
                          );
                        },
                  child: SizedBox(
                    width: 112,
                    height: 128,
                    child: Column(
                      children: [
                        Expanded(
                          child: isImage
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.file(
                                    File(path),
                                    fit: BoxFit.cover,
                                    // 미리보기 칸 크기로만 풀어 메모리를 아낀다.
                                    cacheWidth: 600,
                                    errorBuilder: (_, _, _) => const Center(
                                      child: Icon(Icons.broken_image_outlined),
                                    ),
                                  ),
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.picture_as_pdf, size: 28),
                                    const SizedBox(height: 6),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      child: Text(
                                        f.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                          child: Text(
                            '$labelPrefix ${idx + 1}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isTax = domain == IssuanceDomain.taxInvoice;
    return Scaffold(
      appBar: AppBar(
        title: const Text('등록 내용 확인'),
        backgroundColor: accent,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 18,
        ),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.22)),
            ),
            child: Row(
              children: [
                Icon(
                  isTax ? Icons.receipt_long_rounded : Icons.gavel_rounded,
                  color: accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '아래 내용을 확인한 뒤 저장하세요.',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: accent,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                for (final section in sections) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          section.title,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final (label, value) in section.rows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 118,
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: scheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    value,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (domain == IssuanceDomain.taxInvoice)
                  _buildFilePreviewSection(
                    context,
                    title: '사업자등록증 미리보기',
                    files: taxBizFiles,
                    labelPrefix: '사업자등록증',
                  ),
                if (domain == IssuanceDomain.performanceBond) ...[
                  _buildFilePreviewSection(
                    context,
                    title: '사업자등록증 미리보기',
                    files: bondBizFiles,
                    labelPrefix: '사업자등록증',
                  ),
                  _buildFilePreviewSection(
                    context,
                    title: '계약서 미리보기',
                    files: bondContractFiles,
                    labelPrefix: '계약서',
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('수정'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('확인 · 저장'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalImagePreviewScreen extends StatefulWidget {
  const _LocalImagePreviewScreen({
    required this.imagePaths,
    required this.initialIndex,
  });

  final List<String> imagePaths;
  final int initialIndex;

  @override
  State<_LocalImagePreviewScreen> createState() =>
      _LocalImagePreviewScreenState();
}

class _LocalImagePreviewScreenState extends State<_LocalImagePreviewScreen> {
  late final PageController _controller;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.imagePaths.length - 1);
    _controller = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.imagePaths.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        titleTextStyle: Theme.of(
          context,
        ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
        title: const Text('이미지 미리보기'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Text(
                '${_currentIndex + 1}/$total',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: total,
        onPageChanged: (idx) => setState(() => _currentIndex = idx),
        itemBuilder: (_, i) {
          return InteractiveViewer(
            minScale: 0.6,
            maxScale: 5,
            child: Center(
              child: Image.file(
                File(widget.imagePaths[i]),
                fit: BoxFit.contain,
                // 확대해 볼 만큼만 — 원본(12MP) 통째 디코드는 장당 약 48MB.
                cacheWidth: 2000,
                errorBuilder: (_, _, _) => const Text(
                  '이미지를 불러올 수 없습니다.',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 발급요청 작성 화면에서 계약서 탭을 눌렀다는 신호 (계약서 작성 화면을 열어 달라).
class IssuanceOpenContract {
  const IssuanceOpenContract();
}

class IssuanceCreateResult {
  const IssuanceCreateResult({
    required this.domain,
    required this.masterId,
    this.issueId,
    required this.displayName,
  });

  final IssuanceDomain domain;
  final String masterId;
  final String? issueId;
  final String displayName;
}

class _BondTypeTerms {
  _BondTypeTerms({required String rate, required String period})
    : rate = TextEditingController(text: rate),
      period = TextEditingController(text: period);

  final TextEditingController rate;
  final TextEditingController period;

  void dispose() {
    rate.dispose();
    period.dispose();
  }
}
