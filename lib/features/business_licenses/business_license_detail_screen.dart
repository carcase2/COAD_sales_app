import 'dart:async';

import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/widgets/cached_app_image.dart';
import 'package:coad_customer_calls/data/business_license_repository.dart';
import 'package:coad_customer_calls/features/business_cards/business_card_widgets.dart';
import 'package:coad_customer_calls/features/business_licenses/nts_status_badge.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

/// 사업자등록증 상세. 사진을 크게 보고, 작성자·관리자는 읽은 값을 고치거나 지운다.
/// 바뀌었으면 true 를 pop 한다.
class BusinessLicenseDetailScreen extends ConsumerStatefulWidget {
  const BusinessLicenseDetailScreen({super.key, required this.initial});

  final BusinessLicense initial;

  @override
  ConsumerState<BusinessLicenseDetailScreen> createState() =>
      _BusinessLicenseDetailScreenState();
}

class _BusinessLicenseDetailScreenState
    extends ConsumerState<BusinessLicenseDetailScreen> {
  late BusinessLicense _l = widget.initial;
  late final _company = TextEditingController(text: _l.companyName);
  late final _bizNo = TextEditingController(text: _l.bizNoText);
  late final _rep = TextEditingController(text: _l.representative);
  late final _address = TextEditingController(text: _l.address);
  late final _memo = TextEditingController(text: _l.memo);
  late bool _private = _l.isPrivate;
  bool _editing = false;
  bool _saving = false;
  bool _changed = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // 막 등록했거나 번호를 바꿔 아직 국세청 결과가 없으면 바로 조회
    if (_l.ntsCheckedAt == null && licenseBizNoDigits(_l.bizNo).length == 10) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_recheck(silent: true));
      });
    }
  }

  Future<void> _recheck({bool silent = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final l = await ref
          .read(businessLicenseRepositoryProvider)
          .recheckNts(_l);
      if (!mounted) return;
      setState(() {
        _l = l;
        _changed = true;
      });
      if (!silent) _snack('국세청 조회: ${ntsStatusText(l)}');
    } catch (e) {
      if (!silent) _snack(koreanErrorMessage(e));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    for (final c in [_company, _bizNo, _rep, _address, _memo]) {
      c.dispose();
    }
    super.dispose();
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _save() async {
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    final digits = licenseBizNoDigits(_bizNo.text);
    if (digits.isNotEmpty && digits.length != 10) {
      _snack('사업자등록번호는 숫자 10자리입니다.');
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await ref
          .read(businessLicenseRepositoryProvider)
          .update(
            user: user,
            license: _l.copyWith(
              companyName: _company.text,
              bizNo: digits,
              representative: _rep.text,
              address: _address.text,
              memo: _memo.text,
              isPrivate: _private,
            ),
          );
      if (!mounted) return;
      final bizChanged = saved.bizNo != _l.bizNo;
      setState(() {
        _l = saved;
        _editing = false;
        _changed = true;
      });
      _snack('저장했습니다.');
      if (bizChanged && saved.bizNo.length == 10) {
        unawaited(_recheck(silent: true));
      }
    } catch (e) {
      final msg = koreanErrorMessage(e);
      _snack(
        msg.contains('23505') || msg.contains('duplicate')
            ? '같은 사업자등록번호가 이미 있습니다.'
            : msg,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final user = ref.read(authControllerProvider);
    if (user == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('사업자등록증을 지울까요?'),
        content: Text(_l.displayName),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('아니요'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(businessLicenseRepositoryProvider)
          .softDelete(user: user, license: _l);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _snack(koreanErrorMessage(e));
    }
  }

  Future<void> _openFile() async {
    if (_l.isPdf) {
      await launchUrl(
        Uri.parse(_l.imageUrl),
        mode: LaunchMode.externalApplication,
      );
    } else {
      await openBusinessCardImageViewer(
        context,
        url: _l.imageUrl,
        title: _l.displayName,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final user = ref.watch(authControllerProvider);
    final canEdit = canEditBusinessLicense(user, _l);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _l.displayName,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          actions: [
            if (canEdit && !_editing)
              IconButton(
                tooltip: '고치기',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => setState(() => _editing = true),
              ),
            if (canEdit && !_editing)
              IconButton(
                tooltip: '지우기',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: _delete,
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (_l.imageUrl.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                child: InkWell(
                  onTap: () => unawaited(_openFile()),
                  child: _l.isPdf
                      ? Container(
                          height: 120,
                          color: scheme.secondaryContainer,
                          alignment: Alignment.center,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.picture_as_pdf_outlined,
                                size: 40,
                                color: scheme.onSecondaryContainer,
                              ),
                              const SizedBox(height: 6),
                              const Text('PDF 열기'),
                            ],
                          ),
                        )
                      : AspectRatio(
                          aspectRatio: 3 / 4,
                          child: CachedAppImage(
                            url: _l.imageUrl,
                            fit: BoxFit.contain,
                          ),
                        ),
                ),
              ),
            const SizedBox(height: 16),
            if (_editing) ..._form() else ..._view(scheme),
          ],
        ),
      ),
    );
  }

  List<Widget> _view(ColorScheme scheme) {
    final df = DateFormat('yyyy.MM.dd HH:mm');
    Widget row(String label, String value, {bool copy = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '-' : value,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (copy && value.isNotEmpty)
            InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: value));
                _snack('복사했습니다: $value');
              },
              child: const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Icons.copy_rounded, size: 18),
              ),
            ),
        ],
      ),
    );
    return [
      _ntsCard(scheme, df),
      const SizedBox(height: 8),
      row('상호', _l.companyName, copy: true),
      row('사업자번호', _l.bizNoText, copy: true),
      row('대표자', _l.representative),
      row('주소', _l.address, copy: true),
      row('메모', _l.memo),
      row('공개 범위', _l.isPrivate ? '나만 보기' : '팀 공유'),
      row(
        '등록',
        [
          _l.createdByName,
          if (_l.createdAt != null) df.format(_l.createdAt!),
          if (_l.source == 'contract') '계약서 요청에서',
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
    ];
  }

  /// 국세청 상태: 배지 · 과세유형 · 조회 시각 · [다시 조회]
  Widget _ntsCard(ColorScheme scheme, DateFormat df) {
    final s = _l.ntsStatus;
    final hasBizNo = licenseBizNoDigits(_l.bizNo).length == 10;
    final color = s == null ? scheme.outline : ntsStatusColor(s);
    final detail = [
      if (_l.ntsTaxType.isNotEmpty) _l.ntsTaxType,
      if (_l.ntsCheckedAt != null) '${df.format(_l.ntsCheckedAt!)} 조회',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '국세청 상태',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(width: 8),
                    if (s != null)
                      NtsStatusBadge(license: _l)
                    else
                      Text(
                        _checking
                            ? '조회 중…'
                            : hasBizNo
                            ? '조회 전'
                            : '사업자번호 없음',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                  ],
                ),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (hasBizNo)
            TextButton.icon(
              onPressed: _checking ? null : () => unawaited(_recheck()),
              icon: _checking
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('다시 조회'),
            ),
        ],
      ),
    );
  }

  List<Widget> _form() {
    Widget field(
      TextEditingController c,
      String label, {
      TextInputType? type,
      int maxLines = 1,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        keyboardType: type,
        maxLines: maxLines,
        minLines: 1,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
    return [
      field(_company, '상호'),
      field(_bizNo, '사업자등록번호', type: TextInputType.number),
      field(_rep, '대표자'),
      field(_address, '주소', maxLines: 3),
      field(_memo, '메모', maxLines: 4),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('나만 보기'),
        subtitle: const Text('끄면 팀 전체가 봅니다'),
        value: _private,
        onChanged: (v) => setState(() => _private = v),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _saving
                  ? null
                  : () => setState(() {
                      _editing = false;
                      _company.text = _l.companyName;
                      _bizNo.text = _l.bizNoText;
                      _rep.text = _l.representative;
                      _address.text = _l.address;
                      _memo.text = _l.memo;
                      _private = _l.isPrivate;
                    }),
              child: const Text('취소'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '저장 중…' : '저장'),
            ),
          ),
        ],
      ),
    ];
  }
}
