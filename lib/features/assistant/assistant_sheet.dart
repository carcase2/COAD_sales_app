import 'dart:async';

import 'package:coad_customer_calls/core/network/api_exception.dart';
import 'package:coad_customer_calls/features/assistant/assistant_intent.dart';
import 'package:coad_customer_calls/features/assistant/assistant_runner.dart';
import 'package:coad_customer_calls/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// 홈 AI 버튼 — 말이나 글로 물으면 앱 데이터를 찾아 보여 준다.
Future<void> showAssistantSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const AssistantSheet(),
  );
}

/// 홈 AI 버튼(FAB)에 가리지 않도록 홈 목록 아래에 두는 여백.
const double kHomeAiFabClearance = 88;

const kAssistantExamples = [
  '오늘 미통화 보여줘',
  '지연 팔로우',
  '오늘 팔로우',
  '고수 접수중',
  'A/S 접수',
  '명함 찾아줘',
  '체크시트 찾아줘',
  '세금계산서 발급요청',
];

class AssistantSheet extends ConsumerStatefulWidget {
  const AssistantSheet({super.key});

  @override
  ConsumerState<AssistantSheet> createState() => _AssistantSheetState();
}

class _AssistantSheetState extends ConsumerState<AssistantSheet> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _speech = SpeechToText();
  bool _speechReady = false;
  bool _listening = false;

  bool _busy = false;
  String? _asked;
  AssistantAnswer? _answer;
  String? _error;
  bool _usedFallback = false;

  /// 늦게 온 응답이 새 질문 결과를 덮지 않게.
  int _seq = 0;

  @override
  void dispose() {
    unawaited(_speech.cancel());
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _ask(String raw) async {
    final query = raw.trim();
    if (query.isEmpty || _busy) return;
    _focus.unfocus();
    if (_listening) await _stopListening();
    if (!mounted) return;
    final seq = ++_seq;
    setState(() {
      _busy = true;
      _asked = query;
      _answer = null;
      _error = null;
      _usedFallback = false;
    });

    try {
      final user = ref.read(authControllerProvider);
      AssistantIntent? intent;
      String reply = '';
      var fallback = false;
      try {
        final plan = await ref
            .read(assistantRepositoryProvider)
            .plan(userId: user?.id ?? '', query: query);
        intent = plan.intent;
        reply = plan.reply;
      } on ApiException {
        // AI 를 못 쓰면 앱 안 규칙으로라도 찾는다.
        intent = parseAssistantQueryLocally(query);
        fallback = true;
        if (intent == null) rethrow;
      }

      if (intent == null) {
        if (!mounted || seq != _seq) return;
        setState(() {
          _answer = AssistantAnswer(
            title: '이렇게 물어보세요',
            message: reply.isNotEmpty
                ? reply
                : '미통화 · 팔로우 · 접수 · 명함 · 고수 · A/S · 체크시트 · 사업자등록증 · 계약 요청 · 발급 요청을 찾아 드려요.',
          );
        });
        return;
      }

      final answer = await AssistantRunner(ref).run(intent);
      if (!mounted || seq != _seq) return;
      setState(() {
        _answer = answer;
        _usedFallback = fallback;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() => _error = '찾지 못했습니다. 잠시 후 다시 해 주세요.');
    } finally {
      if (mounted && seq == _seq) setState(() => _busy = false);
    }
  }

  // ── 음성 ──────────────────────────────────────────────

  Future<void> _toggleListening() async {
    if (_listening) {
      await _stopListening();
      return;
    }
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(
          onStatus: _onSpeechStatus,
          onError: _onSpeechError,
        );
      } catch (_) {
        _speechReady = false;
      }
      if (!mounted) return;
      // SpeechToText 는 앱에 하나뿐이라, 두 번째부터는 initialize 가 처음 연 시트의
      // 콜백을 그대로 쓴다 — 지금 시트로 바꿔 끼운다.
      _speech.statusListener = _onSpeechStatus;
      _speech.errorListener = _onSpeechError;
    }
    if (!_speechReady) {
      _snack('음성 인식을 쓸 수 없습니다. 설정에서 마이크·음성 인식 권한을 켜 주세요.');
      return;
    }
    _controller.clear();
    setState(() => _listening = true);
    try {
      await _speech.listen(
        onResult: _onSpeech,
        listenOptions: SpeechListenOptions(
          localeId: 'ko_KR',
          partialResults: true,
          listenFor: const Duration(seconds: 20),
          pauseFor: const Duration(seconds: 3),
          cancelOnError: true,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _listening = false);
      _snack('음성 인식을 시작하지 못했습니다. 다시 눌러 주세요.');
    }
  }

  void _onSpeechStatus(String status) {
    if (!mounted) return;
    if (status == SpeechToText.doneStatus ||
        status == SpeechToText.notListeningStatus) {
      setState(() => _listening = false);
    }
  }

  void _onSpeechError(SpeechRecognitionError _) {
    if (mounted) setState(() => _listening = false);
  }

  void _onSpeech(SpeechRecognitionResult result) {
    if (!mounted) return;
    final words = result.recognizedWords;
    _controller.value = TextEditingValue(
      text: words,
      selection: TextSelection.collapsed(offset: words.length),
    );
    if (result.finalResult) {
      setState(() => _listening = false);
      unawaited(_ask(words));
    }
  }

  Future<void> _stopListening() async {
    await _speech.stop();
    if (mounted) setState(() => _listening = false);
  }

  void _snack(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _open(WidgetBuilder page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: page));
  }

  // ── 화면 ──────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 키보드가 열리면 키보드 높이만큼, 닫혀 있으면 안드로이드 하단 버튼(◁ ○ ▢)·
    // 제스처 바 높이만큼 띄운다. 시트는 useSafeArea 여도 아래쪽은 비워 주지 않아
    // 입력칸과 마이크 버튼이 하단 버튼에 가려졌다.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final systemBar = MediaQuery.viewPaddingOf(context).bottom;
    final bottomInset = keyboard > 0 ? keyboard : systemBar;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text(
                    'AI 비서',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '닫기',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildBody(scheme)),
            const Divider(height: 1),
            _buildInput(scheme),
          ],
        ),
      ),
    );
  }

  Widget _buildInput(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              textInputAction: TextInputAction.search,
              onSubmitted: _ask,
              enabled: !_busy,
              decoration: InputDecoration(
                hintText: _listening ? '듣고 있어요… 말씀하세요' : '무엇을 찾을까요?',
                filled: true,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: IconButton(
                  tooltip: '보내기',
                  icon: const Icon(Icons.send_rounded),
                  onPressed: _busy ? null : () => _ask(_controller.text),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 56,
            height: 56,
            child: FilledButton(
              onPressed: _busy ? null : _toggleListening,
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
                backgroundColor: _listening ? scheme.error : scheme.primary,
              ),
              child: Icon(
                _listening ? Icons.stop_rounded : Icons.mic_rounded,
                size: 28,
                semanticLabel: _listening ? '듣기 멈춤' : '말로 묻기',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ColorScheme scheme) {
    final text = Theme.of(context).textTheme;
    if (_busy) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text('"$_asked" 찾는 중…', style: text.bodyMedium),
          ],
        ),
      );
    }

    final error = _error;
    if (error != null) {
      return _Hint(
        asked: _asked,
        children: [
          Text(error, style: text.bodyLarge?.copyWith(color: scheme.error)),
          const SizedBox(height: 16),
          _examples(),
        ],
      );
    }

    final answer = _answer;
    if (answer == null) {
      return _Hint(
        children: [
          Text('마이크를 누르고 말하거나 글로 물어보세요.', style: text.bodyLarge),
          const SizedBox(height: 12),
          _examples(),
        ],
      );
    }

    final shown = answer.items.take(kAssistantMaxItems).toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Text(
            '"$_asked"',
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  answer.title,
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (answer.openAll != null)
                TextButton.icon(
                  onPressed: () => _open(answer.openAll!),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(answer.openAllLabel),
                ),
            ],
          ),
        ),
        if (_usedFallback)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'AI 연결이 안 돼 기본 검색으로 찾았어요.',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        if (answer.message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Text(answer.message!, style: text.bodyLarge),
          ),
        if (answer.message == null && shown.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text('해당하는 건이 없습니다.', style: text.bodyLarge),
          ),
        for (final item in shown)
          ListTile(
            leading: Icon(item.icon, color: scheme.primary),
            title: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: item.subtitle.isEmpty
                ? null
                : Text(
                    item.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open(item.page),
          ),
        if (answer.items.length > shown.length)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              '${shown.length}건까지 보여요. 나머지는 목록 화면에서 보세요.',
              style: text.bodySmall,
            ),
          ),
      ],
    );
  }

  Widget _examples() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final e in kAssistantExamples)
          ActionChip(
            label: Text(e),
            onPressed: () {
              if (e.endsWith('찾아줘')) {
                // 누구·어느 현장인지 이어서 말하거나 쓰게 한다.
                _controller.text = '$e ';
                _controller.selection = TextSelection.collapsed(
                  offset: _controller.text.length,
                );
                _focus.requestFocus();
                return;
              }
              _controller.text = e;
              unawaited(_ask(e));
            },
          ),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.children, this.asked});

  final List<Widget> children;
  final String? asked;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      children: [
        if (asked != null) ...[
          Text(
            '"$asked"',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
        ],
        ...children,
      ],
    );
  }
}
