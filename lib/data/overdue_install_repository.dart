import 'package:coad_customer_calls/features/issuance/overdue_install_logic.dart';
import 'package:coad_customer_calls/models/overdue_install_site.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _TaxCounts = ({Map<String, int> total, Map<String, int> pending});

class OverdueInstallRepository {
  OverdueInstallRepository({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  static const _pageSize = 1000;
  static const _maxRows = 4000;
  static const _inqChunk = 80;

  /// MES 원본 JSON에서 금액·수금상태 계산에 쓰는 키만. 원본 전체(수 KB/건) 대신
  /// 이 키들만 `컬럼->키`로 받는다 — 시공완료 카드 첫 로딩 용량을 크게 줄인다.
  static const _rawKeys = [
    'order_price',
    'ORDER_PRICE',
    'AMT',
    'TOT_AMT',
    'ORDER_AMT',
    'SO_AMT',
    'order_price_num',
    'LINE_AMT',
    'remain_pay_cost_num',
    'REMAIN_PAY_COST',
    'remain_pay_cost',
    'NON_PRICE',
    'initial_pay_cost_num',
    'INITIAL_PAY_COST',
    'initial_pay_cost',
    'paid_sum_num',
    'PAID_SUM',
    'RECEIVED_STATUS',
    'received_status',
  ];

  static String _slimRawSelect(String column) => [
    for (var i = 0; i < _rawKeys.length; i++) 'rk$i:$column->${_rawKeys[i]}',
  ].join(', ');

  /// [_slimRawSelect]로 받은 행의 키 값을 원본 JSON 모양의 Map으로 되돌린다.
  static Map<String, dynamic> _slimRawFrom(Map<String, dynamic> row) => {
    for (var i = 0; i < _rawKeys.length; i++)
      _rawKeys[i]: ?row.remove('rk$i'),
  };

  /// 예정일이 [fromYmd]~[toYmd] 이고 시공완료가 아닌 건.
  Future<List<OverdueInstallSite>> fetchPendingOverdue({
    required String fromYmd,
    required String toYmd,
    required String todayYmd,
  }) async {
    final ourNamesFuture = _fetchOurUserNames();
    final all = await _pageInquiries(fromYmd: fromYmd, toYmd: toYmd);
    final ourNames = await ourNamesFuture;

    final sites = <OverdueInstallSite>[];
    for (final raw in all) {
      final plantCd = (raw['plant_cd'] ?? '').toString();
      if (overdueInstallIsJapanPlant(plantCd)) continue;
      if (overdueInstallParseDone(raw['install_done'])) continue;
      final instalDt = (raw['instal_dt'] ?? '').toString();
      if (!overdueInstallIsOverdue(instalDt, todayYmd)) continue;
      sites.add(
        OverdueInstallSite(
          inqNo: (raw['inq_no'] ?? '').toString().trim(),
          instalDt: instalDt.substring(0, 10),
          siteNm: (raw['site_nm'] ?? '').toString().trim(),
          custNm: (raw['cust_nm'] ?? '').toString().trim(),
          plantCd: plantCd.trim(),
          plantNm: (raw['plant_nm'] ?? '').toString().trim(),
          itemCd: (raw['item_cd'] ?? '').toString().trim(),
          managerNm: (raw['manager_nm'] ?? '').toString().trim(),
          regUsr: (raw['reg_usr'] ?? '').toString().trim(),
          installDone: false,
          itemQty: (raw['item_qty'] ?? '').toString().trim(),
          inqStatus: (raw['inq_status'] ?? '').toString().trim(),
          orderTotal: overdueInstallOrderPriceFromRaw(raw['raw_json']),
          remainPay: overdueInstallMoneyFromRaw(raw['raw_json'], const [
            'remain_pay_cost_num',
            'REMAIN_PAY_COST',
            'remain_pay_cost',
            'NON_PRICE',
          ]),
          initialPay: overdueInstallMoneyFromRaw(raw['raw_json'], const [
            'initial_pay_cost_num',
            'INITIAL_PAY_COST',
            'initial_pay_cost',
          ]),
          paidSum: overdueInstallMoneyFromRaw(raw['raw_json'], const [
            'paid_sum_num',
            'PAID_SUM',
          ]),
          receivedStatus:
              (overdueInstallAsMap(raw['raw_json'])?['RECEIVED_STATUS'] ??
                      overdueInstallAsMap(
                        raw['raw_json'],
                      )?['received_status'] ??
                      '')
                  .toString()
                  .trim(),
          ourUserNames: ourNames,
        ),
      );
    }
    // 금액과 발행요청 건수는 서로 상관없으니 함께 받는다.
    final loaded = await Future.wait<Object>([
      _mergeUnpaid(sites).then(_fillMissingAmounts),
      _fetchTaxCounts(sites),
    ]);
    return _applyTaxCounts(
      loaded[0] as List<OverdueInstallSite>,
      loaded[1] as _TaxCounts,
    );
  }

  /// 목록을 [_inqChunk]개씩 나눠 최대 4묶음씩 함께 조회한다.
  Future<void> _forChunks(
    List<String> items,
    Future<void> Function(List<String> chunk) run,
  ) async {
    const parallel = 4;
    for (var i = 0; i < items.length; i += _inqChunk * parallel) {
      final group = items.skip(i).take(_inqChunk * parallel).toList();
      await Future.wait([
        for (var j = 0; j < group.length; j += _inqChunk)
          run(group.skip(j).take(_inqChunk).toList()),
      ]);
    }
  }

  Future<Set<String>> _fetchOurUserNames() async {
    Future<Set<String>> parse(dynamic rows) async {
      return {
        for (final row in List<Map<String, dynamic>>.from(rows as List))
          if ((row['name'] ?? '').toString().trim().isNotEmpty)
            (row['name'] ?? '').toString().trim(),
      };
    }

    try {
      final rows = await _client
          .from('users')
          .select('name')
          .eq('is_active', true);
      return await parse(rows);
    } catch (_) {
      try {
        final rows = await _client.from('users').select('name');
        return await parse(rows);
      } catch (_) {
        return {};
      }
    }
  }

  Future<List<Map<String, dynamic>>> _pageInquiries({
    required String fromYmd,
    required String toYmd,
  }) async {
    const withoutRaw =
        'inq_no, instal_dt, site_nm, cust_nm, plant_cd, plant_nm, item_cd, item_qty, manager_nm, reg_usr, install_done, inq_status';
    const withRaw = '$withoutRaw, raw_json';
    final withSlimRaw = '$withoutRaw, ${_slimRawSelect('raw_json')}';
    // 키만 받기 → (JSON 컬럼이 아니면) 원본 전체 → 원본 없이 순으로 물러선다.
    var select = withSlimRaw;
    final all = <Map<String, dynamic>>[];
    var from = 0;
    while (from < _maxRows) {
      final to = from + _pageSize - 1;
      try {
        final rows = await _client
            .from('inquiries')
            .select(select)
            .gte('instal_dt', fromYmd)
            .lte('instal_dt', toYmd)
            .eq('install_done', false)
            .order('instal_dt', ascending: false)
            .order('inq_no', ascending: true)
            .range(from, to);
        final page = List<Map<String, dynamic>>.from(rows as List);
        if (select == withSlimRaw) {
          for (final row in page) {
            row['raw_json'] = _slimRawFrom(row);
          }
        }
        all.addAll(page);
        if (page.length < _pageSize) break;
        from += _pageSize;
      } catch (_) {
        if (from == 0 && select == withSlimRaw) {
          select = withRaw;
          continue;
        }
        if (from == 0 && select == withRaw) {
          select = withoutRaw;
          continue;
        }
        rethrow;
      }
    }
    return all;
  }

  Future<List<OverdueInstallSite>> _mergeUnpaid(
    List<OverdueInstallSite> sites,
  ) async {
    final inqNos = sites
        .map((e) => e.inqNo)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (inqNos.isEmpty) return sites;
    final byInq = <String, Map<String, dynamic>>{};
    try {
      await _forChunks(inqNos, (chunk) async {
        final rows = await _client
            .from('mes_unpaid_receivables')
            .select('inq_no, order_no, snapshot')
            .inFilter('inq_no', chunk);
        for (final row in List<Map<String, dynamic>>.from(rows as List)) {
          final inq = (row['inq_no'] ?? '').toString().trim();
          if (inq.isNotEmpty) byInq[inq] = row;
        }
      });
    } catch (_) {
      return sites;
    }
    if (byInq.isEmpty) return sites;
    return [
      for (final site in sites)
        if (byInq[site.inqNo] == null)
          site
        else
          _fromUnpaid(site, byInq[site.inqNo]!),
    ];
  }

  OverdueInstallSite _fromUnpaid(
    OverdueInstallSite site,
    Map<String, dynamic> row,
  ) {
    final snap = overdueInstallAsMap(row['snapshot']) ?? const {};
    return site.copyWith(
      orderNo: (row['order_no'] ?? snap['ORDER_NO'] ?? '').toString().trim(),
      orderTotal:
          overdueInstallMoneyFromRaw(snap, const [
            'order_price_num',
            'ORDER_PRICE',
          ]) ??
          site.orderTotal,
      paidSum: overdueInstallMoneyFromRaw(snap, const [
        'paid_sum_num',
        'PAID_SUM',
      ]),
      remainPay: overdueInstallMoneyFromRaw(snap, const [
        'remain_pay_cost_num',
        'REMAIN_PAY_COST',
        'non_price_num',
        'NON_PRICE',
      ]),
      initialPay: overdueInstallMoneyFromRaw(snap, const [
        'initial_pay_cost_num',
        'INITIAL_PAY_COST',
      ]),
      receivedStatus: (snap['RECEIVED_STATUS'] ?? '').toString().trim(),
      hasUnpaidCache: true,
    );
  }

  Future<List<OverdueInstallSite>> _fillMissingAmounts(
    List<OverdueInstallSite> sites,
  ) async {
    final missing = sites
        .where(
          (s) =>
              s.inqNo.isNotEmpty &&
              (s.orderTotal == null || s.remainPay == null),
        )
        .map((s) => s.inqNo)
        .toSet()
        .toList();
    if (missing.isEmpty) return sites;

    final extras = <String, Map<String, int?>>{};
    var slim = true;
    Future<List<Map<String, dynamic>>> fetchChunk(List<String> chunk) async {
      if (slim) {
        try {
          final rows = await _client
              .from('mes_inquiries')
              .select('inq_no, ${_slimRawSelect('raw_data')}')
              .inFilter('inq_no', chunk);
          return [
            for (final row in List<Map<String, dynamic>>.from(rows as List))
              {...row, 'raw_data': _slimRawFrom(row)},
          ];
        } catch (_) {
          slim = false; // JSON 컬럼이 아니면 원본 전체로.
        }
      }
      final rows = await _client
          .from('mes_inquiries')
          .select('inq_no, raw_data')
          .inFilter('inq_no', chunk);
      return List<Map<String, dynamic>>.from(rows as List);
    }

    try {
      await _forChunks(missing, (chunk) async {
        for (final row in await fetchChunk(chunk)) {
          final inq = (row['inq_no'] ?? '').toString().trim();
          if (inq.isEmpty) continue;
          extras[inq] = {
            'order': overdueInstallOrderPriceFromRaw(row['raw_data']),
            'remain': overdueInstallMoneyFromRaw(row['raw_data'], const [
              'remain_pay_cost',
              'REMAIN_PAY_COST',
            ]),
            'initial': overdueInstallMoneyFromRaw(row['raw_data'], const [
              'initial_pay_cost',
              'INITIAL_PAY_COST',
            ]),
          };
        }
      });
    } catch (_) {
      return sites;
    }
    if (extras.isEmpty) return sites;
    return [
      for (final site in sites)
        extras.containsKey(site.inqNo)
            ? site.copyWith(
                orderTotal: extras[site.inqNo]!['order'] ?? site.orderTotal,
                remainPay: extras[site.inqNo]!['remain'] ?? site.remainPay,
                initialPay: extras[site.inqNo]!['initial'] ?? site.initialPay,
              )
            : site,
    ];
  }

  /// 조회에 실패하면 그대로 던진다 — 빈 값으로 넘기면 모든 현장이 「미요청」으로 보여 중복 요청하게 된다.
  Future<_TaxCounts> _fetchTaxCounts(List<OverdueInstallSite> sites) async {
    final names = <String>{};
    for (final site in sites) {
      if (site.siteNm.isNotEmpty) names.add(site.siteNm);
      if (site.custNm.isNotEmpty) names.add(site.custNm);
    }

    final total = <String, int>{};
    final pending = <String, int>{};
    await _forChunks(names.toList(), (chunk) async {
      final rows = await _client
          .from('tax_invoices')
          .select('customer_name, status')
          .inFilter('customer_name', chunk)
          .not('status', 'in', const [
            'cancelled',
            'canceled',
            'cancel',
            '취소',
          ]);
      for (final row in List<Map<String, dynamic>>.from(rows as List)) {
        final name = (row['customer_name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        total[name] = (total[name] ?? 0) + 1;
        final status = (row['status'] ?? '').toString().toLowerCase();
        if (status == 'pending' || status == 'draft') {
          pending[name] = (pending[name] ?? 0) + 1;
        }
      }
    });
    return (total: total, pending: pending);
  }

  List<OverdueInstallSite> _applyTaxCounts(
    List<OverdueInstallSite> sites,
    _TaxCounts counts,
  ) {
    final (:total, :pending) = counts;
    if (total.isEmpty) return sites;

    int countFor(OverdueInstallSite site, Map<String, int> map) {
      var n = map[site.siteNm] ?? 0;
      if (site.custNm.isNotEmpty && site.custNm != site.siteNm) {
        n += map[site.custNm] ?? 0;
      }
      return n;
    }

    return [
      for (final site in sites)
        site.copyWith(
          taxRequestCount: countFor(site, total),
          taxPendingCount: countFor(site, pending),
        ),
    ];
  }

  /// R2 아카이브(계약완료보고서·체크시트)를 현장/인쿼리로 찾는다.
  Future<OverdueInstallArchive> fetchSiteArchive({
    required String siteName,
    String? inqNo,
  }) async {
    final site = siteName.trim();
    final inq = (inqNo ?? '').trim();
    if (site.isEmpty && inq.isEmpty) {
      return const OverdueInstallArchive();
    }

    const cols =
        'id, site_name, type_code, stage, original_name, r2_key, local_path';
    final byId = <String, Map<String, dynamic>>{};

    Future<void> addQuery(Future<dynamic> Function() run) async {
      try {
        final res = await run();
        for (final row in List<Map<String, dynamic>>.from(res as List)) {
          final id = (row['id'] ?? '').toString();
          if (id.isNotEmpty) byId[id] = row;
        }
      } catch (_) {}
    }

    final table = _client.from('archive_attachments');
    if (inq.startsWith('SI')) {
      await addQuery(
        () => table.select(cols).ilike('r2_key', '%$inq%').limit(200),
      );
      await addQuery(
        () => table.select(cols).ilike('local_path', '%$inq%').limit(200),
      );
    }
    if (site.isNotEmpty) {
      await addQuery(
        () => table.select(cols).ilike('site_name', '%$site%').limit(200),
      );
      await addQuery(
        () => table.select(cols).ilike('r2_key', '%$site%').limit(200),
      );
      await addQuery(
        () => table
            .select(cols)
            .eq('type_code', 'TP4')
            .ilike('site_name', '%$site%')
            .limit(80),
      );
      await addQuery(
        () => table
            .select(cols)
            .eq('type_code', 'TP1')
            .ilike('site_name', '%$site%')
            .limit(80),
      );
    }

    final contracts = <OverdueInstallArchivePhoto>[];
    final sheets = <OverdueInstallArchivePhoto>[];
    for (final row in byId.values) {
      final kind = overdueInstallArchiveKind(
        typeCode: (row['type_code'] ?? '').toString(),
        stage: (row['stage'] ?? '').toString(),
        r2Key: '${row['r2_key'] ?? ''}|${row['local_path'] ?? ''}',
        originalName: (row['original_name'] ?? '').toString(),
      );
      final id = (row['id'] ?? '').toString();
      if (id.isEmpty) continue;
      if (kind != OverdueInstallArchiveKind.contract &&
          kind != OverdueInstallArchiveKind.checksheet) {
        continue;
      }
      final photo = OverdueInstallArchivePhoto(
        id: id,
        kind: kind,
        mediaPath: 'edge:archive-media?id=${Uri.encodeQueryComponent(id)}',
        originalName: (row['original_name'] ?? '').toString(),
      );
      if (kind == OverdueInstallArchiveKind.contract) {
        contracts.add(photo);
      } else {
        sheets.add(photo);
      }
    }
    return OverdueInstallArchive(
      contracts: contracts.take(24).toList(),
      checksheets: sheets.take(24).toList(),
    );
  }
}
