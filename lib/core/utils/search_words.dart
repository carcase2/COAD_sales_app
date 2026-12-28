/// 검색에서 없는 셈 치는 법인 표기 (인트라넷 `searchHighlight.ts` 와 같은 목록).
const _corpMarks = ['주식회사', '유한회사', '(주)', '(유)', '㈜', '㈲'];

/// 검색어를 단어로 나눈다. 법인 표기는 떼므로 「주식회사 코아드」로도 「(주)코아드」를 찾는다.
/// 법인 표기만 친 검색어는 빈 목록이 된다.
List<String> searchQueryWords(String query) {
  var q = query;
  for (final mark in _corpMarks) {
    q = q.replaceAll(mark, ' ');
  }
  return q
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList(growable: false);
}

/// 숫자·하이픈만으로 된 단어(숫자 3자리 이상)의 숫자. 아니면 빈 문자열.
/// 「가산동1234」처럼 글자가 섞인 단어의 숫자는 전화번호로 보지 않는다.
String searchWordDigits(String word) {
  if (!RegExp(r'^[\d\-.()+]+$').hasMatch(word)) return '';
  final digits = word.replaceAll(RegExp(r'\D'), '');
  return digits.length >= 3 ? digits : '';
}

/// 명함 검색 조건(PostgREST `or` 식). 단어가 모두 들어 있어야 하고, [memoIds] 는 따로 더한다.
/// 찾을 단어가 없으면 null.
String? businessCardSearchOr(
  String query, {
  List<String> memoIds = const [],
}) {
  final words = searchQueryWords(query.replaceAll(RegExp(r'[,%]'), ' '))
      // or 식을 깨는 괄호는 뺀다.
      .map((w) => w.replaceAll(RegExp(r'[()]'), ''))
      .where((w) => w.isNotEmpty)
      .toList(growable: false);
  if (words.isEmpty) return null;

  List<String> conditions(String w) {
    final digits = searchWordDigits(w);
    return [
      'search_text.ilike.%$w%',
      if (digits.isNotEmpty) ...[
        'mobile_phone.ilike.%$digits%',
        'office_phone.ilike.%$digits%',
        'fax_phone.ilike.%$digits%',
        'address.ilike.%$w%',
      ],
    ];
  }

  final String text;
  if (words.length == 1) {
    text = conditions(words.first).join(',');
  } else {
    final each = [
      for (final w in words)
        if (conditions(w) case final c)
          c.length == 1 ? c.first : 'or(${c.join(',')})',
    ];
    text = 'and(${each.join(',')})';
  }
  return memoIds.isEmpty ? text : '$text,id.in.(${memoIds.join(',')})';
}
