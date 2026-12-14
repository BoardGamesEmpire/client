import 'package:hydration/hydration.dart';
import 'package:test/test.dart';

void main() {
  late CachedListReads<int> reads;

  setUp(() => reads = CachedListReads<int>());

  Matcher showsRows(
    List<int> rows, {
    bool firstFill = false,
    bool refreshFailed = false,
  }) => isA<CachedListShowsRows<int>>()
      .having((s) => s.rows, 'rows', rows)
      .having((s) => s.firstFill, 'firstFill', firstFill)
      .having((s) => s.refreshFailed, 'refreshFailed', refreshFailed);

  test('nothing read is loading', () {
    expect(reads.rows, isNull);
    expect(reads.show, isA<CachedListShowsLoading<int>>());
  });

  test('a failed read holds the error through a hydration update', () {
    reads
      ..failed()
      ..hydration = const Hydration(
        state: HydrationState.refreshed,
        everRefreshed: true,
      );

    expect(reads.show, isA<CachedListShowsError<int>>());
  });

  test('fresh rows clear a failed read', () {
    reads
      ..failed()
      ..rowsArrived([1]);

    expect(reads.readFailed, isFalse);
    expect(reads.show, showsRows([1]));
  });

  test('an ended stream after rows keeps the rows and returns false', () {
    reads.rowsArrived([1]);

    expect(reads.streamEnded(), isFalse);
    expect(reads.show, showsRows([1]));
    expect(reads.ended, isTrue);
    expect(reads.canResubscribe, isFalse);
  });

  test('an ended stream with nothing read holds the error for good', () {
    expect(reads.streamEnded(), isTrue);

    expect(reads.show, isA<CachedListShowsError<int>>());
    expect(reads.canResubscribe, isFalse);

    reads.hydration = const Hydration(
      state: HydrationState.refreshed,
      everRefreshed: true,
    );
    expect(reads.show, isA<CachedListShowsError<int>>());
  });

  test('a failed read on an open stream may resubscribe', () {
    reads.failed();

    expect(reads.canResubscribe, isTrue);
  });

  test('an empty list during the first fill is loading, and once a pass '
      'landed it is rows', () {
    reads
      ..rowsArrived(const [])
      ..hydration = const Hydration(state: HydrationState.running);
    expect(reads.show, isA<CachedListShowsLoading<int>>());

    reads.hydration = const Hydration(
      state: HydrationState.running,
      everRefreshed: true,
    );
    expect(reads.show, showsRows(const []));
  });

  test('rows during the first fill say firstFill', () {
    reads
      ..rowsArrived([1])
      ..hydration = const Hydration(state: HydrationState.running);

    expect(reads.show, showsRows([1], firstFill: true));
  });

  test("refreshFailed is the last pass's", () {
    reads
      ..rowsArrived([1])
      ..hydration = const Hydration(lastPassFailed: true);

    expect(reads.show, showsRows([1], refreshFailed: true));
  });
}
