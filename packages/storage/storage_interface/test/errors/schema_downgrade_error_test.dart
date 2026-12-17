import 'package:storage_interface/storage_interface.dart';
import 'package:test/test.dart';

void main() {
  group('SchemaDowngradeError', () {
    test('exposes the on-disk and supported versions', () {
      const error = SchemaDowngradeError(onDisk: 3, supported: 2);
      expect(error.onDisk, 3);
      expect(error.supported, 2);
    });

    test('is an Exception', () {
      expect(
        const SchemaDowngradeError(onDisk: 2, supported: 1),
        isA<Exception>(),
      );
    });

    test('toString names both versions', () {
      const error = SchemaDowngradeError(onDisk: 5, supported: 3);
      expect(error.toString(), allOf(contains('5'), contains('3')));
    });

    group('tryParse', () {
      test('reads back what toString wrote', () {
        const error = SchemaDowngradeError(onDisk: 28, supported: 27);

        final parsed = SchemaDowngradeError.tryParse(error.toString());

        expect(parsed, isNotNull);
        expect(parsed!.onDisk, error.onDisk);
        expect(parsed.supported, error.supported);
      });

      test('finds the error inside longer text', () {
        const error = SchemaDowngradeError(onDisk: 9, supported: 4);

        final parsed = SchemaDowngradeError.tryParse(
          'DriftRemoteException($error)',
        );

        expect(parsed?.onDisk, 9);
        expect(parsed?.supported, 4);
      });

      test('gives null for unrelated text', () {
        expect(SchemaDowngradeError.tryParse(''), isNull);
        expect(
          SchemaDowngradeError.tryParse('SqliteException(1): boom'),
          isNull,
        );
        expect(
          SchemaDowngradeError.tryParse(
            'SchemaDowngradeError: on-disk schema vX is newer than the '
            'supported schema v2; refusing to open.',
          ),
          isNull,
        );
      });

      test('gives null for versions that are not a downgrade', () {
        expect(
          SchemaDowngradeError.tryParse(
            'SchemaDowngradeError: on-disk schema v2 is newer than the '
            'supported schema v3; refusing to open.',
          ),
          isNull,
        );
      });
    });
  });
}
