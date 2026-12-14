import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/trackers/bangumi_app_credentials.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('null until both the App ID and the App Secret are entered', () async {
    expect(await BangumiAppCredentials.read(), isNull);
    await BangumiAppCredentials.save('bgm123', '  ');
    expect(await BangumiAppCredentials.read(), isNull);
  });

  test('saves trimmed values and reads them back', () async {
    await BangumiAppCredentials.save(' bgm123 ', 'secret\n');
    expect(await BangumiAppCredentials.read(), (
      id: 'bgm123',
      secret: 'secret',
    ));
  });
}
