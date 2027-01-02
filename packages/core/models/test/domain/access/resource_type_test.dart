import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  test('a type is spelled as the server spells it', () {
    expect(ResourceType.systemSetting.wireName, 'SystemSetting');
    expect(ResourceType.serverLog.wireName, 'ServerLog');
    expect(ResourceType.defaultHomeLayout.wireName, 'DefaultHomeLayout');
  });
}
