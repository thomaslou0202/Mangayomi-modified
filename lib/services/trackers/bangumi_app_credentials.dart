import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The reader's own Bangumi app (https://bgm.tv/dev/app). The repository is
/// public, so no shared App Secret can ship in it: each reader registers an
/// app with [bangumiRedirectUri] as its callback and enters the pair here.
class BangumiAppCredentials {
  BangumiAppCredentials._();

  static const _storage = FlutterSecureStorage();
  static const _idKey = 'bangumi_app_id';
  static const _secretKey = 'bangumi_app_secret';

  /// Null until both values are entered.
  static Future<({String id, String secret})?> read() async {
    final id = await _storage.read(key: _idKey) ?? '';
    final secret = await _storage.read(key: _secretKey) ?? '';
    return id.isEmpty || secret.isEmpty ? null : (id: id, secret: secret);
  }

  static Future<void> save(String id, String secret) async {
    await _storage.write(key: _idKey, value: id.trim());
    await _storage.write(key: _secretKey, value: secret.trim());
  }
}

const bangumiRedirectUri = 'mangayomi://bangumi';
