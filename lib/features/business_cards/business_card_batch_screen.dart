import 'dart:async';
import 'dart:io';

import 'package:coad_customer_calls/core/utils/business_card_image.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/data/business_card_ocr.dart';
import 'package:coad_customer_calls/data/business_card_repository.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_edit_screen.dart';
import 'package:coad_customer_calls/models/business_card.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// 한 번에 고를 수 있는 명함 사진 수. 인식 서버·업로드가 한 장씩 오래 걸려 너무 많으면 지친다.
const int kBusinessCardBatchMax = 50;

/// 앨범(모바일)·파일(데스크톱)에서 명함 사진을 여러 장 고른다. 취소하면 빈 목록.
Future<List<String>> pickBusinessCardImages() async {
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    final picked = await ImagePicker().pickMultiImage(
      limit: kBusinessCardBatchMax,
    );
    return picked.map((x) => x.path).toList();
  }
  final result = await FilePicker.pickFiles(
    type: FileType.image,
    allowMultiple: true,
  );
  return [
    for (final f in result?.files ?? const <PlatformFile>[])
      if (f.path != null) f.path!,
  ];
}

enum _Status { waiting, reading, ready, failed, saving, saved }

class _BatchItem {
  _BatchItem(this.sourcePath);

  final String sourcePath;
  String? imagePath;
  BusinessCardResult? result;
  _Status status = _Status.waiting;
  String error = '';
  List<BusinessCardDuplicate> dupes = const [];
  bool selected = false;

  BusinessCard? get draft =>
      result == null ? null : businessCardDraftFromResult(result!);

  /// 이름·회사 중 하나는 있어야 저장할 수 있다(저장소 규칙과 같음).
  bool get hasIdentity {
    final d = draft;
    return d != null &&
        (d.name.trim().isNotEmpty || d.company.trim().isNotEmpty);
  }

  bool get canSave => status == _Status.ready && hasIdentity;
}

/// 여러 장의 명함 사진을 한꺼번에 인식하고, 확인한 것만 골라 한 번에 저장한다.
///
/// - 사진마다 인식(동시에 [_concurrency]장) → 같은 연락처가 있으면 "중복" 표시 후 기본 선택 해제.
/// - 한 장을 눌러 고쳐 저장하려면 기존 명함 등록 화면을 그대로 연다(그 화면이 저장).
class BusinessCardBatchScreen extends ConsumerStatefulWidget {
  const BusinessCardBatchScreen({super.key, required this.imagePaths});

  final List<String> imagePaths;

  @override
  ConsumerState<BusinessCardBatchScreen> createState() =>
      _BusinessCardBatchScreenState();
}

