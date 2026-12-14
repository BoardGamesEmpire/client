import 'package:hydration/hydration.dart';
import 'package:network_interface/network_interface.dart';
import 'package:test/test.dart';

PaginationMeta _meta({
  required int total,
  required int totalPages,
  int page = 1,
  int limit = 50,
}) => PaginationMeta(
  page: page,
  limit: limit,
  total: total,
  totalPages: totalPages,
  hasMore: false,
);

void main() {
  group('judgeWholeList', () {
    test('a page 1 that counts one page and sent every row is whole', () {
      expect(
        judgeWholeList(_meta(total: 3, totalPages: 1), 3),
        WholeListVerdict.whole,
      );
    });

    test('an empty list that counts no page is whole', () {
      expect(
        judgeWholeList(_meta(total: 0, totalPages: 0), 0),
        WholeListVerdict.whole,
      );
    });

    test('a page numbered as another contradicts itself', () {
      expect(
        judgeWholeList(_meta(page: 2, total: 3, totalPages: 1), 3),
        WholeListVerdict.contradicts,
      );
    });

    test('a count of other than one page contradicts itself', () {
      expect(
        judgeWholeList(_meta(total: 3, totalPages: 2), 3),
        WholeListVerdict.contradicts,
      );
      expect(
        judgeWholeList(_meta(total: 0, totalPages: 1), 0),
        WholeListVerdict.contradicts,
      );
    });

    test('a count above one page contradicts itself', () {
      expect(
        judgeWholeList(_meta(limit: 2, total: 3, totalPages: 1), 2),
        WholeListVerdict.contradicts,
      );
    });

    test('more rows than it counts contradicts itself', () {
      expect(
        judgeWholeList(_meta(total: 1, totalPages: 1), 2),
        WholeListVerdict.contradicts,
      );
    });

    test('fewer rows than it counts is short', () {
      expect(
        judgeWholeList(_meta(total: 3, totalPages: 1), 2),
        WholeListVerdict.short,
      );
    });
  });
}
