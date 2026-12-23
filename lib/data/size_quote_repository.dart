import 'dart:math';
import 'dart:typed_data';

import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_document.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_paper.dart';
import 'package:coad_customer_calls/features/unit_price/size_quote_spec_note.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const kSizeQuotesBucket = 'standard-unit-price-quotes';
const kSizeQuotePromoBucket = 'standard-unit-price-promo';

bool sizeQuoteRelationMissing(Object e) {
  final s = e.toString().toLowerCase();
  return (s.contains('standard_unit_price_quotes') ||
          s.contains('standard_unit_price_promo')) &&
      (s.contains('does not exist') ||
          s.contains('could not find the table') ||
          s.contains('schema cache') ||
          s.contains('pgrst205') ||
          s.contains('42p01'));
}

/// 지운 견적서 표시(deleted_at) 마이그레이션 전이면 true. 그때는 예전처럼 진짜로 지운다.
bool sizeQuoteDeletedAtMissing(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('deleted_at') &&
      (s.contains('42703') ||
          s.contains('does not exist') ||
          s.contains('could not find') ||
          s.contains('schema cache'));
}

/// 다른 사람이 같은 순간 같은 견적번호로 저장했을 때(quote_no unique).
bool sizeQuoteNoTaken(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('23505') && s.contains('quote_no');
}

class SizeQuoteRepository {
  SizeQuoteRepository({SupabaseClient? client, SharedPreferences? prefs})
    : _client = client ?? Supabase.instance.client,
      _prefs = prefs;

  final SupabaseClient _client;
  final SharedPreferences? _prefs;
  SizeQuoteStore? _storeCache;

  Future<SizeQuoteStore> _store() async {
    final cached = _storeCache;
    if (cached != null) return cached;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    return _storeCache = SizeQuoteStore(prefs);
  }

  StorageFileApi get _pdfStorage => _client.storage.from(kSizeQuotesBucket);
  StorageFileApi get _promoStorage =>
      _client.storage.from(kSizeQuotePromoBucket);

  Map<String, dynamic> _rowOf(SizeQuoteDocument doc) {
    final search = [
      doc.customerName,
      doc.phone,
      doc.email,
      doc.site,
      doc.address,
      doc.workName,
      doc.quoteNo,
      doc.note,
      doc.ymd,
      doc.modelName,
      doc.categoryName,
      doc.sizeLabel,
      doc.createdBy ?? '',
      ...doc.lines.map((e) => '${e.name} ${e.spec} ${e.unit}'),
    ].join(' ');
    return {
      'id': doc.id,
      'quote_no': doc.quoteNo,
      'ymd': doc.ymd.trim().isEmpty ? null : doc.ymd.trim(),
      'customer_name': doc.customerName,
      'phone': doc.phone,
      'email': doc.email,
      'site': doc.site,
      'address': doc.address,
      'work_name': doc.workName,
      'category_id': (doc.categoryId ?? '').trim().isEmpty
          ? null
          : doc.categoryId!.trim(),
      'category_name': doc.categoryName,
      'model_id': (doc.modelId ?? '').trim().isEmpty
          ? null
          : doc.modelId!.trim(),
      'model_name': doc.modelName,
      'width_mm': doc.widthMm,
      'height_mm': doc.heightMm,
      'quantity': doc.quantity,
      'standard_price': doc.standardPrice,
      'markup_type': normalizeSizeQuoteMarkup(doc.markupType),
      'markup_value': doc.markupValue,
      'markup_percent': doc.markupPercent,
      'markup_amount': doc.markupAmount,
      'lines': doc.lines.map((e) => e.toJson()).toList(),
      'promo_image_ids': doc.promoImageIds,
      'note': doc.note,
      'total': doc.total,
      'nego_amount': doc.negoAmount,
      'nego_percent': doc.negoPercent,
      'target_total': doc.targetTotal,
      'sent_ymd': (doc.sentYmd ?? '').trim().isEmpty
          ? null
          : doc.sentYmd!.trim(),
      'email_sent_ymd': (doc.emailSentYmd ?? '').trim().isEmpty
          ? null
          : doc.emailSentYmd!.trim(),
      'created_by': doc.createdBy ?? '',
      'created_at': doc.createdAt,
      'updated_by': doc.updatedBy ?? '',
      'updated_at': doc.updatedAt,
      'edit_history': doc.editHistory.map((e) => e.toJson()).toList(),
      'pdf_path': (doc.pdfPath ?? '').trim(),
      'pdf_uploaded_at': (doc.pdfUploadedAt ?? '').trim().isEmpty
          ? null
          : doc.pdfUploadedAt!.trim(),
      'pdf_uploaded_by': (doc.pdfUploadedBy ?? '').trim(),
      'search_text': search,
    };
  }

