import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('OwnNamesPatch', () {
    test('is empty with no change', () {
      expect(const OwnNamesPatch().isEmpty, isTrue);
    });

    test('is not empty with either name set or cleared', () {
      for (final patch in const [
        OwnNamesPatch(firstName: SettingValue.set('Ada')),
        OwnNamesPatch(firstName: SettingValue.clear()),
        OwnNamesPatch(lastName: SettingValue.set('Lovelace')),
        OwnNamesPatch(lastName: SettingValue.clear()),
      ]) {
        expect(patch.isEmpty, isFalse, reason: '${patch.props}');
      }
    });

    test('compares by its changes', () {
      expect(
        const OwnNamesPatch(firstName: SettingValue.set('Ada')),
        const OwnNamesPatch(firstName: SettingValue.set('Ada')),
      );
      expect(
        const OwnNamesPatch(firstName: SettingValue.set('Ada')),
        isNot(const OwnNamesPatch(lastName: SettingValue.set('Ada'))),
      );
    });

    // Equatable prints props in debug builds, and a log keeps what it prints.
    test('prints no name', () {
      const patch = OwnNamesPatch(
        firstName: SettingValue.set('Ada'),
        lastName: SettingValue.set('Lovelace'),
      );
      expect('$patch', 'OwnNamesPatch');
    });
  });
}
