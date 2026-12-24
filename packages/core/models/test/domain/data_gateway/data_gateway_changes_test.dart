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

  // A plugin's row has no address, port or auth type (#962).
  const pluginRow = DataGateway(
    id: 'dg_2',
    name: 'Steam',
    connectionUrl: null,
    connectionPort: null,
    enabled: true,
    authType: null,
    pluginId: 'p1',
    description: 'The Steam plugin',
  );

  group("a plugin's row (#962)", () {
    test('is told apart by its plugin', () {
      expect(pluginRow.isFromPlugin, isTrue);
      expect(row.isFromPlugin, isFalse);
    });

    test('cannot be diffed against the add and edit values: its missing '
        'address would read as one to send', () {
      expect(
        () => DataGatewayChanges.between(
          pluginRow,
          const DataGatewayInput(
            name: 'Steam',
            connectionUrl: 'steam.internal',
            connectionPort: 50051,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('holds no address or port that was set, and holds a name', () {
      expect(
        const DataGatewayChanges(connectionUrl: 'x').heldBy(pluginRow),
        isFalse,
      );
      expect(
        const DataGatewayChanges(connectionPort: 50051).heldBy(pluginRow),
        isFalse,
      );
      expect(
        DataGatewayChanges(name: pluginRow.name).heldBy(pluginRow),
        isTrue,
      );
    });

    test('detailsBetween changes only the name and description', () {
      expect(
        DataGatewayChanges.detailsBetween(
          pluginRow,
          name: 'Steam 2',
          description: '',
        ),
        const DataGatewayChanges(name: 'Steam 2', description: ''),
      );
      // Compared trimmed, as `between` reads the row.
      expect(
        DataGatewayChanges.detailsBetween(
          pluginRow.copyWith(
            name: ' Steam ',
            description: 'The Steam plugin ',
          ),
          name: 'Steam',
          description: 'The Steam plugin',
        ).isEmpty,
        isTrue,
      );
    });
  });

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
