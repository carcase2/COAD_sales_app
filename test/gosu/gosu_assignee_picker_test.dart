import 'package:coad_customer_calls/features/gosu_calls/gosu_assignee_picker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('담당자별 건수 — 여러 명은 각자, 빈 값은 미지정', () {
    final c = gosuAssigneeCounts(['홍길동', '홍길동, 김철수', null, '']);
    expect(c, {'전체': 4, '홍길동': 2, '김철수': 1, '미지정': 2});
  });

  test('담당자 일치', () {
    expect(gosuMatchesAssignee('홍길동/김철수', '김철수'), isTrue);
    expect(gosuMatchesAssignee('홍길동', '김철수'), isFalse);
    expect(gosuMatchesAssignee('', '미지정'), isTrue);
    expect(gosuMatchesAssignee('홍길동', null), isTrue);
    expect(gosuMatchesAssignee('홍길동', '전체'), isTrue);
  });

  test('기본 담당자 = 로그인 이름(건이 있을 때만)', () {
    final c = {'전체': 3, '홍길동': 2, '김철수': 1};
    expect(gosuDefaultAssignee('김철수', c), '김철수');
    expect(gosuDefaultAssignee('이영희', c), '전체');
    expect(gosuDefaultAssignee(null, c), '전체');
  });

  test('정렬 — 전체, 내 이름, 건수순, 미지정 마지막', () {
    final c = {'전체': 6, '미지정': 3, '홍길동': 2, '김철수': 1, '박': 2};
    expect(gosuSortedAssignees(c, '김철수'), ['전체', '김철수', '박', '홍길동', '미지정']);
  });
}
