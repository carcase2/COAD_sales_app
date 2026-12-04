/// AI 비서가 고른 조회 하나.
///
/// 이름은 Edge Function `ai-assistant` 의 도구 이름과 같다.
/// Claude 가 답하지 못할 때(키 없음·오프라인)는 [parseAssistantQueryLocally] 가 대신 고른다.
library;

enum AssistantTool {
  salesUncalled('sales_uncalled'),
  salesFollow('sales_follow'),
  salesReceptions('sales_receptions'),
  searchSalesCalls('search_sales_calls'),
  searchBusinessCards('search_business_cards'),
  gosuReceiving('gosu_receiving'),
  gosuFollow('gosu_follow'),
  asReceptions('as_receptions'),
  searchChecksheets('search_checksheets'),
  searchBusinessLicenses('search_business_licenses'),
  searchContractRequests('search_contract_requests'),
  searchIssuanceRequests('search_issuance_requests');

  const AssistantTool(this.wireName);

  final String wireName;

  static AssistantTool? fromWire(String? name) {
    for (final t in values) {
      if (t.wireName == name) return t;
    }
    return null;
  }
}

class AssistantIntent {
  const AssistantIntent(this.tool, [this.args = const {}]);

  final AssistantTool tool;
  final Map<String, dynamic> args;

  String? str(String key) {
    final v = args[key];
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  bool flag(String key) => args[key] == true;

  int? integer(String key) {
    final v = args[key];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '');
  }

  static AssistantIntent? fromToolCall(String? name, Object? input) {
    final tool = AssistantTool.fromWire(name);
    if (tool == null) return null;
    final args = input is Map
        ? Map<String, dynamic>.from(input)
        : const <String, dynamic>{};
    return AssistantIntent(tool, args);
  }

  @override
  String toString() => '${tool.wireName}$args';
}

/// 띄어쓰기·받아쓰기 흔들림을 줄인 비교용 문자열.
String _squash(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

bool _hasAny(String text, List<String> words) => words.any(text.contains);

/// 검색어만 남긴다 — "김철수 명함 찾아줘" → "김철수".
String assistantSearchTerm(String query) {
  var s = query;
  const noise = [
    '체크시트',
    '체크 시트',
    '현장',
    '사업자등록증',
    '사업자 등록증',
    '등록증',
    '사업자',
    '계약서',
    '계약',
    '세금계산서',
    '이행증권',
    '발급',
    '발행',
    '요청',
    '명함수첩',
    '명함',
    '연락처',
    '전화번호',
    '번호',
    '찾아줘',
    '찾아 줘',
    '찾아봐',
    '찾아',
    '검색해줘',
    '검색해 줘',
    '검색',
    '보여줘',
    '보여 줘',
    '알려줘',
    '알려 줘',
    '좀',
    '고객',
    '접수',
    '이력',
    '내역',
    '주세요',
    '해줘',
  ];
  for (final n in noise) {
    s = s.replaceAll(n, ' ');
  }
  s = s.replaceAll(RegExp(r'[?!.,~]'), ' ');
  // 조사 꼬리 정리 — "코아드의" → "코아드"
  s = s
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w.replaceFirst(RegExp(r'(의|을|를|이|가|은|는)$'), ''))
      .where((w) => w.isNotEmpty)
      .join(' ');
  return s.trim();
}

/// 규칙으로 고르기. 자주 쓰는 질문만 다루고, 모르면 null.
AssistantIntent? parseAssistantQueryLocally(String query) {
  final q = _squash(query);
  if (q.isEmpty) return null;
  // "내일·내역·내용" 의 '내' 는 '나' 가 아니다.
  final mine = _hasAny(q.replaceAll(RegExp('내(일|역|용|부)'), ''), const [
    '내',
    '나의',
    '제꺼',
    '제담당',
  ]);
  final today = _hasAny(q, const ['오늘', '금일']);

  if (_hasAny(q, const ['체크시트', '체크쉬트', '첵시트'])) {
    return AssistantIntent(AssistantTool.searchChecksheets, {
      'query': assistantSearchTerm(query),
      'year': null,
      'month': null,
    });
  }
  if (_hasAny(q, const ['사업자등록증', '등록증', '사업자번호'])) {
    return AssistantIntent(AssistantTool.searchBusinessLicenses, {
      'query': assistantSearchTerm(query),
    });
  }
  if (_hasAny(q, const ['세금계산서', '이행증권', '발급요청', '발행요청'])) {
    final domain = q.contains('세금계산서')
        ? 'tax_invoice'
        : (q.contains('이행증권') ? 'performance_bond' : 'all');
    return AssistantIntent(AssistantTool.searchIssuanceRequests, {
      'domain': domain,
      'query': assistantSearchTerm(query),
    });
  }
  if (q.contains('계약')) {
    return AssistantIntent(AssistantTool.searchContractRequests, {
      'query': assistantSearchTerm(query),
      'status': 'all',
    });
  }

  final isAs = _hasAny(q, const ['a/s', 'as', '에이에스', '고객지원', '하자', '수리']);
  final isGosu = _hasAny(q, const ['고수', '홈페이지문의']);
  final isCard = _hasAny(q, const ['명함', '연락처']);

  if (isAs) {
    if (today) {
      return const AssistantIntent(AssistantTool.asReceptions, {
        'filter': 'today',
      });
    }
    if (_hasAny(q, const ['미완료', '완료안', '진행', '현장'])) {
      return const AssistantIntent(AssistantTool.asReceptions, {
        'filter': 'incomplete',
      });
    }
    return const AssistantIntent(AssistantTool.asReceptions, {
      'filter': 'pending',
    });
  }

  if (isGosu) {
    if (_hasAny(q, const ['팔로', '후속', '예정', '지연', '밀린'])) {
      final overdue = _hasAny(q, const ['지연', '밀린', '지난', '놓친']);
      return AssistantIntent(AssistantTool.gosuFollow, {
        'when': overdue ? 'overdue' : 'awaiting',
      });
    }
    return const AssistantIntent(AssistantTool.gosuReceiving);
  }

  if (isCard) {
    final term = assistantSearchTerm(query);
    if (term.isEmpty) return null;
    return AssistantIntent(AssistantTool.searchBusinessCards, {'query': term});
  }

  if (q.contains('미통화')) {
    return AssistantIntent(AssistantTool.salesUncalled, {
      'scope': today ? 'today' : 'pending',
      'mine_only': mine,
    });
  }

  if (_hasAny(q, const ['팔로', '후속', '다음통화', '통화예정', '예정'])) {
    final String when;
    if (_hasAny(q, const ['지연', '밀린', '지난', '놓친', '연체'])) {
      when = 'overdue';
    } else if (q.contains('내일')) {
      when = 'tomorrow';
    } else if (_hasAny(q, const ['이번주', '금주'])) {
      when = 'this_week';
    } else {
      when = 'today';
    }
    return AssistantIntent(AssistantTool.salesFollow, {
      'when': when,
      'date': null,
      'mine_only': mine,
    });
  }

  if (q.contains('접수') && today) {
    return const AssistantIntent(AssistantTool.salesReceptions, {'date': null});
  }

  if (_hasAny(q, const ['찾아', '검색'])) {
    final term = assistantSearchTerm(query);
    if (term.isEmpty) return null;
    return AssistantIntent(AssistantTool.searchSalesCalls, {'query': term});
  }

  // 전화번호만 말한 경우
  final digits = q.replaceAll(RegExp(r'\D'), '');
  if (digits.length >= 7 && digits.length >= q.length - 3) {
    return AssistantIntent(AssistantTool.searchSalesCalls, {'query': digits});
  }
  return null;
}