class _BusinessCardBatchScreenState
    extends ConsumerState<BusinessCardBatchScreen> {
  static const int _concurrency = 3;

  late final List<_BatchItem> _items = [
    for (final p in widget.imagePaths.take(kBusinessCardBatchMax))
      _BatchItem(p),
  ];
  BusinessCardVisibility _visibility = BusinessCardVisibility.team;
  bool _saving = false;
  bool _disposed = false;

  /// 하나라도 저장했으면 목록을 새로 고치게 true 로 돌려준다.
  bool _savedAny = false;

  @override
  void initState() {
    super.initState();
    unawaited(_recognizeAll(_items));
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _recognizeAll(List<_BatchItem> targets) async {
    var next = 0;
    Future<void> worker() async {
      while (!_disposed && next < targets.length) {
        final item = targets[next++];
        await _recognize(item);
      }
    }

    await Future.wait([for (var i = 0; i < _concurrency; i++) worker()]);
  }

  Future<void> _recognize(_BatchItem item) async {
    if (_disposed) return;
    setState(() {
      item.status = _Status.reading;
      item.error = '';
    });
    try {
      final prepared = await prepareBusinessCardImage(
        item.imagePath ?? item.sourcePath,
      );
      item.imagePath = prepared.path;
      final result = await ref
          .read(aiExtractorServiceProvider)
          .extractBusinessCard(prepared.bytes, filePath: prepared.path);
      item.result = result;

      var dupes = const <BusinessCardDuplicate>[];
      final user = ref.read(authControllerProvider);
      if (user != null && item.hasIdentity) {
        try {
          dupes = await ref
              .read(businessCardRepositoryProvider)
              .findDuplicates(user: user, card: item.draft!);
        } catch (_) {}
      }
      if (_disposed) return;
      setState(() {
        item.dupes = dupes;
        item.status = _Status.ready;
        item.selected = item.hasIdentity && dupes.isEmpty;
      });
    } catch (e) {
      if (_disposed) return;
      setState(() {
        item.status = _Status.failed;
        item.error = koreanErrorMessage(e);
      });
    }
  }

  Future<void> _openEdit(_BatchItem item) async {
    if (item.result == null || item.status == _Status.saved) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => BusinessCardEditScreen(
          initialResult: item.result,
          initialImagePath: item.imagePath,
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        item.status = _Status.saved;
        item.selected = false;
        _savedAny = true;
      });
    }
  }

  Future<void> _saveSelected() async {
    final targets = _items.where((i) => i.selected && i.canSave).toList();
    if (targets.isEmpty || _saving) return;
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    final repo = ref.read(businessCardRepositoryProvider);
    final uploader = ref.read(b2UploadRepositoryProvider);

    setState(() => _saving = true);
    var ok = 0;
    var fail = 0;
    for (final item in targets) {
      if (!mounted) return;
      setState(() => item.status = _Status.saving);
      try {
        var imageUrl = '';
        if (item.imagePath != null) {
          imageUrl = await uploader.uploadBusinessCardFile(
            filePath: item.imagePath!,
            userId: user.id,
          );
        }
        final draft = item.draft!.copyWith(
          imageUrl: imageUrl,
          visibility: _visibility,
        );
        final created = await repo.create(user: user, draft: draft);
        final memo = item.result!.memoWithWebsite.trim();
        if (memo.isNotEmpty) {
          try {
            await repo.addComment(user: user, cardId: created.id, body: memo);
          } catch (_) {}
        }
        ok++;
        _savedAny = true;
        if (!mounted) return;
        setState(() {
          item.status = _Status.saved;
          item.selected = false;
        });
      } catch (e) {
        fail++;
        if (!mounted) return;
        setState(() {
          item.status = _Status.ready;
          item.error = '저장 실패: ${koreanErrorMessage(e)}';
        });
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          fail == 0 ? '명함 $ok장을 저장했습니다.' : '$ok장 저장, $fail장 실패했습니다.',
        ),
      ),
    );
    final remaining = _items.any((i) => i.status != _Status.saved);
    if (!remaining) Navigator.of(context).pop(true);
  }

  Future<bool> _confirmLeave() async {
    final busy = _items.any(
      (i) => i.status == _Status.reading || i.status == _Status.waiting,
    );
    final unsaved = _items.any((i) => i.canSave);
    if (!busy && !unsaved) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('나가기'),
        content: const Text('저장하지 않은 명함은 사라집니다. 나갈까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('계속 작업'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('나가기'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = _items.length;
    final done = _items
        .where(
          (i) => i.status != _Status.waiting && i.status != _Status.reading,
        )
        .length;
    final selectedCount = _items.where((i) => i.selected && i.canSave).length;
    final savedCount = _items.where((i) => i.status == _Status.saved).length;
    final selectable = _items.where((i) => i.canSave).toList();
    final allSelected =
        selectable.isNotEmpty && selectable.every((i) => i.selected);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving) return;
        if (await _confirmLeave() && context.mounted) {
          Navigator.of(context).pop(_savedAny);
        }
      },
      child: Scaffold(
        backgroundColor: scheme.surface,
        appBar: AppBar(
          title: const Text(
            '명함 일괄 등록',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          centerTitle: true,
          backgroundColor: scheme.primary,
          foregroundColor: Colors.white,
          titleTextStyle: Theme.of(
            context,
          ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
          iconTheme: const IconThemeData(color: Colors.white),
          actions: [
            if (selectable.isNotEmpty)
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        for (final i in selectable) {
                          i.selected = !allSelected;
                        }
                      }),
                child: Text(
                  allSelected ? '선택 해제' : '전체 선택',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
        body: Column(
          children: [
            if (done < total) LinearProgressIndicator(value: done / total),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      done < total
                          ? '인식 중 $done / $total'
                          : '인식 완료 $total장'
                                '${savedCount > 0 ? ' · 저장 $savedCount장' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    '눌러서 고쳐 저장',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) => _row(_items[i], scheme),
              ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<BusinessCardVisibility>(
                  segments: const [
                    ButtonSegment(
                      value: BusinessCardVisibility.team,
                      label: Text('팀 공유'),
                      icon: Icon(Icons.groups_outlined, size: 16),
                    ),
                    ButtonSegment(
                      value: BusinessCardVisibility.private,
                      label: Text('나만 보기'),
                      icon: Icon(Icons.lock_outline_rounded, size: 16),
                    ),
                  ],
                  selected: {_visibility},
                  showSelectedIcon: false,
                  onSelectionChanged: _saving
                      ? null
                      : (s) => setState(() => _visibility = s.first),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _saving || selectedCount == 0
                      ? null
                      : _saveSelected,
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: Text(_saving ? '저장 중…' : '선택한 $selectedCount장 저장'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(_BatchItem item, ColorScheme scheme) {
    final d = item.draft;
    final title = d == null
        ? ''
        : [d.name, d.company].where((e) => e.trim().isNotEmpty).join(' · ');
    final sub = d == null
        ? ''
        : [
            d.title,
            d.mobilePhone.isNotEmpty ? d.mobilePhone : d.officePhone,
          ].where((e) => e.trim().isNotEmpty).join(' · ');

    Widget trailing;
    switch (item.status) {
      case _Status.waiting:
      case _Status.reading:
      case _Status.saving:
        trailing = const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      case _Status.saved:
        trailing = Icon(Icons.check_circle_rounded, color: scheme.primary);
      case _Status.failed:
        trailing = IconButton(
          tooltip: '다시 인식',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: _saving ? null : () => unawaited(_recognize(item)),
        );
      case _Status.ready:
        trailing = Checkbox(
          value: item.selected && item.canSave,
          onChanged: !item.canSave || _saving
              ? null
              : (v) => setState(() => item.selected = v ?? false),
        );
    }

    final notes = <(String, Color)>[
      if (item.status == _Status.waiting) ('대기 중', scheme.onSurfaceVariant),
      if (item.status == _Status.reading) ('인식 중…', scheme.onSurfaceVariant),
      if (item.status == _Status.saving) ('저장 중…', scheme.onSurfaceVariant),
      if (item.status == _Status.saved) ('저장됨', scheme.primary),
      if (item.status == _Status.failed) ('인식 실패: ${item.error}', scheme.error),
      if (item.status == _Status.ready && !item.hasIdentity)
        ('이름·회사를 못 읽었습니다. 눌러서 입력', scheme.error),
      if (item.dupes.isNotEmpty && item.status == _Status.ready)
        (
          '중복 의심: ${item.dupes.map((x) => x.label).take(2).join(', ')}',
          scheme.tertiary,
        ),
      if (item.error.isNotEmpty && item.status == _Status.ready)
        (item.error, scheme.error),
    ];

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        onTap: item.status == _Status.ready && !_saving
            ? () => _openEdit(item)
            : null,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 84,
                  height: 52,
                  child: Image.file(
                    File(item.imagePath ?? item.sourcePath),
                    fit: BoxFit.cover,
                    cacheWidth: 240,
                    filterQuality: FilterQuality.low,
                    errorBuilder: (_, _, _) =>
                        Icon(Icons.badge_outlined, color: scheme.outline),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title.isNotEmpty)
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    if (sub.isNotEmpty)
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    for (final (text, color) in notes)
                      Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: color),
                      ),
                  ],
                ),
              ),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}
