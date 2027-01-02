import 'package:flutter_test/flutter_test.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';

void main() {
  test('a pointer escapes the two characters that would split it', () {
    expect(settingPointer(const []), '');
    expect(settingPointer(const ['a', 'b']), '/a/b');
    expect(settingPointer(const ['a/b', '~c', '~1']), '/a~1b/~0c/~01');
  });
}
