import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/share/shared_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SharedPage', () {
    test('an event opens at its detail', () {
      expect(
        const SharedEvent('e 1').location,
        AppRoutes.eventDetailOf('e 1'),
      );
    });

    test('a game opens at its page', () {
      expect(const SharedGame('g 1').location, AppRoutes.gameDetailOf('g 1'));
    });

    test('pages are equal by kind and id', () {
      expect(const SharedEvent('x'), const SharedEvent('x'));
      expect(const SharedEvent('x').hashCode, const SharedEvent('x').hashCode);
      expect(const SharedGame('x'), const SharedGame('x'));
      expect(const SharedEvent('x'), isNot(const SharedGame('x')));
      expect(const SharedEvent('x'), isNot(const SharedEvent('y')));
    });

    test('toString leaves the id out', () {
      expect(const SharedEvent('secret-id').toString(), 'SharedEvent');
      expect(const SharedGame('secret-id').toString(), 'SharedGame');
    });
  });

  group('sharedPageOf', () {
    SharedPage? of(String location) => sharedPageOf(Uri.parse(location));

    test('reads an event link', () {
      expect(of('/server/s1/event/e1'), const SharedEvent('e1'));
    });

    test('reads a game link', () {
      expect(of('/server/s1/game/g1'), const SharedGame('g1'));
    });

    test('decodes the id', () {
      expect(of('/server/s1/event/a%20b'), const SharedEvent('a b'));
      expect(of('/server/s1/game/a%2Fb'), const SharedGame('a/b'));
    });

    test('ignores the query', () {
      expect(
        of('/server/s1/event/e1?tab=pool&date=o-1'),
        const SharedEvent('e1'),
      );
      expect(
        of('/server/s1/game/g1?address=https%3A%2F%2Fbge.example'),
        const SharedGame('g1'),
      );
    });

    for (final location in const [
      '/server/s1/event/e1/rsvp/tok',
      '/server/s1/household/h1/invite/tok',
      '/server/s1/collection/u1',
      '/events/e1',
      '/games/g1',
      '/server/%FF/game/g1',
      '/server/s1/game/%FF',
      '/server//event/e1',
      '/server/s1/event/',
      '/server/s1/event',
      '/server/s1/event/e1/',
      '/',
      '',
    ]) {
      test('gives nothing for "$location"', () {
        expect(of(location), isNull);
      });
    }
  });
}
