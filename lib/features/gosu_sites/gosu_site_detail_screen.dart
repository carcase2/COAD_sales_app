import 'dart:async';

import 'package:coad_customer_calls/core/utils/date_seoul.dart';
import 'package:coad_customer_calls/core/widgets/cached_app_image.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_pipeline.dart';
import 'package:coad_customer_calls/core/utils/gosu_site_rules.dart';
import 'package:coad_customer_calls/features/gosu_sites/gosu_site_reminders.dart';
import 'package:coad_customer_calls/core/utils/korean_network_error.dart';
import 'package:coad_customer_calls/core/utils/launcher_utils.dart';
import 'package:coad_customer_calls/features/gosu_calls/gosu_choice_chip.dart';
import 'package:coad_customer_calls/models/gosu_site.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// 홈페이지 문의(고수) 상세. 접수중이면 N차 통화 기록, 접수취소면 취소 사유를 남긴다.
/// 저장하고 나가면 `true` 를 돌려준다.
class GosuSiteDetailScreen extends ConsumerStatefulWidget {
  const GosuSiteDetailScreen({super.key, required this.initial});

  final GosuSite initial;

  @override
  ConsumerState<GosuSiteDetailScreen> createState() =>
      _GosuSiteDetailScreenState();
}

class _GosuSiteDetailScreenState extends ConsumerState<GosuSiteDetailScreen> {
  late GosuSite _site = widget.initial;
  List<GosuSiteFollowup> _followups = [];
  bool _loading = true;
  Object? _error;

  /// 통화 이력을 한 번이라도 제대로 받았는지. 못 받았으면 차수(N차)를 알 수 없어 저장을 막는다.
  bool _followupsReady = false;
  bool _changed = false;

