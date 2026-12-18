import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  const row = DataGateway(
    id: 'dg_1',
    name: 'BGG',
    connectionUrl: 'bgg.internal',
    connectionPort: 50051,
    enabled: true,
    authType: DataGatewayAuthType.none,
    description: 'The BGG bridge',
  );

  group('DataGatewayChanges.heldBy', () {
    test('compares only what was changed, trimmed, and an empty description '
        'matches none (#566)', () {
      // A field that wasn't changed isn't compared, so a row that differs in
      // it still holds the change.
      expect(
        const DataGatewayChanges(connectionPort: 50051).heldBy(
          row.copyWith(connectionUrl: 'elsewhere', description: 'Other'),
        ),
        isTrue,
      );
      expect(
        const DataGatewayChanges(connectionPort: 50060).heldBy(row),
        isFalse,
      );

      // Text is compared trimmed, as `between` reads the row.
      expect(
        const DataGatewayChanges(
          name: 'BGG',
          connectionUrl: 'bgg.internal',
        ).heldBy(row.copyWith(name: ' BGG ', connectionUrl: 'bgg.internal ')),
        isTrue,
      );
      expect(
        const DataGatewayChanges(name: 'BGG 2').heldBy(row),
        isFalse,
      );
      expect(
        const DataGatewayChanges(connectionUrl: 'other').heldBy(row),
        isFalse,
      );

      // An empty description is a cleared one: it matches a row with none.
      const cleared = DataGatewayChanges(description: '');
      expect(cleared.heldBy(row.copyWith(description: null)), isTrue);
      expect(cleared.heldBy(row.copyWith(description: '  ')), isTrue);
      expect(cleared.heldBy(row), isFalse);
      expect(
        const DataGatewayChanges(
          description: 'The BGG bridge',
        ).heldBy(row.copyWith(description: ' The BGG bridge ')),
        isTrue,
      );
    });
  });
}
