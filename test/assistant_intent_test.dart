import 'package:coad_customer_calls/features/assistant/assistant_intent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AssistantIntent parse(String q) {
    final intent = parseAssistantQueryLocally(q);
    expect(intent, isNotNull, reason: q);
    return intent!;
  }

  group('parseAssistantQueryLocally', () {
    test('오늘 미통화', () {
      final i = parse('오늘 미통화 보여줘');
      expect(i.tool, AssistantTool.salesUncalled);
      expect(i.args['scope'], 'today');
      expect(i.args['mine_only'], false);
    });

    test('내 미통화는 처리할 미통화 + 내 건', () {
      final i = parse('내 미통화');
      expect(i.tool, AssistantTool.salesUncalled);
      expect(i.args['scope'], 'pending');
      expect(i.args['mine_only'], true);
    });

    test('"내일" 의 내는 내 담당이 아니다', () {
      final i = parse('내일 팔로우 알려줘');
      expect(i.tool, AssistantTool.salesFollow);
      expect(i.args['when'], 'tomorrow');
      expect(i.args['mine_only'], false);
    });

    test('지연 팔로우', () {
      final i = parse('지연된 팔로우');
      expect(i.tool, AssistantTool.salesFollow);
      expect(i.args['when'], 'overdue');
    });

    test('오늘 팔로우', () {
      expect(parse('오늘 팔로우').args['when'], 'today');
    });

    test('명함 찾기는 검색어만 남긴다', () {
      final i = parse('김철수 명함 찾아줘');
      expect(i.tool, AssistantTool.searchBusinessCards);
      expect(i.args['query'], '김철수');
    });

    test('명함 번호 찾기', () {
      final i = parse('명함 010-1234-5678 찾아줘');
      expect(i.tool, AssistantTool.searchBusinessCards);
      expect(i.args['query'], '010-1234-5678');
    });

    test('고수 접수중', () {
      expect(parse('자동문의고수 접수중').tool, AssistantTool.gosuReceiving);
    });

    test('고수 지연 팔로업', () {
      final i = parse('고수 팔로업 밀린 거');
      expect(i.tool, AssistantTool.gosuFollow);
      expect(i.args['when'], 'overdue');
    });

    test('A/S 접수', () {
      final i = parse('A/S 접수 보여줘');
      expect(i.tool, AssistantTool.asReceptions);
      expect(i.args['filter'], 'pending');
      expect(parse('오늘 에이에스 접수').args['filter'], 'today');
    });

    test('오늘 접수', () {
      expect(parse('오늘 접수 목록').tool, AssistantTool.salesReceptions);
    });

    test('체크시트는 현장명만 남긴다', () {
      final i = parse('삼성빌딩 현장 체크시트 찾아줘');
      expect(i.tool, AssistantTool.searchChecksheets);
      expect(i.args['query'], '삼성빌딩');
    });

    test('사업자등록증', () {
      final i = parse('코아드 사업자등록증');
      expect(i.tool, AssistantTool.searchBusinessLicenses);
      expect(i.args['query'], '코아드');
    });

    test('세금계산서 발급요청', () {
      final i = parse('대한건설 세금계산서 발급요청');
      expect(i.tool, AssistantTool.searchIssuanceRequests);
      expect(i.args['domain'], 'tax_invoice');
      expect(i.args['query'], '대한건설');
    });

    test('계약 요청', () {
      final i = parse('한빛 계약서 요청');
      expect(i.tool, AssistantTool.searchContractRequests);
      expect(i.args['query'], '한빛');
    });

    test('모르는 질문은 null', () {
      expect(parseAssistantQueryLocally('점심 뭐 먹지'), isNull);
      expect(parseAssistantQueryLocally('   '), isNull);
    });
  });

  test('도구 이름은 Edge Function 과 같다', () {
    final i = AssistantIntent.fromToolCall('sales_follow', {
      'when': 'overdue',
      'date': null,
      'mine_only': true,
    });
    expect(i?.tool, AssistantTool.salesFollow);
    expect(i?.flag('mine_only'), true);
    expect(i?.str('date'), isNull);
    expect(AssistantIntent.fromToolCall('nope', const {}), isNull);
  });
}