  // 입력
  String? _choice;
  final _content = TextEditingController();
  String? _nextCallYmd;
  DateTime? _visitAt; // 한국 시간 벽시계
  bool _saving = false;
  String? _formError;
  bool _showHandoff = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = ref.read(gosuSitesRepositoryProvider);
    try {
      final siteFuture = repo.fetchSite(_site.gosuId);
      final followupsFuture = repo.fetchFollowups(_site.gosuId);
      await Future.wait<Object?>([siteFuture, followupsFuture]);
      final site = await siteFuture;
      final followups = await followupsFuture;
      if (!mounted) return;
      setState(() {
        if (site != null) _site = site;
        _followups = followups;
        _followupsReady = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// 이 화면에서 남길 기록 (통화 · 취소 사유 · 방문 결과 · 견적/계약금 확인 통화). 없으면 null.
  GosuRecordKind? get _kind => gosuRecordKindFor(_site);
  bool get _isCall => _kind == GosuRecordKind.call;
  bool get _isCancel => _kind == GosuRecordKind.cancel;
  bool get _isVisitResult => _kind == GosuRecordKind.visit;
  int get _round => nextGosuSiteRound(_followups);

  /// ⑤입찰 안내 · 입찰실패 재연락 · ⑥견적 확인 · ⑦계약금 확인 통화
  GosuStageCallKind? get _stageCallKind => switch (_kind) {
    GosuRecordKind.quote => GosuStageCallKind.quote,
    GosuRecordKind.deposit => GosuStageCallKind.deposit,
    GosuRecordKind.bid => GosuStageCallKind.bid,
    GosuRecordKind.rebid => GosuStageCallKind.rebid,
    _ => null,
  };
  GosuStageCall? get _sc =>
      _stageCallKind == null ? null : kGosuStageCalls[_stageCallKind];

  /// 통화 결과가 '취소'(또는 진행 안 함·계약 포기)면 다음 통화가 없으니 예정일을 받지 않는다.
  bool get _needsNextCall =>
      (_isCall && _choice != kGosuSiteCallCancel) ||
      (_sc != null && _choice != _sc!.giveup);

  /// 고수에서 접수취소해야 하는 결과를 골랐나
  bool get _choseGiveup =>
      (_isCall && _choice == kGosuSiteCallCancel) ||
      (_sc != null && _choice == _sc!.giveup) ||
      (_isVisitResult && _choice == kGosuVisitCustomerCancel);

  bool get _isResched => _isVisitResult && _choice == kGosuVisitRescheduled;

  String get _choiceError => _isCancel
      ? '취소 사유를 선택해 주세요'
      : _isVisitResult
      ? '방문 결과를 선택해 주세요'
      : '통화 결과를 선택해 주세요';

  /// 날짜 선택기 결과(기기 로컬 자정) → `yyyy-MM-dd` 그대로.
  String _ymdOf(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _visitLabel(DateTime v) {
    const wd = ['월', '화', '수', '목', '금', '토', '일'];
    final hh = v.hour.toString().padLeft(2, '0');
    final mm = v.minute.toString().padLeft(2, '0');
    return '${v.month}/${v.day}(${wd[v.weekday - 1]}) $hh:$mm';
  }

  Future<void> _pickNextDate() async {
    final today = DateTime.parse(todayYmdSeoul());
    final picked = await showDatePicker(
      context: context,
      initialDate: _nextCallYmd != null
          ? DateTime.parse(_nextCallYmd!)
          : today.add(const Duration(days: 1)),
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      locale: const Locale('ko', 'KR'),
    );
    if (picked != null) {
      setState(() => _nextCallYmd = _ymdOf(picked));
    }
  }

  Future<void> _pickVisit() async {
    final today = DateTime.parse(todayYmdSeoul());
    final d = await showDatePicker(
      context: context,
      initialDate: _visitAt ?? today.add(const Duration(days: 1)),
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      locale: const Locale('ko', 'KR'),
      helpText: '방문 날짜',
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 10, minute: 0),
      helpText: '방문 시간',
    );
    // 시간을 안 고르고 닫으면 반영하지 않는다 (00:00 방문으로 저장되던 문제).
    if (t == null || !mounted) return;
    setState(() {
      _visitAt = DateTime(d.year, d.month, d.day, t.hour, t.minute);
      // 방문 일시를 넣으면 방문 전날(오늘보다 앞이면 오늘)을 확인 통화 예정일로 (웹과 같음)
      if (_isCall) {
        final before = addDaysToYmd(_ymdOf(d), -1);
        final today = todayYmdSeoul();
        _nextCallYmd = before.compareTo(today) < 0 ? today : before;
      }
    });
  }

  Future<void> _save() async {
    final user = ref.read(authControllerProvider);
    final author = (user?.name ?? '').trim();
    setState(() => _formError = null);
    if (author.isEmpty) {
      setState(() => _formError = '로그인 정보가 없습니다. 다시 로그인해 주세요.');
      return;
    }
    if (_choice == null) {
      setState(() => _formError = _choiceError);
      return;
    }
    final content = _content.text.trim();
    final sc = _sc;
    if (_isCall || sc != null) {
      if (content.isEmpty) {
        setState(() => _formError = '통화 내용을 적어 주세요');
        return;
      }
      if (_needsNextCall && _nextCallYmd == null) {
        setState(
          () => _formError = sc != null
              ? '다음 확인 통화 예정일을 입력해 주세요'
              : '${_round + 1}차 통화 예정일을 입력해 주세요',
        );
        return;
      }
    } else if (_isVisitResult) {
      if (kGosuVisitNeedsReason.contains(_choice) && content.isEmpty) {
        setState(() => _formError = '$_choice 사유를 적어 주세요');
        return;
      }
      if (_isResched && _visitAt == null) {
        setState(() => _formError = '새 방문 일시를 입력해 주세요');
        return;
      }
    } else if (_choice == '기타' && content.isEmpty) {
      setState(() => _formError = '기타 사유는 내용을 적어 주세요');
      return;
    }

    setState(() => _saving = true);
    final repo = ref.read(gosuSitesRepositoryProvider);
    final round = _round;
    final kind = _kind;
    final choice = _choice!;
    final wasVisit = _isCall && _choice == kGosuSiteVisitConfirmed;
    final nextCallYmd = _needsNextCall ? _nextCallYmd : null;
    try {
      if (sc != null) {
        await repo.insertStageCall(
          site: _site,
          kind: _stageCallKind!,
          outcome: choice,
          content: content,
          author: author,
          nextCallYmd: nextCallYmd,
        );
      } else if (_isVisitResult) {
        await repo.insertVisitResult(
          site: _site,
          outcome: choice,
          note: content,
          author: author,
          newVisitLabel: _isResched && _visitAt != null
              ? _visitLabel(_visitAt!)
              : null,
        );
      } else if (_isCall) {
        await repo.insertCall(
          site: _site,
          round: round,
          outcome: _choice!,
          content: content,
          author: author,
          nextCallYmd: nextCallYmd,
          visitLabel: wasVisit && _visitAt != null
              ? _visitLabel(_visitAt!)
              : null,
        );
      } else {
        await repo.insertCancelReason(
          site: _site,
          reason: _choice!,
          note: content,
          author: author,
        );
      }
      if (!mounted) return;
      _changed = true;
      setState(() {
        _choice = null;
        _content.clear();
        _nextCallYmd = null;
        _visitAt = null;
        _showHandoff = wasVisit;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(switch (kind) {
            GosuRecordKind.call => '$round차 통화를 저장했습니다',
            GosuRecordKind.visit => '방문 결과($choice)를 저장했습니다',
            GosuRecordKind.quote ||
            GosuRecordKind.deposit ||
            GosuRecordKind.bid ||
            GosuRecordKind.rebid => '${sc!.stage} 통화($choice)를 저장했습니다',
            _ => '취소 사유를 저장했습니다',
          }),
        ),
      );
      await _load();
      unawaited(refreshGosuSiteReminders(ref));
    } catch (e) {
      if (!mounted) return;
      setState(() => _formError = koreanErrorMessage(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openGosu() async {
    final uri = Uri.parse(gosuSiteWorkerUrl(_site.estimateId));
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppTokens.gosuAccent(scheme);
    final stale = gosuPipelineStale(_site);
    // 앱에 적은 방문일(가장 최근 '방문 예정 …' 기록)과 고수 방문일이 다르면 표시
    GosuSiteFollowup? lastVisit;
    for (final f in _followups) {
      if ((f.nextAction ?? '').startsWith(kGosuSiteVisitPrefix)) {
        lastVisit = f;
        break;
      }
    }
    final mismatch = lastVisit == null
        ? null
        : gosuVisitMismatch(
            _site,
            nextAction: lastVisit.nextAction,
            writtenAt: lastVisit.createdAt,
          );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        // 적던 기록이 있으면 실수로 나가 날리지 않게 한 번 묻는다.
        if (_content.text.trim().isNotEmpty && !_saving) {
          final leave = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              content: const Text('적던 기록을 저장하지 않고 나갈까요?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('계속 적기'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('나가기'),
                ),
              ],
            ),
          );
          if (leave != true) return;
        }
        nav.pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_site.displayName),
          backgroundColor: accent,
          foregroundColor: Colors.white,
          titleTextStyle: Theme.of(
            context,
          ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
          actions: [
            IconButton(
              tooltip: '고수에서 열기',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: _openGosu,
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    koreanErrorMessage(_error!),
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              if (stale != null)
                _banner(
                  context,
                  stale.startsWith('🚨') ? stale : '⚠ $stale',
                  scheme.error,
                ),
              if (mismatch != null)
                _banner(
                  context,
                  '📅 앱에 적은 방문일(${mismatch.app})과 고수 방문일(${mismatch.gosu})이 다릅니다',
                  scheme.error,
                ),
              if (_showHandoff || _pendingVisitHandoff())
                _handoff(context, accent),
              _info(context),
              const SizedBox(height: 16),
              // 기록란이 먼저 — 이력이 길어도 스크롤 없이 바로 적는다.
              if (_kind != null)
                _form(context, accent)
              else
                Text(
                  '지금 단계(${gosuStageLabel(_site)})는 고수 사이트에서 진행합니다. 방문 결과·입찰 안내·견적 확인·계약금 확인이 필요한 때가 되면 여기에 기록란이 나옵니다.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              const SizedBox(height: 16),
              _history(context),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Center(child: CircularProgressIndicator()),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 예전에 방문일 확정을 기록했는데 고수가 아직 접수중이면 계속 안내.
  bool _pendingVisitHandoff() {
    if (!_isCall || _followups.isEmpty) return false;
    final last = _followups.first; // 최신순
    return parseGosuSiteCall(last.result)?.outcome == kGosuSiteVisitConfirmed;
  }

  Widget _banner(BuildContext context, String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(color: color, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _handoff(BuildContext context, Color accent) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '고수에 주소와 방문일을 등록해 주세요',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          const Text('고수에서 이 문의에 주소와 방문 예정일을 넣어야 ‘접수완료’로 바뀝니다.'),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _openGosu,
            style: FilledButton.styleFrom(backgroundColor: accent),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('고수 작업자 화면 열기'),
          ),
        ],
      ),
    );
  }

  /// 고수에서 처리할 일 안내 + 고수 열기 버튼
  Widget _gosuAction(BuildContext context, String text, Color color) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TextStyle(color: color, fontWeight: FontWeight.w800),
          ),
          TextButton.icon(
            onPressed: _openGosu,
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('고수 작업자 화면 열기'),
          ),
        ],
      ),
    );
  }

