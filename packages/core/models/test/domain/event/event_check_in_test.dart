import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('CheckInAttendee.name (#1302)', () {
    test('is the display name, else the username, else the guest name', () {
      const full = CheckInAttendee(
        id: 'a1',
        userId: 'u1',
        username: 'ana',
        displayName: 'Ana A',
      );
      expect(full.name, 'Ana A');
      expect(full.copyWith(displayName: null).name, 'ana');
      expect(const CheckInAttendee(id: 'a2', guestName: 'Gus').name, 'Gus');
    });

    test('is null where none of them holds anything', () {
      expect(const CheckInAttendee(id: 'a1').name, isNull);
      expect(const CheckInAttendee(id: 'a1', guestName: ' ').name, isNull);
    });
  });
}
