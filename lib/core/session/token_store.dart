import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Nơi duy nhất giữ refresh token.
abstract interface class TokenStore {
  Future<String?> readRefreshToken();
  Future<void> writeRefreshToken(String token);
  Future<void> clear();
}

/// Kho bảo mật của máy (Android Keystore, iOS Keychain).
class SecureTokenStore implements TokenStore {
  const SecureTokenStore([this._storage = deviceStorage]);

  /// Token chỉ ở trên máy này, không theo bản sao lưu sang máy khác.
  @visibleForTesting
  static const deviceStorage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  static const _key = 'ngonhome.refresh_token';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readRefreshToken() => _storage.read(key: _key);

  @override
  Future<void> writeRefreshToken(String token) =>
      _storage.write(key: _key, value: token);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
