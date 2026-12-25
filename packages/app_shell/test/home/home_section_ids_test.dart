import 'package:app_shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the id of an added shelf (#1481)', () {
    /// The server's pattern for the app's own ids, and its longest.
    final serverPattern = RegExp(r'^core\.[a-z][a-z0-9_-]*$');

    test('is one the server takes', () {
      for (var n = 0; n < 50; n++) {
        final id = HomeSectionIds.newShelfId();

        expect(id, matches(serverPattern));
        expect(id.length, lessThanOrEqualTo(128));
        expect(id, startsWith('core.shelf_'));
        expect(HomeSectionIds.isAddedShelf(id), isTrue);
      }
    });

    test('is new each time', () {
      expect(
        HomeSectionIds.newShelfId(),
        isNot(HomeSectionIds.newShelfId()),
      );
    });

    test('no built-in section is an added shelf', () {
      for (final id in HomeSectionIds.defaultOrder) {
        expect(HomeSectionIds.isAddedShelf(id), isFalse);
      }
      expect(HomeSectionIds.isAddedShelf('plugin.x.shelf_1'), isFalse);
    });

    test('a user adds up to 10', () {
      expect(HomeSectionIds.maxAddedShelves, 10);
    });
  });
}
