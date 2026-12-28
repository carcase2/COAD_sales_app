import 'dart:async';
import 'dart:io';

import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/widgets/app_async_states.dart';
import 'package:coad_customer_calls/core/widgets/cached_app_image.dart';
import 'package:coad_customer_calls/core/widgets/search_highlight_text.dart';
import 'package:coad_customer_calls/data/business_license_repository.dart';
import 'package:coad_customer_calls/features/business_licenses/business_license_detail_screen.dart';
import 'package:coad_customer_calls/features/business_licenses/nts_status_badge.dart';
import 'package:coad_customer_calls/features/business_licenses/business_license_register.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// 명함 수첩의 '사업자등록증' 탭. 등록하면 Claude 가 읽어 상호·번호·대표자·주소를 저장한다.
class BusinessLicenseListScreen extends ConsumerStatefulWidget {
  const BusinessLicenseListScreen({super.key});

  @override
  ConsumerState<BusinessLicenseListScreen> createState() =>
      _BusinessLicenseListScreenState();
}

class _BusinessLicenseListScreenState
    extends ConsumerState<BusinessLicenseListScreen> {
  final _queryCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  Timer? _debounce;

  BusinessLicenseListFilter _filter = BusinessLicenseListFilter.all;
  List<BusinessLicense> _items = const [];
  Map<BusinessLicenseListFilter, int> _counts = const {};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _registering = false;
  Object? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_reload());
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scrollCtrl.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _loadingMore || !_hasMore) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 240) {
      unawaited(_loadMore());
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _reload() async {
    final user = ref.read(authControllerProvider);
    if (user == null || !canAccessBusinessLicenses(user)) {
      setState(() {
        _loading = false;
        _error = '사업자등록증 보관함 권한이 없습니다.';
      });
      return;
    }
    final seq = ++_seq;
    final query = _queryCtrl.text.trim();
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    final repo = ref.read(businessLicenseRepositoryProvider);
    unawaited(
      repo.countByFilter(user: user, query: query).then((c) {
        if (mounted && seq == _seq) setState(() => _counts = c);
      }, onError: (_) {}),
    );
    try {
      final r = await repo.list(user: user, query: query, filter: _filter);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = r.items;
        _hasMore = r.hasMore;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    final seq = _seq;
    setState(() => _loadingMore = true);
    try {
      final r = await ref
          .read(businessLicenseRepositoryProvider)
          .list(
            user: user,
            query: _queryCtrl.text.trim(),
            filter: _filter,
            offset: _items.length,
          );
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = [..._items, ...r.items];
        _hasMore = r.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted && seq == _seq) setState(() => _loadingMore = false);
    }
  }

  /// 사진·PDF 를 고르면 바로 읽어서 저장한다
  Future<void> _register() async {
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    HapticFeedback.selectionClick();
    final source = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('사진 찍기'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('앨범에서 고르기'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('파일(PDF·사진) 고르기'),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
            ListTile(
              leading: const Icon(Icons.dialpad_rounded),
              title: const Text('사업자번호로 등록'),
              subtitle: const Text('파일 없이 번호만 넣어도 휴·폐업을 조회합니다'),
              onTap: () => Navigator.pop(ctx, 'bizno'),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    if (source == 'bizno') {
      await _registerByBizNo();
      return;
    }
    String? path;
    try {
      if (source == 'file') {
        final r = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
        );
        path = r?.files.single.path;
      } else {
        // 인식(5MB 상한)에 맞게 긴 변 2000px 로 줄인다
        final x = await ImagePicker().pickImage(
          source: source == 'camera' ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 2000,
          maxHeight: 2000,
          imageQuality: 85,
        );
        path = x?.path;
      }
    } catch (e) {
      _snack('파일을 고르지 못했습니다: ${koreanErrorMessage(e)}');
      return;
    }
    if (path == null || !mounted) return;
    final file = File(path);
    if (await file.length() > 20 * 1024 * 1024) {
      _snack('파일은 20MB 이하만 올릴 수 있습니다.');
      return;
    }
    setState(() => _registering = true);
    _snack('사업자등록증을 읽는 중…');
    try {
      final r = await registerBusinessLicense(
        ref,
        user: user,
        file: file,
        contentType: licenseContentTypeOf(path),
        source: 'manual',
      );
      if (!mounted) return;
      _snack(
        r.created
            ? '저장했습니다: ${r.license.displayName}'
            : '이미 있는 사업자등록증입니다: ${r.license.displayName}',
      );
      unawaited(_reload());
      await _openDetail(r.license);
    } catch (e) {
      _snack(koreanErrorMessage(e).replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  /// 사업자번호(필수)·상호·대표자를 넣어 파일 없이 저장한다
  Future<void> _registerByBizNo() async {
    final user = ref.read(authControllerProvider);
    if (user == null || !mounted) return;
    final input = await showDialog<_BizNoInput>(
      context: context,
      builder: (_) => const _BizNoDialog(),
    );
    if (input == null || !mounted) return;
    setState(() => _registering = true);
    try {
      final r = await registerBusinessLicenseByBizNo(
        ref,
        user: user,
        bizNo: input.bizNo,
        companyName: input.companyName,
        representative: input.representative,
      );
      if (!mounted) return;
      _snack(
        r.created
            ? '저장했습니다. 국세청 상태를 조회합니다: ${r.license.bizNoText}'
            : '이미 있는 사업자등록증입니다: ${r.license.displayName}',
      );
      unawaited(_reload());
      await _openDetail(r.license);
    } catch (e) {
      _snack(koreanErrorMessage(e).replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  Future<void> _openDetail(BusinessLicense l) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BusinessLicenseDetailScreen(initial: l),
      ),
    );
    if (changed == true && mounted) unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final user = ref.watch(authControllerProvider);
    return Scaffold(
      backgroundColor: scheme.surface,
      floatingActionButton: user != null && canAccessBusinessLicenses(user)
          ? FloatingActionButton.extended(
              heroTag: 'business_license_fab',
              onPressed: _registering ? null : _register,
              icon: _registering
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.document_scanner_outlined),
              label: Text(_registering ? '읽는 중…' : '사업자등록증 등록'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: SearchBar(
              controller: _queryCtrl,
              hintText: '상호 · 사업자번호 · 대표자 · 주소 · 메모 · 등록자',
              leading: const Icon(Icons.search_rounded, size: 20),
              trailing: _queryCtrl.text.isEmpty
                  ? null
                  : [
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _queryCtrl.clear();
                          setState(() {});
                          unawaited(_reload());
                        },
                      ),
                    ],
              onChanged: (_) {
                setState(() {});
                _debounce?.cancel();
                _debounce = Timer(
                  const Duration(milliseconds: 280),
                  () => unawaited(_reload()),
                );
              },
              onSubmitted: (_) => unawaited(_reload()),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 10),
              ),
              elevation: const WidgetStatePropertyAll(0),
              backgroundColor: WidgetStatePropertyAll(
                scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              children: [
                _chip('전체', BusinessLicenseListFilter.all),
                const SizedBox(width: 8),
                _chip('내가 등록', BusinessLicenseListFilter.mine),
                const SizedBox(width: 8),
                _chip('휴·폐업', BusinessLicenseListFilter.inactive),
              ],
            ),
          ),
          Expanded(child: _body(scheme)),
        ],
      ),
    );
  }

  Widget _chip(String label, BusinessLicenseListFilter f) {
    final count = _counts[f];
    return FilterChip(
      label: Text(count == null ? label : '$label $count'),
      selected: _filter == f,
      onSelected: (_) {
        HapticFeedback.selectionClick();
        setState(() => _filter = f);
        unawaited(_reload());
      },
      labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _body(ColorScheme scheme) {
    if (_loading) return const AppLoading(message: '사업자등록증을 불러오는 중…');
    if (_error != null) {
      return AppErrorState(
        message: koreanErrorMessage(_error!),
        onRetry: () => unawaited(_reload()),
      );
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 60),
            AppEmpty(
              icon: Icons.badge_outlined,
              message: _queryCtrl.text.trim().isEmpty
                  ? '등록된 사업자등록증이 없습니다.'
                  : '검색 결과가 없습니다.',
              detail:
                  '아래 버튼으로 사진·PDF를 올리면 자동으로 읽어 저장합니다.\n'
                  '계약서 작성 요청에 첨부한 사업자등록증도 여기에 쌓입니다.',
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.separated(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
        itemCount: _items.length + (_loadingMore ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          if (i >= _items.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final l = _items[i];
          return Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              onTap: () => unawaited(_openDetail(l)),
              leading: BusinessLicenseThumb(license: l, size: 48),
              title: Row(
                children: [
                  Flexible(
                    child: SearchHighlightText(
                      text: l.displayName,
                      query: _queryCtrl.text,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (l.ntsStatus != null) ...[
                    const SizedBox(width: 6),
                    NtsStatusBadge(license: l, dense: true),
                  ],
                ],
              ),
              subtitle: SearchHighlightText(
                query: _queryCtrl.text,
                text: [
                  if (l.bizNo.isNotEmpty) l.bizNoText,
                  if (l.representative.isNotEmpty) '대표 ${l.representative}',
                  if (l.address.isNotEmpty) l.address,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: l.isPrivate
                  ? Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    )
                  : null,
            ),
          );
        },
      ),
    );
  }
}

String licenseContentTypeOf(String path) {
  final ext = path.split('.').last.toLowerCase();
  return switch (ext) {
    'pdf' => 'application/pdf',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };
}

class BusinessLicenseThumb extends StatelessWidget {
  const BusinessLicenseThumb({
    super.key,
    required this.license,
    this.size = 48,
  });

  final BusinessLicense license;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (license.imageUrl.isNotEmpty && !license.isPdf) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.18),
        child: CachedAppImage(
          url: license.imageUrl,
          width: size,
          height: size,
          memCacheWidth: (size * 3).round(),
          memCacheHeight: (size * 3).round(),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(size * 0.18),
      ),
      child: Icon(
        license.isPdf ? Icons.picture_as_pdf_outlined : Icons.badge_outlined,
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

class _BizNoInput {
  const _BizNoInput(this.bizNo, this.companyName, this.representative);
  final String bizNo;
  final String companyName;
  final String representative;
}

/// 사업자번호로 등록: 번호는 필수, 상호·대표자는 아는 만큼
class _BizNoDialog extends StatefulWidget {
  const _BizNoDialog();

  @override
  State<_BizNoDialog> createState() => _BizNoDialogState();
}

class _BizNoDialogState extends State<_BizNoDialog> {
  final _bizNo = TextEditingController();
  final _company = TextEditingController();
  final _rep = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _bizNo.dispose();
    _company.dispose();
    _rep.dispose();
    super.dispose();
  }

  void _submit() {
    final d = licenseBizNoDigits(_bizNo.text);
    if (d.length != 10) {
      setState(() => _error = '사업자번호 10자리를 넣어 주세요.');
      return;
    }
    if (!isValidLicenseBizNo(d)) {
      setState(() => _error = '사업자번호가 올바르지 않습니다. 다시 확인해 주세요.');
      return;
    }
    Navigator.pop(context, _BizNoInput(d, _company.text, _rep.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('사업자번호로 등록'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _bizNo,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9-]')),
                LengthLimitingTextInputFormatter(12),
              ],
              decoration: InputDecoration(
                labelText: '사업자번호 *',
                hintText: '123-45-67890',
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _company,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: '상호 (선택)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _rep,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: '대표자 (선택)'),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            Text(
              '저장하면 국세청에서 영업중·휴업·폐업을 바로 조회합니다. 사업자등록증 사진은 나중에 계약서 요청 때 따로 첨부할 수 있습니다.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: const Text('저장')),
      ],
    );
  }
}