  Widget _info(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget row(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            // 큰 글씨에서 '정밀실측' 같은 이름표가 글자 중간에 꺾이지 않게.
            width: MediaQuery.textScalerOf(context).scale(70),
            child: Text(
              label,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
          Expanded(child: value),
        ],
      ),
    );
    Text t(String s) =>
        Text(s, style: const TextStyle(fontWeight: FontWeight.w700));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${gosuStageLabel(_site)} · 접수 ${formatSeoulMonthDayTime(_site.receivedAt)}',
          style: TextStyle(
            color: AppTokens.gosuAccent(scheme),
            fontSize: 14,
            fontWeight: FontWeight.w900,
          ),
        ),
        if (gosuStageFor(_site) != null &&
            _site.workerStatus != kGosuSiteReceiving)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              [
                gosuSubStage(_site),
                ?gosuStageDetail(_site),
                if (gosuStageFor(_site)!.no > 0)
                  '이 단계 ${gosuDaysInStage(_site)}일째',
              ].join(' · '),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
        const SizedBox(height: 6),
        row(
          '연락처',
          Row(
            children: [
              Expanded(child: t(_site.displayPhone)),
              if (_site.customerPhone != null) ...[
                IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: '전화',
                  icon: const Icon(Icons.call_rounded, size: 18),
                  onPressed: () =>
                      LauncherUtils.makePhoneCall(_site.customerPhone!),
                ),
                IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: '문자',
                  icon: const Icon(Icons.sms_rounded, size: 18),
                  onPressed: () => LauncherUtils.sendSMS(_site.customerPhone!),
                ),
              ],
            ],
          ),
        ),
        row(
          '담당',
          Text(
            _site.workerName ?? '미배정',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: _site.workerName == null
                  ? scheme.error
                  : AppTokens.gosuAccent(scheme),
            ),
          ),
        ),
        row('지역', t(gosuSiteRegion(_site))),
        row('제품', t(_site.productLabel)),
        row(
          _isCancel ? '취소일' : '방문예정',
          t(
            formatSeoulMonthDayTime(
              _isCancel ? _site.canceledAt : _site.onsiteAt,
            ).ifEmpty('-'),
          ),
        ),
        if (_site.measuredAt != null)
          row('정밀실측', t(gosuMeasureCell(_site) ?? '-')),
        if (_site.installedAt != null)
          row('설치일', t(formatSeoulMonthDayTime(_site.installedAt))),
        if (_site.depositStatus != null || _site.depositPaidAt != null)
          row(
            '계약금',
            t(
              [
                _site.depositStatus ?? '결제완료',
                if (_site.depositPaidAt != null)
                  formatSeoulMonthDayTime(_site.depositPaidAt),
              ].join(' · '),
            ),
          ),
        row(
          '주소',
          _site.address == null
              ? Text(
                  '고수에 아직 주소 없음 — 고수에서 입력하면 다음 동기화 때 들어옵니다',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                )
              : t(_site.address!),
        ),
        if (_site.gosuMemo != null) row('고수 메모', Text(_site.gosuMemo!)),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(_site.requestText ?? '문의 내용 없음'),
        ),
        if (_site.imageUrls.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            '고객 첨부 사진 ${_site.imageUrls.length}장',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _site.imageUrls.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final url = _site.imageUrls[i];
                return GestureDetector(
                  onTap: () => _showImage(context, url),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    // 썸네일은 화면 크기만큼만 디코드하고 디스크 캐시를 쓴다
                    // (원본 사진을 매번 받아 풀해상도로 디코드하던 부담 제거).
                    child: CachedAppImage(
                      url: url,
                      width: 84,
                      height: 84,
                      memCacheWidth:
                          (84 * MediaQuery.devicePixelRatioOf(context)).round(),
                      placeholder: Container(
                        width: 84,
                        height: 84,
                        color: scheme.surfaceContainerHighest,
                      ),
                      errorWidget: Container(
                        width: 84,
                        height: 84,
                        color: scheme.surfaceContainerHighest,
                        child: const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  void _showImage(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: InteractiveViewer(
          child: CachedAppImage(url: url, fit: BoxFit.contain),
        ),
      ),
    );
  }

  Widget _history(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = _followups.isEmpty ? '기록' : '기록 (${_followups.length})';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        if (_followups.isEmpty && _followupsReady)
          Text(
            _isCall ? '아직 통화 기록이 없습니다. 위에서 1차 통화를 기록하세요.' : '기록이 없습니다.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        for (final f in _followups)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.stage == kGosuSiteCancelStage
                      ? '취소 사유 · ${f.result}'
                      : f.result,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                if (f.reason != null) ...[
                  const SizedBox(height: 4),
                  Text(f.reason!),
                ],
                if (f.nextAction != null || f.nextActionAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (f.nextAction != null) f.nextAction!,
                      if (f.nextActionAt != null)
                        '예정 ${formatSeoulDate(f.nextActionAt)}',
                    ].join(' · '),
                    style: TextStyle(color: AppTokens.gosuAccent(scheme)),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  '${f.author} · ${formatSeoulMonthDayTime(f.createdAt)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _form(BuildContext context, Color accent) {
    final scheme = Theme.of(context).colorScheme;
    final sc = _sc;
    final options = _isCall
        ? kGosuSiteCallResults
        : sc != null
        ? sc.results
        : _isVisitResult
        ? kGosuVisitResults
        : kGosuSiteCancelReasons;
    final isVisit = _isCall && _choice == kGosuSiteVisitConfirmed;
    final title = _isCall
        ? '$_round차 통화 기록'
        : sc != null
        ? '${sc.stage} 통화 기록'
        : _isVisitResult
        ? '방문 결과 기록 (방문일 ${formatSeoulMonthDayTime(_site.onsiteAt)})'
        : '접수취소 사유';
    final contentLabel = _isCall || sc != null
        ? '통화 내용'
        : _isVisitResult
        ? '메모${kGosuVisitNeedsReason.contains(_choice) ? ' (필수)' : ' (선택)'}'
        : '내용 (선택, 기타는 필수)';
    final hint =
        sc?.placeholder ??
        (_isVisitResult
            ? '예: 실측 끝, 체크시트 오늘 저녁 올림 / 고객 요청으로 다음 주로 미룸 / 현장 도착했는데 고객 부재'
            : null);
    final today = todayYmdSeoul();
    final quick = <(String, String)>[
      ('내일', addDaysToYmd(today, 1)),
      ('3일 뒤', addDaysToYmdSkippingWeekends(today, 3)),
      ('다음 주', nextMondayYmd(today)),
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in options)
                GosuChoiceChip(
                  label: o,
                  selected: _choice == o,
                  selectedColor: accent,
                  onSelected: (_) => setState(() {
                    _choice = o;
                    // 확인 통화는 고르면 내일을 기본 예정일로
                    if (sc != null && o != sc.giveup) {
                      _nextCallYmd ??= addDaysToYmd(todayYmdSeoul(), 1);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _content,
            minLines: 2,
            maxLines: 5,
            maxLength: 1000,
            decoration: InputDecoration(
              labelText: contentLabel,
              hintText: hint,
              hintMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
          ),
          if (isVisit || _isResched) ...[
            const SizedBox(height: 4),
            OutlinedButton.icon(
              onPressed: _pickVisit,
              icon: const Icon(Icons.event_rounded),
              label: Text(
                _visitAt == null
                    ? (_isResched ? '새 방문 일시 (필수)' : '방문 일시 (선택)')
                    : '${_isResched ? '새 방문' : '방문'} ${_visitLabel(_visitAt!)}',
              ),
            ),
          ],
          if (_isResched) ...[
            const SizedBox(height: 4),
            _gosuAction(context, '고수 작업자 화면에서 방문일을 새 날짜로 바꿔 주세요', accent),
          ],
          if (_isVisitResult && _choice == kGosuVisitDone) ...[
            const SizedBox(height: 4),
            Text(
              '체크시트를 고수에 올리면 다음 동기화 때 ⑤ 입찰진행중으로 넘어갑니다. 방문 다음 날까지 체크시트가 없으면 멈춘 건으로 표시됩니다.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
          ],
          if (_choseGiveup) ...[
            const SizedBox(height: 4),
            _gosuAction(
              context,
              '고수에서 접수취소하고 취소 내용을 적어 주세요. 취소 처리 전까지는 멈춘 건으로 표시됩니다.',
              scheme.error,
            ),
          ],
          if (_needsNextCall) ...[
            const SizedBox(height: 10),
            Text(
              sc != null ? '다음 확인 통화 예정일' : '${_round + 1}차 통화 예정일',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in quick)
                  ChoiceChip(
                    label: Text(q.$1),
                    selected: _nextCallYmd == q.$2,
                    onSelected: (_) => setState(() => _nextCallYmd = q.$2),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_rounded, size: 16),
                  label: Text(
                    _nextCallYmd == null ||
                            quick.any((q) => q.$2 == _nextCallYmd)
                        ? '날짜 선택'
                        : formatSeoulDate(_nextCallYmd),
                  ),
                  onPressed: _pickNextDate,
                ),
              ],
            ),
            if (_nextCallYmd != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '예정 ${formatSeoulDate(_nextCallYmd)} (${formatDayOffsetFromTodayKo(_nextCallYmd!)})',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
          if (_formError != null) ...[
            const SizedBox(height: 8),
            Text(_formError!, style: TextStyle(color: scheme.error)),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving || !_followupsReady ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Text(
                _saving
                    ? '저장 중…'
                    : _followupsReady
                    ? '저장'
                    : _loading
                    ? '이력 불러오는 중…'
                    : '이력을 불러온 뒤 저장할 수 있습니다',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

/// 푸시처럼 id 만 있을 때: 불러온 뒤 상세를 보여 준다.
class GosuSiteDetailLoader extends ConsumerWidget {
  const GosuSiteDetailLoader({super.key, required this.gosuId});

  final String gosuId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<GosuSite?>(
      future: ref.read(gosuSitesRepositoryProvider).fetchSite(gosuId),
      builder: (context, snap) {
        final site = snap.data;
        if (site != null) return GosuSiteDetailScreen(initial: site);
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            title: const Text('홈페이지 문의'),
            backgroundColor: AppTokens.gosuAccent(scheme),
            foregroundColor: Colors.white,
            titleTextStyle: Theme.of(
              context,
            ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
          ),
          body: Center(
            child: snap.connectionState != ConnectionState.done
                ? const CircularProgressIndicator()
                : Text(
                    snap.hasError
                        ? koreanErrorMessage(snap.error!)
                        : '문의를 찾을 수 없습니다.',
                  ),
          ),
        );
      },
    );
  }
}
