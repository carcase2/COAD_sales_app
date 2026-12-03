import 'dart:async';

import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/data/business_license_repository.dart';
import 'package:coad_customer_calls/features/business_licenses/business_license_list_screen.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 사업자등록증 보관함에서 하나를 찾아 고른다 (상호·사업자번호·대표자·주소 검색).
Future<BusinessLicense?> showBusinessLicensePicker(
  BuildContext context, {
  String initialQuery = '',
}) {
  return showModalBottomSheet<BusinessLicense>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _BusinessLicensePicker(initialQuery: initialQuery),
  );
}

class _BusinessLicensePicker extends ConsumerStatefulWidget {
  const _BusinessLicensePicker({required this.initialQuery});
  final String initialQuery;

  @override
  ConsumerState<_BusinessLicensePicker> createState() =>
      _BusinessLicensePickerState();
}

class _BusinessLicensePickerState
    extends ConsumerState<_BusinessLicensePicker> {
  late final _q = TextEditingController(text: widget.initialQuery);
  Timer? _debounce;
  List<BusinessLicense> _items = const [];
  bool _loading = true;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(businessLicenseRepositoryProvider)
          .list(user: user, query: _q.text.trim());
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = r.items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = koreanErrorMessage(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              '사업자등록증 보관함에서 찾기',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              controller: _q,
              autofocus: widget.initialQuery.isEmpty,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: '상호 · 사업자번호 · 대표자 · 주소',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(
                  const Duration(milliseconds: 280),
                  () => unawaited(_load()),
                );
              },
              onSubmitted: (_) => unawaited(_load()),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(child: Text(_error!))
                : _items.isEmpty
                ? Center(
                    child: Text(
                      _q.text.trim().isEmpty
                          ? '보관함에 사업자등록증이 없습니다.'
                          : '찾는 사업자등록증이 없습니다.\n사진을 올리면 자동으로 읽어 보관함에도 저장합니다.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, i) {
                      final l = _items[i];
                      return Card(
                        margin: EdgeInsets.zero,
                        child: ListTile(
                          leading: BusinessLicenseThumb(license: l, size: 44),
                          title: Text(
                            l.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(
                            [
                              if (l.bizNo.isNotEmpty) l.bizNoText,
                              if (l.representative.isNotEmpty)
                                '대표 ${l.representative}',
                              if (l.address.isNotEmpty) l.address,
                            ].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: l.imageUrl.isEmpty
                              ? Tooltip(
                                  message: '사진 없음',
                                  child: Icon(
                                    Icons.no_photography_outlined,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                )
                              : null,
                          onTap: () => Navigator.pop(context, l),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
