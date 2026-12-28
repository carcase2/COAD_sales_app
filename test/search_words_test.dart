import 'package:coad_customer_calls/core/utils/search_words.dart';
import 'package:coad_customer_calls/core/widgets/search_highlight_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('법인 표기를 떼고 단어로 나눈다', () {
    expect(searchQueryWords('주식회사 코아드 김철수'), ['코아드', '김철수']);
    expect(searchQueryWords('(주)코아드'), ['코아드']);
    expect(searchQueryWords('(주)  ㈜'), isEmpty);
  });

  test('번호로 보는 단어는 숫자·하이픈만', () {
    expect(searchWordDigits('010-1234'), '0101234');
    expect(searchWordDigits('가산동1234'), '');
    expect(searchWordDigits('12'), '');
  });

  test('명함 검색 조건', () {
    expect(businessCardSearchOr('㈜코아드'), 'search_text.ilike.%코아드%');
    expect(
      businessCardSearchOr('코아드 김철수', memoIds: ['a', 'b']),
      'and(search_text.ilike.%코아드%,search_text.ilike.%김철수%),id.in.(a,b)',
    );
    expect(
      businessCardSearchOr('홍 010-1234'),
      'and(search_text.ilike.%홍%,or(search_text.ilike.%010-1234%,'
      'mobile_phone.ilike.%0101234%,office_phone.ilike.%0101234%,'
      'fax_phone.ilike.%0101234%,address.ilike.%010-1234%))',
    );
    expect(businessCardSearchOr('(주)'), isNull);
  });

  test('형광펜도 법인 표기를 건너뛴다', () {
    expect(searchHighlightRanges('코아드', '주식회사 코아드'), [(0, 3)]);
  });
}