  SizeQuoteDocument _fromRow(Map<String, dynamic> row) {
    return SizeQuoteDocument.fromJson({
      ...row,
      'lines': row['lines'],
      'edit_history': row['edit_history'],
      'promo_image_ids': row['promo_image_ids'],
    });
  }

  String? publicPdfUrl(SizeQuoteDocument doc) {
    final path = (doc.pdfPath ?? '').trim();
    if (path.isEmpty) return null;
    return _pdfStorage.getPublicUrl(path);
  }

  String publicPromoUrl(String storagePath) {
    return _promoStorage.getPublicUrl(storagePath);
  }

  static String pdfObjectPath(SizeQuoteDocument doc) {
    final no = doc.quoteNo.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final stem = no.isEmpty ? 'quote' : no;
    return '${doc.id}/$stem.pdf';
  }

  static String newId([String prefix = 'suq']) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rand = Random().nextInt(99999).toString().padLeft(5, '0');
    return '${prefix}_$now$rand';
  }

  Future<SizeQuoteDocument?> _findById(String id) async {
    try {
      final res = await _client
          .from('standard_unit_price_quotes')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (res == null) return null;
      return _fromRow(Map<String, dynamic>.from(res));
    } catch (e) {
      if (sizeQuoteRelationMissing(e)) {
        final local = (await _store()).load();
        for (final doc in local) {
          if (doc.id == id) return doc;
        }
      }
      return null;
    }
  }

  Future<List<SizeQuoteDocument>> list({int limit = 400}) async {
    final store = await _store();
    final local = store.load();
    try {
      List<dynamic> res;
      try {
        res = await _client
            .from('standard_unit_price_quotes')
            .select()
            .isFilter('deleted_at', null)
            .order('ymd', ascending: false)
            .order('created_at', ascending: false)
            .limit(limit);
      } catch (e) {
        if (!sizeQuoteDeletedAtMissing(e)) rethrow;
        res = await _client
            .from('standard_unit_price_quotes')
            .select()
            .order('ymd', ascending: false)
            .order('created_at', ascending: false)
            .limit(limit);
      }
      final remote = List<Map<String, dynamic>>.from(
        res,
      ).map(_fromRow).where((e) => e.id.isNotEmpty).toList();
      await store.save(remote);
      return remote;
    } catch (e) {
      if (sizeQuoteRelationMissing(e)) return local;
      if (local.isNotEmpty) return local;
      throw ApiException('표준단가 견적서를 불러오지 못했습니다. $e');
    }
  }

  Future<List<SizeQuoteDocument>> listSimilar({
    required String modelId,
    required int widthMm,
    required int heightMm,
    String? excludeId,
    int toleranceMm = 500,
    int limit = 30,
  }) async {
    final id = modelId.trim();
    if (id.isEmpty || widthMm <= 0 || heightMm <= 0) return const [];
    try {
      var query = _client
          .from('standard_unit_price_quotes')
          .select()
          .eq('model_id', id)
          .gte('width_mm', widthMm - toleranceMm)
          .lte('width_mm', widthMm + toleranceMm)
          .gte('height_mm', heightMm - toleranceMm)
          .lte('height_mm', heightMm + toleranceMm);
      if ((excludeId ?? '').trim().isNotEmpty) {
        query = query.neq('id', excludeId!.trim());
      }
      final res = await query.order('ymd', ascending: false).limit(limit);
      final rows = List<Map<String, dynamic>>.from(res)
          .where((row) => row['deleted_at'] == null)
          .map(_fromRow)
          .where((e) => e.id.isNotEmpty)
          .toList();
      return sizeQuoteSimilarOf(
        all: rows,
        modelId: id,
        widthMm: widthMm,
        heightMm: heightMm,
        excludeId: excludeId,
        toleranceMm: toleranceMm,
        limit: limit,
      );
    } catch (e) {
      if (sizeQuoteRelationMissing(e)) {
        final local = (await _store()).load();
        return sizeQuoteSimilarOf(
          all: local,
          modelId: id,
          widthMm: widthMm,
          heightMm: heightMm,
          excludeId: excludeId,
          toleranceMm: toleranceMm,
          limit: limit,
        );
      }
      return const [];
    }
  }

  Future<String> nextQuoteNo({String? ymd}) async {
    final day = _quoteNoDayKey(ymd);
    final prefix = 'STD$day-';
    try {
      final res = await _client
          .from('standard_unit_price_quotes')
          .select('quote_no')
          .like('quote_no', '$prefix%');
      var maxSeq = 0;
      for (final row in List<Map<String, dynamic>>.from(res)) {
        final no = (row['quote_no'] ?? '').toString();
        final seq = int.tryParse(no.replaceFirst(prefix, '')) ?? 0;
        if (seq > maxSeq) maxSeq = seq;
      }
      return '$prefix${(maxSeq + 1).toString().padLeft(3, '0')}';
    } catch (_) {
      final seq = (DateTime.now().millisecondsSinceEpoch % 1000)
          .toString()
          .padLeft(3, '0');
      return '$prefix$seq';
    }
  }

  static String _quoteNoDayKey(String? ymd) {
    final raw = (ymd ?? todayYmdSeoul()).trim();
    final compact = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (compact.length >= 8) return compact.substring(0, 8);
    return todayYmdSeoul().replaceAll('-', '');
  }

  Future<SizeQuoteDocument> upsert(
    SizeQuoteDocument doc, {
    String? editorName,
  }) async {
    if (doc.customerName.trim().isEmpty) {
      throw ApiException('고객명을 입력해 주세요.');
    }
    var quoteNo = doc.quoteNo.trim();
    final autoNo = quoteNo.isEmpty || quoteNo == '미리보기';
    if (autoNo) {
      quoteNo = await nextQuoteNo(ymd: doc.ymd);
    }
    final previous = await _findById(doc.id);
    final now = DateTime.now().toUtc().toIso8601String();
    final editor = (editorName ?? doc.updatedBy ?? doc.createdBy ?? '').trim();
    final withNo = doc.copyWith(quoteNo: quoteNo);

    late SizeQuoteDocument saved;
    if (previous == null) {
      final createdBy = (doc.createdBy ?? '').trim().isNotEmpty
          ? doc.createdBy!.trim()
          : editor;
      final createdAt = (doc.createdAt ?? '').trim().isNotEmpty
          ? doc.createdAt!
          : now;
      saved = withNo.copyWith(
        createdBy: createdBy,
        createdAt: createdAt,
        updatedBy: editor.isEmpty ? createdBy : editor,
        updatedAt: now,
        editHistory: sizeQuoteAppendEditHistory(
          previous: doc.editHistory,
          at: now,
          by: editor,
          summary: '최초 작성 · ${sizeQuoteSnapshotSummary(withNo)}',
        ),
      );
    } else {
      final createdBy = (previous.createdBy ?? '').trim().isNotEmpty
          ? previous.createdBy!.trim()
          : editor;
      final createdAt = (previous.createdAt ?? '').trim().isNotEmpty
          ? previous.createdAt!
          : (doc.createdAt ?? now);
      saved = withNo.copyWith(
        createdBy: createdBy,
        createdAt: createdAt,
        updatedBy: editor.isEmpty ? createdBy : editor,
        updatedAt: now,
        editHistory: sizeQuoteAppendEditHistory(
          previous: previous.editHistory,
          at: now,
          by: editor,
          summary: sizeQuoteEditDiffSummary(previous, withNo),
        ),
        // 발송 여부는 [setSent]·[uploadPdf]로만 바뀐다 — 열어 둔 사이
        // 바뀐 발송 표시를 옛 값으로 덮지 않게 서버 값을 따른다.
        sentYmd: previous.sentYmd,
        clearSentYmd: previous.sentYmd == null,
        emailSentYmd: previous.emailSentYmd,
        clearEmailSentYmd: previous.emailSentYmd == null,
        pdfPath: (withNo.pdfPath ?? '').trim().isNotEmpty
            ? withNo.pdfPath
            : previous.pdfPath,
        pdfUploadedAt: (withNo.pdfUploadedAt ?? '').trim().isNotEmpty
            ? withNo.pdfUploadedAt
            : previous.pdfUploadedAt,
        pdfUploadedBy: (withNo.pdfUploadedBy ?? '').trim().isNotEmpty
            ? withNo.pdfUploadedBy
            : previous.pdfUploadedBy,
      );
    }

    try {
      // 새 견적을 쓰는 사이 다른 사람이 같은 번호로 저장했으면 다음 번호로 다시 넣는다.
      for (var attempt = 0; ; attempt++) {
        try {
          await _client
              .from('standard_unit_price_quotes')
              .upsert(_rowOf(saved));
          break;
        } catch (e) {
          final canRenumber = autoNo || previous == null;
          if (!canRenumber || attempt >= 3 || !sizeQuoteNoTaken(e)) rethrow;
          saved = saved.copyWith(quoteNo: await nextQuoteNo(ymd: doc.ymd));
        }
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      if (sizeQuoteNoTaken(e)) {
        throw ApiException(
          '견적번호 ${saved.quoteNo}가 이미 있습니다. 번호를 바꿔 다시 저장해 주세요.',
        );
      }
      if (!sizeQuoteRelationMissing(e)) {
        throw ApiException('표준단가 견적서를 저장하지 못했습니다. $e');
      }
      // 마이그레이션 전: 기기 로컬에만 보관.
    }
    await (await _store()).upsert(saved);
    return saved;
  }

  /// 발송 표시만 바꾼다. 견적 내용은 건드리지 않아 다른 사람이 고친 금액이 되돌아가지 않는다.
  Future<SizeQuoteDocument> setSent(
    SizeQuoteDocument doc, {
    required bool sent,
    String? editorName,
  }) async {
    final previous = await _findById(doc.id) ?? doc;
    final now = DateTime.now().toUtc().toIso8601String();
    final editor = (editorName ?? doc.updatedBy ?? doc.createdBy ?? '').trim();
    final marked = sent
        ? previous.copyWith(sentYmd: todayYmdSeoul())
        : previous.copyWith(clearSentYmd: true);
    final saved = marked.copyWith(
      updatedBy: editor.isEmpty ? previous.updatedBy : editor,
      updatedAt: now,
      editHistory: sizeQuoteAppendEditHistory(
        previous: previous.editHistory,
        at: now,
        by: editor,
        summary: sizeQuoteEditDiffSummary(previous, marked),
      ),
    );
    try {
      final rows = await _client
          .from('standard_unit_price_quotes')
          .update({
            'sent_ymd': saved.sentYmd,
            'updated_by': saved.updatedBy ?? '',
            'updated_at': now,
            'edit_history': saved.editHistory.map((e) => e.toJson()).toList(),
          })
          .eq('id', doc.id)
          .select('id');
      if (rows.isEmpty) {
        throw ApiException('저장된 견적서를 찾지 못했습니다. 목록을 새로고침해 주세요.');
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      if (!sizeQuoteRelationMissing(e)) {
        throw ApiException('발송 표시를 저장하지 못했습니다. $e');
      }
      // 마이그레이션 전: 기기 로컬에만 보관.
    }
    await (await _store()).upsert(saved);
    return saved;
  }

  /// 지운 표시만 한다(deleted_at). 마이그레이션 전이면 예전처럼 행을 지운다.
  Future<void> delete(String id, {String? by}) async {
    final store = await _store();
    try {
      try {
        await _client
            .from('standard_unit_price_quotes')
            .update({
              'deleted_at': DateTime.now().toUtc().toIso8601String(),
              'deleted_by': (by ?? '').trim(),
            })
            .eq('id', id);
      } catch (e) {
        if (!sizeQuoteDeletedAtMissing(e)) rethrow;
        await _client.from('standard_unit_price_quotes').delete().eq('id', id);
      }
      await store.remove(id);
    } catch (e) {
      if (sizeQuoteRelationMissing(e)) {
        await store.remove(id);
        return;
      }
      throw ApiException('표준단가 견적서를 삭제하지 못했습니다. $e');
    }
  }

  Future<SizeQuoteDocument> uploadPdf(
    SizeQuoteDocument doc, {
    required Uint8List bytes,
    String? editorName,
    bool markSent = true,
    bool markEmail = false,
  }) async {
    if (doc.id.trim().isEmpty) {
      throw ApiException('견적서를 먼저 저장한 뒤 PDF를 올려 주세요.');
    }
    try {
      final previous = await _findById(doc.id) ?? doc;
      final now = DateTime.now().toUtc().toIso8601String();
      final editor = (editorName ?? doc.updatedBy ?? doc.createdBy ?? '')
          .trim();
      final createdBy = (previous.createdBy ?? '').trim().isNotEmpty
          ? previous.createdBy!.trim()
          : (editor.isEmpty ? '미상' : editor);
      final createdAt = (previous.createdAt ?? '').trim().isNotEmpty
          ? previous.createdAt!
          : now;
      final sentYmd = markSent
          ? (((previous.sentYmd ?? doc.sentYmd) ?? '').trim().isNotEmpty
                ? (previous.sentYmd ?? doc.sentYmd)!.trim()
                : todayYmdSeoul())
          : previous.sentYmd;
      final emailSentYmd = markEmail
          ? (((previous.emailSentYmd ?? doc.emailSentYmd) ?? '')
                    .trim()
                    .isNotEmpty
                ? (previous.emailSentYmd ?? doc.emailSentYmd)!.trim()
                : todayYmdSeoul())
          : previous.emailSentYmd;
      final path = pdfObjectPath(previous.copyWith(quoteNo: doc.quoteNo));
      await _pdfStorage.uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(
          upsert: true,
          contentType: 'application/pdf',
          metadata: {
            'created_at': createdAt,
            'created_by': createdBy,
            'updated_by': editor.isEmpty ? createdBy : editor,
            'sent_ymd': (sentYmd ?? '').trim(),
            'email_sent_ymd': (emailSentYmd ?? '').trim(),
            'quote_no': doc.quoteNo.trim(),
            'site': doc.site.trim(),
          },
        ),
      );
      final summary = [
        'PDF 클라우드 저장',
        if (markEmail) '메일 ${(emailSentYmd ?? '').trim()}',
        if (markSent && !markEmail) '발송 ${(sentYmd ?? '').trim()}',
      ].join(' · ');
      final saved = previous.copyWith(
        quoteNo: doc.quoteNo.trim().isEmpty ? previous.quoteNo : doc.quoteNo,
        createdBy: createdBy,
        createdAt: createdAt,
        updatedBy: editor.isEmpty ? createdBy : editor,
        updatedAt: now,
        sentYmd: sentYmd,
        emailSentYmd: emailSentYmd,
        pdfPath: path,
        pdfUploadedAt: now,
        pdfUploadedBy: editor.isEmpty ? createdBy : editor,
        editHistory: sizeQuoteAppendEditHistory(
          previous: previous.editHistory,
          at: now,
          by: editor.isEmpty ? createdBy : editor,
          summary: summary,
        ),
      );
      await _client.from('standard_unit_price_quotes').upsert(_rowOf(saved));
      await (await _store()).upsert(saved);
      return saved;
    } catch (e) {
      if (e is ApiException) rethrow;
      if (sizeQuoteRelationMissing(e)) {
        final local = doc.copyWith(
          sentYmd: markSent ? (doc.sentYmd ?? todayYmdSeoul()) : doc.sentYmd,
          emailSentYmd: markEmail
              ? (doc.emailSentYmd ?? todayYmdSeoul())
              : doc.emailSentYmd,
        );
        await (await _store()).upsert(local);
        return local;
      }
      throw ApiException('견적서 PDF를 클라우드에 올리지 못했습니다. $e');
    }
  }

  Future<List<SizeQuotePromoImage>> listPromoImages(String modelId) async {
    final id = modelId.trim();
    if (id.isEmpty) return const [];
    try {
      final res = await _client
          .from('standard_unit_price_promo_images')
          .select()
          .eq('model_id', id)
          .order('sort_order')
          .order('created_at');
      return List<Map<String, dynamic>>.from(res)
          .map(SizeQuotePromoImage.fromJson)
          .where((e) => e.id.isNotEmpty && e.storagePath.isNotEmpty)
          .toList();
    } catch (e) {
      if (sizeQuoteRelationMissing(e)) return const [];
      throw ApiException('홍보 이미지를 불러오지 못했습니다. $e');
    }
  }

  Future<List<SizeQuotePromoImage>> listPromoImagesByIds(
    Iterable<String> ids,
  ) async {
    final list = ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (list.isEmpty) return const [];
    try {
      final res = await _client
          .from('standard_unit_price_promo_images')
          .select()
          .inFilter('id', list);
      final byId = {
        for (final row in List<Map<String, dynamic>>.from(res))
          '${row['id']}': SizeQuotePromoImage.fromJson(row),
      };
      return [
        for (final id in list)
          if (byId[id] != null) byId[id]!,
      ];
    } catch (e) {
      throw ApiException('홍보 이미지를 불러오지 못했습니다. $e');
    }
  }

  Future<SizeQuotePromoImage> uploadPromoImage({
    required String modelId,
    required Uint8List bytes,
    required String fileName,
    String title = '',
    String? createdBy,
  }) async {
    final id = newId('supi');
    final ext = _imageExt(fileName);
    final path = '$modelId/$id.$ext';
    try {
      await _promoStorage.uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(
          upsert: true,
          contentType: _imageContentType(ext),
        ),
      );
      final row = {
        'id': id,
        'model_id': modelId,
        'title': title.trim(),
        'storage_path': path,
        'sort_order': DateTime.now().millisecondsSinceEpoch,
        'created_by': createdBy ?? '',
      };
      await _client.from('standard_unit_price_promo_images').insert(row);
      return SizeQuotePromoImage.fromJson(row);
    } catch (e) {
      throw ApiException('홍보 이미지를 올리지 못했습니다. $e');
    }
  }

  Future<SizeQuotePromoImage> replacePromoImage({
    required SizeQuotePromoImage image,
    required Uint8List bytes,
    required String fileName,
  }) async {
    final ext = _imageExt(fileName);
    final path =
        '${image.modelId}/${image.id}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    try {
      await _promoStorage.uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(
          upsert: true,
          contentType: _imageContentType(ext),
        ),
      );
      await _client
          .from('standard_unit_price_promo_images')
          .update({'storage_path': path})
          .eq('id', image.id);
      // 새 파일로 바뀐 뒤에 옛 파일을 지운다 — 중간에 실패해도 그림이 사라지지 않는다.
      final old = image.storagePath.trim();
      if (old.isNotEmpty && old != path) {
        try {
          await _promoStorage.remove([old]);
        } catch (_) {}
      }
      return image.copyWith(storagePath: path);
    } catch (e) {
      throw ApiException('홍보 이미지를 바꾸지 못했습니다. $e');
    }
  }

  Future<void> updatePromoImage({
    required String id,
    String? title,
    int? sortOrder,
  }) async {
    final patch = <String, dynamic>{};
    if (title != null) patch['title'] = title.trim();
    if (sortOrder != null) patch['sort_order'] = sortOrder;
    if (patch.isEmpty) return;
    try {
      await _client
          .from('standard_unit_price_promo_images')
          .update(patch)
          .eq('id', id);
    } catch (e) {
      throw ApiException('홍보 이미지를 수정하지 못했습니다. $e');
    }
  }

  Future<void> deletePromoImage(SizeQuotePromoImage image) async {
    try {
      if (image.storagePath.trim().isNotEmpty) {
        await _promoStorage.remove([image.storagePath]);
      }
      await _client
          .from('standard_unit_price_promo_images')
          .delete()
          .eq('id', image.id);
    } catch (e) {
      throw ApiException('홍보 이미지를 삭제하지 못했습니다. $e');
    }
  }

  Future<Uint8List> downloadPromoBytes(String storagePath) async {
    try {
      return await _promoStorage.download(storagePath);
    } catch (e) {
      throw ApiException('홍보 이미지를 받지 못했습니다. $e');
    }
  }

  static String _imageExt(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.webp')) return 'webp';
    return 'jpg';
  }

  SizeQuoteNoteBook? _noteBook;

  bool _noteTableMissing(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('standard_unit_price_quote_notes') &&
        (s.contains('does not exist') ||
            s.contains('could not find the table') ||
            s.contains('schema cache') ||
            s.contains('pgrst205') ||
            s.contains('42p01'));
  }

  /// 공통 노트와 모델별 노트. 표가 비어 있으면 기본 문구를 한 번 넣는다.
  Future<SizeQuoteNoteBook> loadQuoteNotes({bool refresh = false}) async {
    final cached = _noteBook;
    if (!refresh && cached != null) return cached;
    try {
      var rows = await _fetchQuoteNoteRows();
      if (rows.isEmpty) {
        await _seedQuoteNotes();
        rows = await _fetchQuoteNoteRows();
      }
      return _noteBook = _noteBookFrom(rows);
    } catch (e) {
      if (_noteTableMissing(e)) return const SizeQuoteNoteBook();
      throw ApiException('견적 노트를 불러오지 못했습니다. $e');
    }
  }

  Future<List<Map<String, dynamic>>> _fetchQuoteNoteRows() async {
    final res = await _client
        .from('standard_unit_price_quote_notes')
        .select('scope, category_name, model_name, body')
        .order('scope')
        .order('category_name')
        .order('model_name');
    return List<Map<String, dynamic>>.from(res);
  }

  SizeQuoteNoteBook _noteBookFrom(List<Map<String, dynamic>> rows) {
    var hasCommon = false;
    var common = '';
    final models = <String, String>{};
    for (final row in rows) {
      final scope = '${row['scope'] ?? ''}';
      final category = '${row['category_name'] ?? ''}';
      final model = '${row['model_name'] ?? ''}';
      final body = '${row['body'] ?? ''}';
      if (scope == 'common') {
        hasCommon = true;
        common = body;
      } else if (scope == 'model') {
        models[SizeQuoteNoteBook.key(category, model)] = body;
      }
    }
    return SizeQuoteNoteBook(
      hasCommon: hasCommon,
      common: common,
      models: models,
    );
  }

  Future<void> _seedQuoteNotes() async {
    final rows = <Map<String, dynamic>>[
      {
        'scope': 'common',
        'category_name': '',
        'model_name': '',
        'body': kSizeQuoteBaseNote,
      },
      for (final pair in kSizeQuoteNoteSeedModels)
        {
          'scope': 'model',
          'category_name': pair.$1,
          'model_name': pair.$2,
          'body': sizeQuoteSpecNote(categoryName: pair.$1, modelName: pair.$2),
        },
    ];
    await _client
        .from('standard_unit_price_quote_notes')
        .upsert(rows, onConflict: 'scope,category_name,model_name');
  }

  Future<void> saveCommonQuoteNote(String body) async {
    try {
      await _client.from('standard_unit_price_quote_notes').upsert({
        'scope': 'common',
        'category_name': '',
        'model_name': '',
        'body': body,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'scope,category_name,model_name');
      _noteBook = (_noteBook ?? const SizeQuoteNoteBook()).putCommon(body);
    } catch (e) {
      throw ApiException('공통 노트를 저장하지 못했습니다. $e');
    }
  }

  Future<List<QuoteBranchContact>> loadQuoteBranchContacts() async {
    try {
      final res = await _client
          .from('coad_branch')
          .select('id, name, short_name, quote_address, quote_email, active')
          .eq('active', true)
          .order('sort_order');
      return [
        for (final row in List<Map<String, dynamic>>.from(res))
          QuoteBranchContact(
            id: '${row['id'] ?? ''}',
            name: '${row['name'] ?? ''}',
            shortName: '${row['short_name'] ?? ''}',
            address: '${row['quote_address'] ?? ''}',
            email: '${row['quote_email'] ?? ''}',
          ),
      ];
    } catch (e) {
      final s = e.toString().toLowerCase();
      if (s.contains('quote_address') ||
          s.contains('quote_email') ||
          s.contains('does not exist') ||
          s.contains('schema cache') ||
          s.contains('pgrst')) {
        return const [];
      }
      throw ApiException('지사 정보를 불러오지 못했습니다. $e');
    }
  }

  Future<void> saveQuoteBranchContact({
    required String id,
    required String address,
    required String email,
  }) async {
    try {
      await _client
          .from('coad_branch')
          .update({
            'quote_address': address.trim(),
            'quote_email': email.trim(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', id);
    } catch (e) {
      throw ApiException('지사 주소·메일을 저장하지 못했습니다. $e');
    }
  }

  Future<void> saveModelQuoteNote({
    required String categoryName,
    required String modelName,
    required String body,
  }) async {
    try {
      await _client.from('standard_unit_price_quote_notes').upsert({
        'scope': 'model',
        'category_name': categoryName.trim(),
        'model_name': modelName.trim(),
        'body': body,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'scope,category_name,model_name');
      _noteBook = (_noteBook ?? const SizeQuoteNoteBook()).putModel(
        categoryName: categoryName,
        modelName: modelName,
        body: body,
      );
    } catch (e) {
      throw ApiException('모델 노트를 저장하지 못했습니다. $e');
    }
  }

  static String _imageContentType(String ext) {
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      default:
        return 'image/jpeg';
    }
  }
}

final sizeQuoteRepositoryProvider = Provider<SizeQuoteRepository>((ref) {
  return SizeQuoteRepository();
});
