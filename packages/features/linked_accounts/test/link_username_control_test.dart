import 'package:flutter_test/flutter_test.dart';
import 'package:linked_accounts/linked_accounts.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';

void main() {
  const max = UpstreamAccountRemoteDataSource.maxUsernameLength;

  /// The control holding [username], with every check run.
  FormControl<String> holding(String username) =>
      linkUsernameControl()..value = username;

  group('linkUsernameControl (#1051)', () {
    test('a username is required', () {
      for (final empty in ['', '   ']) {
        final control = holding(empty);

        expect(control.invalid, isTrue, reason: '"$empty"');
        expect(
          control.hasError(ValidationMessage.required),
          isTrue,
          reason: '"$empty"',
        );
      }
      expect(linkUsernameControl().invalid, isTrue);
    });

    test('$max characters after trimming are the most it takes', () {
      expect(max, 64);
      expect(holding('a' * max).valid, isTrue);
      expect(holding('  ${'a' * max}  ').valid, isTrue);

      final long = holding('a' * (max + 1));
      expect(long.invalid, isTrue);
      expect(long.hasError(LinkUsernameErrors.tooLong), isTrue);
      expect(long.hasError(ValidationMessage.required), isFalse);
    });

    test('counts as the server does, one for an emoji', () {
      expect(holding('\u{1F3B2}' * max).valid, isTrue);
      expect(holding('\u{1F3B2}' * (max + 1)).invalid, isTrue);
    });

    test('a NUL character is refused', () {
      final control = holding('BG\u{0}Fan');

      expect(control.invalid, isTrue);
      expect(control.hasError(LinkUsernameErrors.nul), isTrue);
      expect(holding('BGFan').hasError(LinkUsernameErrors.nul), isFalse);
    });
  });
}
